# S09 — Audit. Fails (exit 1) if any hard check fails; writes output/audit_report.md.
# Usage: Rscript scripts/09_audit.R [--quick]
#   --quick : state check for resuming (which step outputs exist); never fails.
source("scripts/utils.R")
cfg <- load_config()
QUICK <- "--quick" %in% ARGS
rd <- function(f) if (file_exists(f)) read_csv(f, show_col_types = FALSE, col_types = cols(.default = "c")) else NULL

steps <- tribble(~step, ~evidence,
  "S02",  "intermediate/pairs.csv",
  "S02b", "intermediate/citing_metadata.csv",
  "S03",  "raw_data/metadata/downloads.csv",
  "S04",  "intermediate/fulltext.csv",
  "S05",  "intermediate/index_status.csv",
  "S06",  "intermediate/matches.csv",
  "S07",  "intermediate/merged.csv",
  "S08",  "output/citation_summary.csv",
  "S09",  "output/audit_report.md")
steps$present <- file_exists(steps$evidence)
steps$rows <- map_chr(steps$evidence, \(f) if (file_exists(f) && grepl("csv$", f)) as.character(nrow(rd(f))) else "")
if (QUICK) {
  cli_h1("Pipeline state (--quick)")
  print(steps, n = Inf)
  nxt <- steps$step[!steps$present][1]
  cli_alert_info("Resume from: {nxt %||% 'nothing — all step outputs present'}")
  manual <- dir_ls("raw_data/scholar/manual", regexp = "citing_.+\\.html?$", fail = FALSE)
  cli_alert_info("Saved Scholar pages in raw_data/scholar/manual/: {length(manual)}")
  quit(status = 0)
}

checks <- list(); add <- function(name, ok, detail = "") checks[[length(checks) + 1]] <<- tibble(check = name, ok = ok, detail = detail)
pairs <- rd("intermediate/pairs.csv"); tab <- rd("output/citation_summary.csv")
if (is.null(pairs) || is.null(tab)) { add("pairs.csv and citation_summary.csv exist", FALSE) } else {
  add("every pair has a summary row and vice versa", setequal(pairs$no, tab$No),
      paste(c(setdiff(pairs$no, tab$No), setdiff(tab$No, pairs$no)), collapse = ", "))
  fcol <- grep("^Full-Text PDF", names(tab), value = TRUE)
  comp <- filter(tab, Status == "Complete")
  mcol <- grep("^Merged PDF", names(tab), value = TRUE)
  rdir <- cfg$result_dir %||% "sonuc"
  miss <- comp |> filter(!file_exists(.data[[fcol]]) | !file_exists(.data[[mcol]]))
  add("Complete rows have both files", nrow(miss) == 0, paste(miss$No, collapse = ", "))
  fdir <- cfg$fulltext_dir %||% "citinigs"
  extra_ft <- setdiff(as.character(dir_ls(fdir, glob = "*.pdf")), tab[[fcol]])
  extra_cit <- setdiff(as.character(dir_ls(rdir, glob = "*.pdf", fail = FALSE)), tab[[mcol]])
  add("folders contain no files missing from the table", !length(c(extra_ft, extra_cit)),
      paste(basename(c(extra_ft, extra_cit)), collapse = ", "))

  # merged PDF structure: page 1 = index information page, then proof pages, then citing page 1; highlights on evidence pages
  py <- if (.Platform$OS.type == "windows") ".venv/Scripts/python.exe" else ".venv/bin/python"
  mrg <- rd("intermediate/merged.csv"); pj <- rd("intermediate/pair_journal.csv"); ist <- rd("intermediate/index_status.csv")
  bad <- character()
  for (k in seq_len(nrow(comp))) {
    f <- comp[[mcol]][k]; pid <- pairs$pair_id[pairs$no == comp$No[k]]
    ck <- rd("intermediate/index_checks.csv"); ck <- ck[ck$journal_key == pj$journal_key[pj$pair_id == pid] & ck$verdict == "indexed", ]
    info <- as.character(path("intermediate/index_notes", paste0(pid, "_index_info.pdf")))
    site_pdf <- as.character(path("raw_data/index_pages/journal_site", paste0(pj$journal_key[pj$pair_id == pid], "_site.pdf")))
    proofs <- unique(c(info, site_pdf, na.omit(ck$proof))); proofs <- proofs[file_exists(proofs)]
    n_proof <- sum(map_int(proofs, qpdf::pdf_length))
    m <- read_json(path("intermediate/matches", paste0(pid, ".json")))
    code <- paste0(
      "import pymupdf,sys\n",
      "m=pymupdf.open(sys.argv[1]); p=pymupdf.open(sys.argv[2]); s=pymupdf.open(sys.argv[3]); n=int(sys.argv[4])\n",
      "same=lambda a,b: a.get_text().strip()[:300]==b.get_text().strip()[:300]\n",
      "ok1=same(m[0],p[0]); ok2=same(m[n],s[0])\n",
      "ann=[len(list(m[i].annots())) for i in range(n+1,len(m))]\n",
      "print(int(ok1),int(ok2),int(all(a>0 for a in ann)))")
    out <- system2(py, c("-c", shQuote(code), shQuote(f), shQuote(proofs[1]), shQuote(m$source_pdf), n_proof), stdout = TRUE)
    v <- as.integer(str_split(tail(out, 1), " ")[[1]])
    if (length(v) != 3 || any(v == 0)) bad <- c(bad, glue("{comp$No[k]} (proof_first={v[1]}, paper_p1={v[2]}, annots={v[3]})"))
  }
  add("merged PDFs: page 1 index info, then citing page 1, highlights on evidence pages", !length(bad), paste(bad, collapse = "; "))
}

