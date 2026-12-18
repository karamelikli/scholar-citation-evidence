# S05 — Journal index status and proof pages
# Automatic : DOAJ (public API) -> verdict + proof page captured with webshot2/chromote.
# Manual    : Web of Science (Clarivate MJL), Scopus, TR Dizin need a log-in or block headless
#             browsers. They are never guessed: each is listed in output/manual_index_capture.csv.
#             Save the proof as raw_data/index_pages/<issn>_<index>.pdf (index = wos|scopus|trdizin|doaj|pubmed)
#             and, for a negative result, add a row to raw_data/index_pages/manual_verdicts.csv:
#             issn,index,verdict,checked_on   (verdict = not_found)
#             Re-running S05 picks both up.
# Output    : intermediate/journals.csv, intermediate/index_status.csv, output/manual_index_capture.csv,
#             intermediate/index_notes/<issn>_not_indexed.pdf
# Usage: Rscript scripts/05_index_status.R [--force] [--no-capture]
source("scripts/utils.R")
cfg <- load_config()
idir <- "raw_data/index_pages"; ndir <- "intermediate/index_notes"
dir_create(c(idir, ndir))
CAPTURE <- "--capture" %in% ARGS   # opt-in: sites behind Cloudflare return a bot-check page to headless Chrome

pairs <- read_csv("intermediate/pairs.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
meta  <- read_csv("intermediate/citing_metadata.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
# manual corrections of the citing venue (e.g. read from the PDF's first page): citing_key,journal,issn,note
ovf <- "raw_data/metadata/manual_journal_overrides.csv"
if (file_exists(ovf)) {
  ov <- read_csv(ovf, show_col_types = FALSE, col_types = cols(.default = "c"))
  for (k in seq_len(nrow(ov))) {
    i <- which(meta$citing_key == ov$citing_key[k]); if (!length(i)) next
    meta$journal[i] <- ov$journal[k]
    meta$issn_l[i] <- ov$issn[k] %||% NA; meta$issns[i] <- ov$issn[k] %||% NA
    if (is.na(ov$issn[k])) meta$publisher[i] <- NA
  }
}

first_issn <- function(issn_l, issns) {
  x <- c(issn_l, str_split(issns %||% "", ";\\s*")[[1]])
  x <- toupper(trimws(x)); x <- x[!is.na(x) & grepl("^[0-9]{4}-[0-9]{3}[0-9X]$", x)]
  if (length(x)) x[1] else NA_character_
}

pj <- pairs |> select(pair_id, citing_key, citing_venue) |>
  left_join(meta |> select(citing_key, journal, issn_l, issns, publisher), by = "citing_key") |>
  mutate(issn = map2_chr(issn_l, issns, first_issn),
         journal = coalesce(journal, citing_venue),
         journal_key = coalesce(issn, paste0("noissn_", slugify(journal %||% "unknown", 40))))
write_csv(pj |> select(pair_id, citing_key, journal_key), "intermediate/pair_journal.csv")

journals <- pj |> group_by(journal_key) |>
  summarise(journal = first(journal), issn = first(issn),
            all_issns = paste(unique(na.omit(unlist(str_split(paste(issns, collapse = ";"), ";\\s*")))), collapse = "; "),
            publisher = first(publisher), n_pairs = n(), .groups = "drop")
write_csv(journals, "intermediate/journals.csv")
log_step("S05 start: ", nrow(journals), " journals (", sum(is.na(journals$issn)), " without ISSN)")

INDEXES <- c(wos = "Web of Science", scopus = "Scopus", trdizin = "TR Dizin",
             doaj = "DOAJ", pubmed = "PubMed/MEDLINE")
search_url <- function(index, issn, journal) {
  q <- utils::URLencode(issn %||% journal, reserved = TRUE)
  switch(index,
    wos     = glue("https://mjl.clarivate.com/search-results?issn={q}&hide_exact_match_fl=true"),
    scopus  = glue("https://www.scopus.com/sources.uri (search ISSN {issn %||% journal})"),
    trdizin = glue("https://search.trdizin.gov.tr/tr/dergi/ara?q={q}"),
    doaj    = glue("https://doaj.org/search/journals?source=%7B%22query%22%3A%7B%22query_string%22%3A%7B%22query%22%3A%22{q}%22%7D%7D%7D"),
    pubmed  = glue("https://www.ncbi.nlm.nih.gov/nlmcatalog/?term={q}%5Bissn%5D"))
}

verdict_file <- path(idir, "manual_verdicts.csv")
manual_verdicts <- if (file_exists(verdict_file))
  read_csv(verdict_file, show_col_types = FALSE, col_types = cols(.default = "c")) |>
    mutate(issn = toupper(trimws(issn)), index = tolower(trimws(index))) else
  tibble(issn = character(), index = character(), verdict = character(), checked_on = character())

# ---- DOAJ (automatic) -------------------------------------------------------------------
doaj_check <- function(issns) {
  for (i in issns) {
    j <- api_get_json(glue("https://doaj.org/api/search/journals/issn%3A{i}"), cfg)
    Sys.sleep(0.5)
    if (is.null(j)) return(list(verdict = "error", url = NA))
    if ((j$total %||% 0) > 0) return(list(verdict = "indexed", url = glue("https://doaj.org/toc/{i}")))
  }
  list(verdict = "not_found", url = NA)
}

capture_pdf <- function(url, dest) {
  if (!CAPTURE || !requireNamespace("webshot2", quietly = TRUE)) return(FALSE)
  ok <- tryCatch({ webshot2::webshot(url, file = dest, delay = 3, vwidth = 1280); file_exists(dest) },
                 error = function(e) { log_step("capture failed: ", url, " — ", conditionMessage(e)); FALSE })
  if (ok) {  # a bot-check / CAPTCHA page is not proof
    py <- if (.Platform$OS.type == "windows") ".venv/Scripts/python.exe" else ".venv/bin/python"
    txt <- paste(system2(py, c("-c", shQuote("import sys,pymupdf; print(' '.join(p.get_text() for p in pymupdf.open(sys.argv[1])))"),
                               shQuote(dest)), stdout = TRUE, stderr = FALSE), collapse = " ")
    if (grepl("security verification|verify you are human|captcha|unusual traffic|access denied", txt, ignore.case = TRUE)) {
      log_step("capture rejected (bot-check page): ", url); file_delete(dest); ok <- FALSE
    }
  }
  if (ok) {
    add_provenance(dest, url, "scripts/05_index_status.R (webshot2 capture)")
    readme <- "raw_data/README.md"
    cat(glue("- `{dest}` — {url} — captured {format(Sys.time(), '%Y-%m-%d %H:%M')} by scripts/05_index_status.R (webshot2)\n\n"),
        file = readme, append = TRUE)
  }
  ok
}

rows <- list(); manual <- list()
for (k in seq_len(nrow(journals))) {
  jr <- journals[k, ]
  issn_list <- unique(na.omit(c(jr$issn, str_split(jr$all_issns, ";\\s*")[[1]])))
  issn_list <- issn_list[grepl("^[0-9]{4}-[0-9]{3}[0-9X]$", issn_list)]
  for (ix in names(INDEXES)) {
    proof <- if (length(issn_list)) {
      f <- path(idir, paste0(issn_list, "_", ix, ".pdf")); f[file_exists(f)]
    } else path(idir, paste0(jr$journal_key, "_", ix, ".pdf")) |> (\(f) f[file_exists(f)])()
    mv <- manual_verdicts |> filter(issn %in% c(issn_list, jr$journal_key), index == ix)
    verdict <- NA_character_; source <- NA_character_
    if (length(proof)) {
      verdict <- "indexed"; source <- paste("proof file", basename(proof[1]))
      prov <- if (file_exists("raw_data/provenance.csv")) read_csv("raw_data/provenance.csv", show_col_types = FALSE, col_types = cols(.default = "c"))$file else character()
      if (!proof[1] %in% prov) add_provenance(proof[1], search_url(ix, jr$issn, jr$journal), "manual capture by user (browser Print -> Save as PDF)")
    } else if (nrow(mv)) {
      verdict <- mv$verdict[1]; source <- paste("manual check", mv$checked_on[1] %||% "")
    } else if (ix == "doaj" && length(issn_list)) {
      d <- doaj_check(issn_list)
      verdict <- d$verdict; source <- "DOAJ API"
      if (d$verdict == "indexed") {
        dest <- path(idir, paste0(issn_list[1], "_doaj.pdf"))
        if (capture_pdf(d$url, dest)) proof <- dest else source <- "DOAJ API (proof capture failed)"
      }
    }
    if (is.na(verdict) || verdict == "error" || (verdict == "indexed" && !length(proof))) {
      if (ix %in% c("wos", "scopus", "trdizin") || verdict %in% c("indexed", "error"))
        manual[[length(manual) + 1]] <- tibble(
          journal_key = jr$journal_key, journal = jr$journal, issn = jr$issn, index = ix,
          index_name = INDEXES[[ix]], search_url = search_url(ix, jr$issn, jr$journal),
          save_as = as.character(path(idir, paste0(jr$issn %||% jr$journal_key, "_", ix, ".pdf"))),
          instructions = "Open the URL -> search the ISSN -> open the journal record -> Print -> Save as PDF to save_as. If not listed, add `issn,index,not_found,<date>` to raw_data/index_pages/manual_verdicts.csv")
      verdict <- if (is.na(verdict) || verdict == "error") "unchecked" else verdict
    }
    rows[[length(rows) + 1]] <- tibble(journal_key = jr$journal_key, index = ix, verdict = verdict,
                                       source = source, proof = if (length(proof)) as.character(proof[1]) else NA)
  }
}
idx <- bind_rows(rows)

# ---- indexes declared on the journal's own website (raw_data/index_pages/journal_site/journal_sites.csv) ----
# Kept separate from the verdict: a journal's own statement is not a database verification.
sitef <- path(idir, "journal_site", "journal_sites.csv")
site_keys <- character()
idx$site <- NA_character_; idx$site_source <- NA_character_; idx$site_proof <- NA_character_
if (file_exists(sitef)) {
  js_site <- read_csv(sitef, show_col_types = FALSE, col_types = cols(.default = "c"))
  site_keys <- js_site$journal_key
  for (k in seq_len(nrow(js_site))) for (ix in names(INDEXES)) {
    v <- js_site[[ix]][k]
    i <- which(idx$journal_key == js_site$journal_key[k] & idx$index == ix)
    if (!length(i) || is.na(v) || !nzchar(v)) next
    pf <- path(idir, "journal_site", paste0(js_site$journal_key[k], "_site.pdf"))
    idx$site[i] <- v
    idx$site_source[i] <- paste0(js_site$url[k], " (", js_site$captured[k], ")")
    idx$site_proof[i] <- if (file_exists(pf)) as.character(pf) else NA
  }
}
manual_df <- bind_rows(manual)
write_csv(manual_df %||% tibble(), "output/manual_index_capture.csv")

# ---- per-journal status + "not indexed" note ---------------------------------------------
not_indexed_note <- function(jr, checked) {
  f <- path(ndir, paste0(jr$journal_key, "_not_indexed.pdf"))
  grDevices::pdf(f, width = 8.27, height = 11.69)
  graphics::plot.new()
  txt <- c("Index status note", "", paste("Journal:", jr$journal), paste("ISSN:", jr$issn %||% "n/a"), "",
           "Not found in any checked index.", paste("Checked:", checked),
           paste("Date:", format(Sys.Date())), "", "Generated by scripts/05_index_status.R")
  graphics::text(0.05, seq(0.95, by = -0.04, length.out = length(txt)), txt, adj = 0, cex = 1.1)
  grDevices::dev.off()
  as.character(f)
}

status <- journals |> rowwise() |> mutate(
  indexed_in = paste(INDEXES[idx$index[idx$journal_key == journal_key & idx$verdict == "indexed" & !is.na(idx$proof)]], collapse = "; "),
  proof_files = paste(na.omit(idx$proof[idx$journal_key == journal_key & idx$verdict == "indexed"]), collapse = "; "),
  unchecked = paste(idx$index[idx$journal_key == journal_key & idx$verdict == "unchecked" & idx$index %in% c("wos", "scopus", "trdizin")], collapse = ", "),
  checked = paste(INDEXES[idx$index[idx$journal_key == journal_key & idx$verdict == "not_found"]], collapse = ", "),
  has_site = journal_key %in% site_keys,
  site_listed = { s <- idx[idx$journal_key == journal_key & !is.na(idx$site), ]
                  if (nrow(s)) paste0(INDEXES[s$index], " (", s$site, ")", collapse = "; ") else "" }
) |> ungroup() |> mutate(
  index_status = case_when(
    nzchar(indexed_in) ~ indexed_in,
    nzchar(site_listed) ~ paste0("Dergi sitesine göre: ", site_listed),
    has_site ~ "Dergi sitesinde WoS / Scopus / TR Dizin / DOAJ / PubMed belirtilmemiş",
    grepl("tezi", journal, ignore.case = TRUE) ~ "Tez (dergi değil; indeks uygulanmaz)",
    nzchar(unchecked)  ~ paste0("Blocked (unchecked: ", unchecked, ")"),
    TRUE               ~ paste0("Not indexed (checked: ", checked, ", ", Sys.Date(), ")")))
status$note_pdf <- NA_character_
for (k in which(grepl("^Not indexed", status$index_status)))
  status$note_pdf[k] <- not_indexed_note(status[k, ], status$checked[k])
write_csv(idx, "intermediate/index_checks.csv")
write_csv(status, "intermediate/index_status.csv")
log_step("S05 done: indexed ", sum(nzchar(status$indexed_in)), "/", nrow(status), " journals; ",
         nrow(manual_df), " manual captures listed in output/manual_index_capture.csv")
