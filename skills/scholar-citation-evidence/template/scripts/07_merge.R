# S07 — Merge evidence PDFs into <result_dir>/<no>_<thecitedPaperName>.pdf   (result_dir in config.yml, default "sonuc")
# Contents, in this order and nothing else:
#   1. index information page (generated: journal, ISSN, publisher, citing paper, DOI, status of each index
#      with its source) + any index proof pages saved in raw_data/index_pages/
#   2. citing paper, page 1
#   3. page(s) with the highlighted in-text citation
#   4. page(s) with the highlighted reference entry
# Duplicate pages are dropped (first occurrence kept); pages come from the highlighted copy.
# Usage: Rscript scripts/07_merge.R
source("scripts/utils.R")
cfg <- load_config()
rdir <- cfg$result_dir %||% "sonuc"
ndir <- "intermediate/index_notes"
dir_create(c(rdir, ndir, "intermediate/tmp_merge"))
rd <- function(f) read_csv(f, show_col_types = FALSE, col_types = cols(.default = "c"))
pairs  <- rd("intermediate/pairs.csv")
pj     <- rd("intermediate/pair_journal.csv")
jour   <- rd("intermediate/journals.csv")
checks <- rd("intermediate/index_checks.csv")
meta   <- rd("intermediate/citing_metadata.csv")
sites  <- if (file_exists("raw_data/index_pages/journal_site/journal_sites.csv")) rd("raw_data/index_pages/journal_site/journal_sites.csv") else NULL
checked_on <- format(file_info("intermediate/index_checks.csv")$modification_time, "%Y-%m-%d")
py <- if (.Platform$OS.type == "windows") ".venv/Scripts/python.exe" else ".venv/bin/python"
log_step("S07 start: ", nrow(pairs), " pairs -> ", rdir, "/")

INDEX_NAMES <- c(wos = "Web of Science (SCIE/SSCI/AHCI/ESCI)", scopus = "Scopus", trdizin = "TR Dizin",
                 doaj = "DOAJ", pubmed = "PubMed / MEDLINE")

index_line <- function(ix, ck) {
  if (!nrow(ck)) return("Doğrulanmadı")
  v <- ck$verdict[1]; src <- ck$source[1] %||% ""; pf <- ck$proof[1]
  site <- if ("site" %in% names(ck)) ck$site[1] else NA
  site_txt <- if (!is.na(site)) paste0("Dergi web sitesine göre: ", site) else NULL
  base <- if (v == "indexed" && !is.na(pf)) paste0("VAR (resmi kanıt sayfası ekte: ", basename(pf), ")")
    else if (v == "indexed") paste0("VAR (", sub(" \\(proof capture failed\\)", "", src), ", ", checked_on, ")")
    else if (v == "not_found") paste0("Bulunamadı (", src, if (grepl("API", src)) paste0(", ", checked_on), ")")
    else NULL
  out <- paste(c(base, site_txt), collapse = "; ")
  if (!nzchar(out)) "Belirtilmemiş / doğrulanmadı" else out
}

info_page <- function(p, jr, ck, mt, f, site_row = NULL) {
  w <- function(label, x, width = 80) {
    x <- ifelse(is.na(x) | !nzchar(x %||% ""), "-", x)
    l <- strwrap(x, width = width); c(paste0(label, l[1]), if (length(l) > 1) paste0(strrep(" ", nchar(label)), l[-1]))
  }
  lines <- c(w("Dergi        : ", jr$journal), w("ISSN         : ", coalesce(na_if(jr$all_issns, ""), jr$issn)),
             w("Yayıncı      : ", jr$publisher), "",
             w("Atıf yapan   : ", p$citing_title), w("Yazarlar     : ", coalesce(mt$authors, p$citing_author)),
             w("Yıl          : ", p$citing_year),
             w("DOI          : ", if (!is.na(mt$doi)) paste0("https://doi.org/", mt$doi) else p$citing_url), "",
             w("Atıf yapılan : ", p$cited_title), w("              ", paste0("(", p$cited_year, ")")), "",
             "İndeks durumu", strrep("-", 60),
             unlist(map(names(INDEX_NAMES), \(ix) w(sprintf("%-38s: ", INDEX_NAMES[[ix]]), index_line(ix, ck[ck$index == ix, ]), 55))),
             if (!is.null(site_row) && nrow(site_row)) c("", "Derginin web sitesinde listelenen dizinler (aynen):",
               w("  ", site_row$indexes_listed[1], 88), w("  Kaynak: ", paste0(site_row$url[1], " (", site_row$captured[1], ")"), 80),
               if (!is.na(site_row$note[1]) && nzchar(site_row$note[1])) w("  Not: ", site_row$note[1], 82)))
  grDevices::cairo_pdf(f, width = 8.27, height = 11.69, family = "DejaVu Sans Mono")
  graphics::par(mar = c(0, 0, 0, 0)); graphics::plot.new()
  graphics::text(0.06, 0.95, "Dergi İndeks Bilgisi", adj = 0, cex = 1.5, font = 2, family = "DejaVu Sans")
  y <- seq(0.90, by = -0.019, length.out = length(lines))
  graphics::text(0.06, y, lines, adj = 0, cex = 0.66)
  graphics::text(0.06, 0.04, paste0("Oluşturan: scripts/07_merge.R, ", format(Sys.Date()),
                 ". 'VAR' = resmi kayıt (API/kanıt sayfası); 'Dergi web sitesine göre' = derginin kendi beyanı (ekte)."),
                 adj = 0, cex = 0.6, family = "DejaVu Sans")
  grDevices::dev.off()
  f
}

