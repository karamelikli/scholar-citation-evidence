# run_all.R — run S02 -> S09 in order; stop at the first failure and print where to resume.
# Usage: Rscript run_all.R [--force]
args <- commandArgs(trailingOnly = TRUE)
steps <- c(S02 = "scripts/02_fetch_scholar.R", S02b = "scripts/02b_resolve_metadata.R",
           S03 = "scripts/03_download_pdfs.R", S04 = "scripts/04_copy_fulltext.R",
           S05 = "scripts/05_index_status.R",  S06 = "scripts/06_run_highlight.R",
           S07 = "scripts/07_merge.R",         S08 = "scripts/08_build_citation_table.R",
           S09 = "scripts/09_audit.R")
for (s in names(steps)) {
  cat("\n==== ", s, " — ", steps[[s]], " ====\n", sep = "")
  st <- system2("Rscript", c(steps[[s]], args))
  if (st != 0) {
    cat("\n", s, " failed or is blocked (exit ", st, "). Fix the cause, then resume with:\n  Rscript ", steps[[s]],
        "\nand continue with the later steps (or re-run Rscript run_all.R — cached work is skipped).\n", sep = "")
    quit(status = st)
  }
}
cat("\nAll steps finished.\n")
