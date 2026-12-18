# S03 — Download citing-paper PDFs (open access only; never bypass paywalls)
# Order: OpenAlex best_oa pdf_url -> Unpaywall -> Scholar url -> DOI landing (direct PDF only)
# Manually added files in raw_data/pdfs/<citing_key>.pdf are detected and kept.
# Usage: Rscript scripts/03_download_pdfs.R [--force]
source("scripts/utils.R")
cfg <- load_config()
pdir <- "raw_data/pdfs"; dir_create(pdir)
pairs <- read_csv("intermediate/pairs.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
meta  <- read_csv("intermediate/citing_metadata.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
dl_log <- "raw_data/metadata/downloads.csv"

UA <- glue("citation-evidence-pipeline/1.0 (mailto:{cfg$contact_email})")

pdf_pages <- function(f) {
  if (requireNamespace("pdftools", quietly = TRUE))
    return(tryCatch(pdftools::pdf_info(f)$pages, error = function(e) 0L))
  tryCatch(qpdf::pdf_length(f), error = function(e) 0L)
}
valid_pdf <- function(f) {
  if (!file_exists(f) || file_size(f) < 1000) return(FALSE)
  magic <- readBin(f, "raw", 5)
  identical(rawToChar(magic[1:4]), "%PDF") && pdf_pages(f) > 0
}

# the downloaded file must be the citing paper: fuzzy title match on the first 2 pages (PyMuPDF + rapidfuzz)
PY <- if (.Platform$OS.type == "windows") ".venv/Scripts/python.exe" else ".venv/bin/python"
title_in_pdf <- function(f, title) {
  code <- paste0("import sys,re,unicodedata,pymupdf\nfrom rapidfuzz import fuzz\n",
    "n=lambda s: re.sub(r'\\s+',' ',re.sub(r'[^a-z0-9 ]',' ',''.join(c for c in unicodedata.normalize('NFKD',s) if not unicodedata.combining(c)).lower().replace('ı','i'))).strip()\n",
    "d=pymupdf.open(sys.argv[1]); t=' '.join(d[i].get_text() for i in range(min(2,len(d))))\n",
    "print(fuzz.partial_ratio(n(sys.argv[2].rstrip('…')), n(t)))")
  out <- suppressWarnings(system2(PY, c("-c", shQuote(code), shQuote(f), shQuote(title)), stdout = TRUE, stderr = FALSE))
  sc <- suppressWarnings(as.numeric(tail(out, 1)))
  !is.na(sc) && sc >= 75
}

try_download <- function(url, dest, title = NULL) {
  if (is.na(url) || !nzchar(url)) return(FALSE)
  tmp <- paste0(dest, ".part")
  ok <- tryCatch({
    resp <- httr2::request(url) |> httr2::req_user_agent(UA) |>
      httr2::req_headers(Accept = "application/pdf,*/*;q=0.8") |>
      httr2::req_timeout(90) |> httr2::req_error(is_error = function(r) FALSE) |>
      httr2::req_perform(path = tmp)
    httr2::resp_status(resp) == 200 && valid_pdf(tmp) &&
      (is.null(title) || title_in_pdf(tmp, title) || { log_step("rejected (title not found in PDF): ", url); FALSE })
  }, error = function(e) FALSE)
  if (ok) file_move(tmp, dest) else if (file_exists(tmp)) file_delete(tmp)
  ok
}

unpaywall_url <- function(doi) {
  if (is.na(doi)) return(NA)
  j <- api_get_json(glue("https://api.unpaywall.org/v2/{doi}?email={cfg$contact_email}"), cfg)
  if (is.null(j)) return(NA)
  urls <- c(j$best_oa_location$url_for_pdf,
            unlist(lapply(j$oa_locations %||% list(), function(l) l$url_for_pdf)))
  urls <- unique(urls[!is.na(urls) & nzchar(urls)])
  if (length(urls)) urls else NA
}

items <- pairs |> distinct(citing_key, citing_title, citing_url, scholar_pdf_url) |> left_join(meta, by = "citing_key")
old <- if (file_exists(dl_log)) read_csv(dl_log, show_col_types = FALSE, col_types = cols(.default = "c")) else NULL

res <- pmap_dfr(items, function(...) {
  r <- list(...); key <- r$citing_key
  dest <- path(pdir, paste0(key, ".pdf"))
  if (!FORCE && valid_pdf(dest)) {
    prev <- if (!is.null(old)) filter(old, citing_key == key) else tibble()
    if (nrow(prev)) return(prev[1, ])
    add_provenance(dest, "manual upload by user", "manual download (see output/manual_downloads.csv)")
    return(tibble(citing_key = key, status = "Downloaded", source = "manual", url = "manual upload",
                  retrieved = format(file_info(dest)$modification_time, "%Y-%m-%d %H:%M:%S"),
                  sha256 = sha256_file(dest), doi = r$doi))
  }
  cand <- list(openalex = r$oa_pdf_url)
  up <- unpaywall_url(r$doi); cand$unpaywall <- up
  cand$scholar  <- c(r$scholar_pdf_url, r$citing_url)
  cand$oa_url   <- r$oa_url
  cand$doi      <- if (!is.na(r$doi)) paste0("https://doi.org/", r$doi) else NA
  for (src in names(cand)) for (u in unique(na.omit(unlist(cand[[src]])))) {
    if (try_download(u, dest, r$citing_title)) {
      add_provenance(dest, u, glue("scripts/03_download_pdfs.R ({src})"))
      log_step("PDF ok  ", key, " via ", src)
      return(tibble(citing_key = key, status = "Downloaded", source = src, url = u,
                    retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
                    sha256 = sha256_file(dest), doi = r$doi))
    }
    Sys.sleep(1)
  }
  log_step("PDF n/a ", key, " — ", r$citing_title)
  tibble(citing_key = key, status = "Blocked (PDF unavailable)", source = NA, url = NA,
         retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S"), sha256 = NA, doi = r$doi)
})
write_csv(res, dl_log)

manual <- res |> filter(status != "Downloaded") |>
  left_join(items |> select(citing_key, citing_title, citing_url, journal), by = "citing_key") |>
  mutate(doi_url = ifelse(is.na(doi), NA, paste0("https://doi.org/", doi)),
         save_as = path(pdir, paste0(citing_key, ".pdf"))) |>
  select(citing_key, citing_title, journal, doi_url, scholar_url = citing_url, save_as)
write_csv(manual, "output/manual_downloads.csv")
log_step("S03 done: ", sum(res$status == "Downloaded"), "/", nrow(res), " PDFs; ",
         nrow(manual), " listed in output/manual_downloads.csv")