res <- pmap_dfr(pairs, function(...) {
  p <- list(...); no <- p$no; pair_id <- p$pair_id
  out <- as.character(path(rdir, paste0(no, "_", slugify(p$cited_title), ".pdf")))
  row <- function(status, notes = NA, pages = NA) tibble(no, pair_id, merged_pdf = if (file_exists(out)) out else NA,
                                                         merge_status = status, merge_notes = notes, merged_pages = pages)
  mj <- path("intermediate/matches", paste0(pair_id, ".json"))
  if (!file_exists(mj)) { if (file_exists(out)) file_delete(out); return(row("Blocked", "PDF yok (no highlight result)")) }
  m <- read_json(mj)
  if (is.null(m$highlighted_pdf) || !file_exists(m$highlighted_pdf)) {
    if (file_exists(out)) file_delete(out)
    return(row("needs_review", paste("reference entry not matched:", paste(unlist(m$notes), collapse = "; "))))
  }
  jk <- pj$journal_key[pj$pair_id == pair_id][1]
  jr <- jour[jour$journal_key == jk, ][1, ]
  ck <- checks[checks$journal_key == jk, ]
  mt <- meta[meta$citing_key == p$citing_key, ][1, ]
  proofs <- na.omit(ck$proof[ck$verdict == "indexed"]); proofs <- proofs[file_exists(proofs)]
  site_row <- if (!is.null(sites)) sites[sites$journal_key == jk, ] else NULL
  site_pdf <- as.character(path("raw_data/index_pages/journal_site", paste0(jk, "_site.pdf")))
  site_pdf <- site_pdf[file_exists(site_pdf)]
  info <- info_page(p, jr, ck, mt, as.character(path(ndir, paste0(pair_id, "_index_info.pdf"))), site_row)
  front <- unique(c(info, site_pdf, proofs))

  hl <- m$highlighted_pdf
  intext <- sort(unlist(m$intext_pages)); refs <- sort(unlist(m$ref_pages))
  pages <- unique(c(1L, intext, refs))
  tmp <- path("intermediate/tmp_merge", paste0(pair_id, "_ev.pdf"))
  qpdf::pdf_subset(hl, pages = pages, output = tmp)
  qpdf::pdf_combine(c(front, tmp), output = out)
  n_front <- sum(map_int(front, qpdf::pdf_length))
  expected <- n_front + length(pages); got <- qpdf::pdf_length(out)
  chk <- system2(py, c("-c", shQuote(paste0("import pymupdf,sys; d=pymupdf.open(sys.argv[1]); ",
                 "print(','.join(str(len(list(p.annots()))) for p in d))")), shQuote(out)), stdout = TRUE)
  n_ann <- as.integer(str_split(tail(chk, 1), ",")[[1]])
  ev_idx <- if (1L %in% intext) (n_front + 1):got else (n_front + 2):got   # paper p1 is highlighted only if cited there
  ann_ok <- all(n_ann[ev_idx] > 0)
  notes <- c(if (!length(proofs) && !length(site_pdf)) "indeks kanıt sayfası yok (yalnızca bilgi sayfası)"
             else if (!length(proofs)) "indeks bilgisi dergi web sitesinden (resmi veri tabanı kanıtı yok)",
             if (got != expected) glue("page count {got} != expected {expected}"),
             if (!ann_ok) "highlight annotations missing on some evidence pages",
             if (m$status != "ok") paste(unlist(m$notes), collapse = "; "))
  status <- if (m$status == "ok" && got == expected && ann_ok) "Complete" else "needs_review"
  log_step("merged ", basename(out), " (", got, " pages) ", status)
  row(status, if (length(notes)) paste(notes, collapse = "; ") else NA, got)
})
write_csv(res, "intermediate/merged.csv")
dir_delete("intermediate/tmp_merge")
stale <- setdiff(as.character(dir_ls(rdir, glob = "*.pdf")), na.omit(res$merged_pdf))
stale <- stale[grepl("^\\d{2,3}_", basename(stale))]
if (length(stale)) file_delete(stale)
log_step("S07 done: Complete ", sum(res$merge_status == "Complete"), "/", nrow(res),
         "; needs_review ", sum(res$merge_status == "needs_review"), "; Blocked ", sum(res$merge_status == "Blocked"))
