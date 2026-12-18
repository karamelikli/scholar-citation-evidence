# S08 — Summary table: output/citation_summary.{csv,xlsx,md} + output/summary_stats.md (+ bar chart)
# Usage: Rscript scripts/08_build_citation_table.R
source("scripts/utils.R")
cfg <- load_config()
rd <- function(f) if (file_exists(f)) read_csv(f, show_col_types = FALSE, col_types = cols(.default = "c")) else NULL
pairs  <- rd("intermediate/pairs.csv")
meta   <- rd("intermediate/citing_metadata.csv") %||% tibble(citing_key = character())
ft     <- rd("intermediate/fulltext.csv")        %||% tibble(pair_id = character())
pj     <- rd("intermediate/pair_journal.csv")    %||% tibble(pair_id = character(), journal_key = character())
ist    <- rd("intermediate/index_status.csv")    %||% tibble(journal_key = character())
mrg    <- rd("intermediate/merged.csv")          %||% tibble(pair_id = character())
mt     <- rd("intermediate/matches.csv")         %||% tibble(pair_id = character())
for (nm in c("doi", "authors", "journal", "issn_l", "issns", "needs_review")) if (!nm %in% names(meta)) meta[[nm]] <- NA
for (nm in c("fulltext_pdf", "fulltext_status")) if (!nm %in% names(ft)) ft[[nm]] <- NA
for (nm in c("index_status", "issn")) if (!nm %in% names(ist)) ist[[nm]] <- NA
for (nm in c("merged_pdf", "merge_status", "merge_notes")) if (!nm %in% names(mrg)) mrg[[nm]] <- NA
for (nm in c("notes")) if (!nm %in% names(mt)) mt[[nm]] <- NA

tab <- pairs |>
  left_join(meta |> select(citing_key, doi, authors, journal, issn_l, issns, meta_review = needs_review), by = "citing_key") |>
  left_join(ft |> select(pair_id, fulltext_pdf, fulltext_status), by = "pair_id") |>
  left_join(pj |> select(pair_id, journal_key), by = "pair_id") |>
  left_join(ist |> select(journal_key, index_status, issn, journal_corr = journal), by = "journal_key") |>
  left_join(mrg |> select(pair_id, merged_pdf, merge_status, merge_notes), by = "pair_id") |>
  left_join(mt |> select(pair_id, match_notes = notes), by = "pair_id") |>
  mutate(
    Status = case_when(
      merge_status == "Complete" & coalesce(fulltext_status, "") == "Copied" ~ "Complete",
      grepl("^Blocked", fulltext_status) | merge_status == "Blocked" ~ "Blocked",
      merge_status == "needs_review" | meta_review == "TRUE" ~ "needs_review",
      TRUE ~ "In progress"),
    Notes = pmap_chr(list(fulltext_status, merge_notes, match_notes, meta_review), function(a, b, c, d) {
      x <- c(if (!is.na(a) && a != "Copied") a, b, c, if (isTRUE(d == "TRUE")) "metadata match needs review")
      x <- unique(x[!is.na(x) & nzchar(x)]); if (length(x)) paste(x, collapse = "; ") else ""
    })) |>
  transmute(No = no, `Cited Paper` = cited_title, `Cited Year` = cited_year,
            `Citing Paper` = citing_title, `Citing Authors` = coalesce(authors, citing_author),
            `Citing Year` = citing_year, `Citing Journal` = coalesce(journal_corr, journal, citing_venue),
            ISSN = coalesce(issn, issn_l), `Index Status` = coalesce(index_status, "Pending"),
            `DOI / URL` = coalesce(ifelse(is.na(doi), NA, paste0("https://doi.org/", doi)), citing_url),
            `Full-Text PDF (citinigs/)` = coalesce(fulltext_pdf, ""), `Merged PDF (citation/)` = coalesce(merged_pdf, ""),
            Status, Notes) |>
  arrange(No)
names(tab)[names(tab) == "Full-Text PDF (citinigs/)"] <- glue("Full-Text PDF ({cfg$fulltext_dir}/)")
names(tab)[names(tab) == "Merged PDF (citation/)"] <- glue("Merged PDF ({cfg$result_dir %||% 'sonuc'}/)")

dir_create("output")
# manual review flags (raw_data/metadata/manual_pair_flags.csv: citing_key,flag,note) -> needs_review + note
flf <- "raw_data/metadata/manual_pair_flags.csv"
if (file_exists(flf)) {
  fl <- read_csv(flf, show_col_types = FALSE, col_types = cols(.default = "c"))
  ck <- pairs$citing_key[match(tab$No, pairs$no)]
  for (k in seq_len(nrow(fl))) {
    i <- which(ck == fl$citing_key[k]); if (!length(i)) next
    tab$Status[i] <- "needs_review"
    tab$Notes[i] <- ifelse(nzchar(tab$Notes[i]), paste0(tab$Notes[i], "; ", fl$note[k]), fl$note[k])
  }
}
write_csv(tab, "output/citation_summary.csv")
sheets <- c(list(All = tab), split(tab, tab$`Cited Paper`))
names(sheets) <- make.unique(substr(gsub("[\\[\\]:*?/\\\\]", "", names(sheets)), 1, 31), sep = "_")
writexl::write_xlsx(sheets, "output/citation_summary.xlsx")
writeLines(c(glue("# Citation summary — Scholar ID {cfg$scholar_id}, citing year {cfg$target_year}"), "",
             glue("Generated {format(Sys.time(), '%Y-%m-%d %H:%M')} by scripts/08_build_citation_table.R"), "",
             knitr::kable(tab, format = "pipe")), "output/citation_summary.md")

kt <- function(df) c(knitr::kable(df, format = "pipe"), "")
per_paper <- count(tab, `Cited Paper`, name = "Citations") |> arrange(desc(Citations))
writeLines(c("# Summary statistics", "",
             glue("Pairs: {nrow(tab)} | unique citing papers: {n_distinct(pairs$citing_key)} | cited papers: {n_distinct(pairs$pubid)}"), "",
             "## Per cited paper", "", kt(per_paper),
             "## Per index status", "", kt(count(tab, `Index Status`, name = "Pairs")),
             "## Per status", "", kt(count(tab, Status, name = "Pairs"))), "output/summary_stats.md")
if (requireNamespace("ggplot2", quietly = TRUE) && nrow(per_paper)) {
  p <- ggplot2::ggplot(per_paper, ggplot2::aes(x = Citations, y = reorder(stringr::str_trunc(`Cited Paper`, 60), Citations))) +
    ggplot2::geom_col(fill = "#3b6ea5") + ggplot2::labs(x = glue("Citations in {cfg$target_year}"), y = NULL) +
    ggplot2::theme_minimal(base_size = 10)
  ggplot2::ggsave("output/citations_per_paper.png", p, width = 9, height = 1.2 + 0.35 * nrow(per_paper), dpi = 150)
}
log_step("S08 done: ", nrow(tab), " rows; ", paste(names(table(tab$Status)), table(tab$Status), sep = "=", collapse = ", "))
