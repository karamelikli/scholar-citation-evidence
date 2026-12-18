# S04 — Copy raw citing-paper PDFs to <fulltext_dir>/<no>_<citingPaperName>.pdf (copy, never move)
# One copy per `no`, so every summary-table row links to its own file.
# Usage: Rscript scripts/04_copy_fulltext.R [--force]
source("scripts/utils.R")
cfg  <- load_config()
fdir <- cfg$fulltext_dir %||% "citinigs"
dir_create(fdir)
pairs <- read_csv("intermediate/pairs.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
log_step("S04 start: ", nrow(pairs), " pairs -> ", fdir, "/")

res <- pmap_dfr(pairs |> select(no, pair_id, citing_key, citing_title), function(no, pair_id, citing_key, citing_title) {
  raw  <- path("raw_data/pdfs", paste0(citing_key, ".pdf"))
  dest <- path(fdir, paste0(no, "_", slugify(citing_title), ".pdf"))
  if (!file_exists(raw))
    return(tibble(no, pair_id, citing_key, fulltext_pdf = NA_character_, fulltext_status = "Blocked (PDF unavailable)"))
  h_raw <- sha256_file(raw)
  if (FORCE || !file_exists(dest) || sha256_file(dest) != h_raw) file_copy(raw, dest, overwrite = TRUE)
  ok <- sha256_file(dest) == h_raw && tryCatch(qpdf::pdf_length(dest) > 0, error = function(e) FALSE)
  tibble(no, pair_id, citing_key, fulltext_pdf = as.character(dest),
         fulltext_status = if (ok) "Copied" else "needs_review (copy failed verification)")
})

# remove stale copies whose name no longer matches the table (only files with a <no>_ prefix)
stale <- setdiff(dir_ls(fdir, glob = "*.pdf"), na.omit(res$fulltext_pdf))
stale <- stale[grepl("^\\d{2,3}_", basename(stale))]
if (length(stale)) { log_step("S04 removing ", length(stale), " stale copies"); file_delete(stale) }

write_csv(res, "intermediate/fulltext.csv")
log_step("S04 done: ", sum(res$fulltext_status == "Copied"), "/", nrow(res), " copied")
