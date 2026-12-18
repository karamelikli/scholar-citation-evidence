# S06 — build highlight jobs and call scripts/06_highlight.py (PyMuPDF + rapidfuzz)
# Usage: Rscript scripts/06_run_highlight.R [--force]
source("scripts/utils.R")
cfg   <- load_config()
pairs <- read_csv("intermediate/pairs.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
cited <- if (file_exists("intermediate/cited_metadata.csv"))
  read_csv("intermediate/cited_metadata.csv", show_col_types = FALSE, col_types = cols(.default = "c")) else
  tibble(pubid = character(), doi = character(), authors = character())

# first-author surname: Scholar gives "A Yilmaz, B Kaya ..."; metadata gives "Ayse Yilmaz; ..."
surname_of <- function(scholar_author, meta_authors) {
  a <- coalesce(na_if(str_split_i(meta_authors %||% NA, ";", 1), ""), str_split_i(scholar_author %||% "", ",", 1))
  w <- str_split(str_squish(a %||% ""), " ")[[1]]
  if (!length(w)) "" else tail(w, 1)
}

jobs <- pairs |> left_join(cited |> select(pubid, cited_doi = doi, cited_authors = authors), by = "pubid") |>
  mutate(pdf = as.character(path("raw_data/pdfs", paste0(citing_key, ".pdf")))) |>
  filter(file_exists(pdf)) |>
  mutate(surname = map2_chr(cited_author, cited_authors, surname_of)) |>
  transmute(pair_id, pdf, cited_title, surname, year = cited_year, doi = cited_doi)
log_step("S06 start: ", nrow(jobs), " pairs with PDFs (", nrow(pairs) - nrow(jobs), " without)")
if (!nrow(jobs)) { cli_alert_warning("No PDFs available yet — run S03 or add files to raw_data/pdfs/."); quit(status = 0) }

dir_create("intermediate")
write_json(jobs, "intermediate/highlight_jobs.json", auto_unbox = TRUE, pretty = TRUE, na = "null")
py <- if (.Platform$OS.type == "windows") ".venv/Scripts/python.exe" else ".venv/bin/python"
st <- system2(py, c("scripts/06_highlight.py", "intermediate/highlight_jobs.json", if (FORCE) "--force"))
if (st != 0) cli_abort("06_highlight.py failed (exit {st})")

m <- map_dfr(dir_ls("intermediate/matches", glob = "*.json"), function(f) {
  j <- read_json(f)
  tibble(pair_id = j$pair_id, match_status = j$status, style = j$style %||% NA,
         ref_pages = paste(unlist(j$ref_pages), collapse = ","), intext_pages = paste(unlist(j$intext_pages), collapse = ","),
         confidence = j$confidence %||% NA, notes = paste(unlist(j$notes), collapse = "; "))
})
write_csv(m, "intermediate/matches.csv")
log_step("S06 done: ", sum(m$match_status == "ok"), "/", nrow(m), " ok; needs_review: ", sum(m$match_status != "ok"))