# provenance for every raw file
prov <- rd("raw_data/provenance.csv") %||% tibble(file = character())
raw_files <- as.character(dir_ls("raw_data", recurse = TRUE, type = "file"))
raw_files <- raw_files[!grepl("README\\.md$|provenance\\.csv$|downloads\\.csv$|manual_verdicts\\.csv$|_checked_no_results\\.txt$", raw_files)]
noprov <- setdiff(raw_files, prov$file)
add("every raw_data file has a provenance row", !length(noprov), paste(head(noprov, 20), collapse = ", "))

ck <- bind_rows(checks)
recon <- rd("output/scholar_reconciliation.csv")
open_rows <- if (!is.null(tab)) filter(tab, Status != "Complete") else tibble()
rep <- c(glue("# Audit report — {format(Sys.time(), '%Y-%m-%d %H:%M')}"), "",
         "## Checks", "", knitr::kable(ck |> mutate(ok = ifelse(ok, "PASS", "FAIL")), format = "pipe"), "",
         "## Scholar reconciliation gaps", "",
         if (!is.null(recon)) knitr::kable(filter(recon, gap != "0"), format = "pipe") else "No reconciliation file.", "",
         "## Rows not Complete (Blocked / needs_review / In progress)", "",
         if (nrow(open_rows)) knitr::kable(open_rows |> select(No, `Citing Paper`, Status, Notes), format = "pipe") else "None.", "",
         "## Manual work", "",
         glue("- PDFs to add manually: {nrow(rd('output/manual_downloads.csv') %||% tibble())} (output/manual_downloads.csv)"),
         glue("- Index proofs to capture: {nrow(rd('output/manual_index_capture.csv') %||% tibble())} (output/manual_index_capture.csv)"))
writeLines(rep, "output/audit_report.md")
cli_h1("Audit")
for (i in seq_len(nrow(ck))) if (ck$ok[i]) cli_alert_success(ck$check[i]) else cli_alert_danger("{ck$check[i]}: {ck$detail[i]}")
log_step("S09 audit: ", sum(ck$ok), "/", nrow(ck), " checks passed")
if (!all(ck$ok)) quit(status = 1)
