# S05b — Save the journal's own indexing page as PDF proof (raw_data/index_pages/journal_site/<journal_key>_site.pdf)
# Input : raw_data/index_pages/journal_site/journal_sites.csv  (journal_key, url, needle, indexes_listed, ... — collected
#         from the journal websites, e.g. with Claude in Chrome)
# Pages that are bot checks (Cloudflare, CAPTCHA) are rejected; only the page(s) containing `needle` are kept.
# Usage: Rscript scripts/05b_journal_site_capture.R [--force]
source("scripts/utils.R")
cfg <- load_config()
sdir <- "raw_data/index_pages/journal_site"
f <- path(sdir, "journal_sites.csv")
if (!file_exists(f)) { cli_alert_info("No {f}; nothing to capture."); quit(status = 0) }
js <- read_csv(f, show_col_types = FALSE, col_types = cols(.default = "c"))
py <- if (.Platform$OS.type == "windows") ".venv/Scripts/python.exe" else ".venv/bin/python"
dir_create("intermediate/tmp_site")
if (!any(grepl("journal_sites.csv", read_csv("raw_data/provenance.csv", show_col_types = FALSE)$file)))
  add_provenance(f, "journal websites (see url column)", "Claude in Chrome: verbatim index list from journal website")
res <- pmap_dfr(js, function(...) {
  r <- list(...); dest <- path(sdir, paste0(r$journal_key, "_site.pdf"))
  if (!FORCE && file_exists(dest)) return(tibble(journal_key = r$journal_key, status = "exists"))
  tmp <- path("intermediate/tmp_site", paste0(r$journal_key, ".pdf"))
  ok <- tryCatch({ webshot2::webshot(r$url, file = tmp, delay = 4, vwidth = 1280); file_exists(tmp) },
                 error = function(e) FALSE)
  if (!ok) return(tibble(journal_key = r$journal_key, status = "capture failed"))
  # keep the page with the needle (and the next one, in case the list continues); reject bot-check pages
  code <- paste0("import sys,pymupdf\n",
    "d=pymupdf.open(sys.argv[1]); t=[p.get_text() for p in d]; a=' '.join(t).lower()\n",
    "bad=any(x in a for x in ['verify you are human','just a moment','security verification','captcha','unusual traffic','access denied'])\n",
    "hit=[i for i,x in enumerate(t) if sys.argv[2].lower() in x.lower()]\n",
    "keep=set()\n",
    "if hit:\n",
    "  h=hit[0]; r=d[h].search_for(sys.argv[2]) or d[h].search_for(sys.argv[2].split()[0]); y=r[0].y0/d[h].rect.height if r else 0.5\n",
    "  keep={h-1,h} if (y<0.3 and h>0) else {h, min(h+1,len(d)-1)}\n",
    "print('BOT' if bad else ('NONE' if not hit else ','.join(str(i+1) for i in sorted(keep))))")
  out <- tail(system2(py, c("-c", shQuote(code), shQuote(tmp), shQuote(r$needle)), stdout = TRUE, stderr = FALSE), 1)
  if (identical(out, "BOT"))  return(tibble(journal_key = r$journal_key, status = "rejected (bot-check page)"))
  if (identical(out, "NONE")) return(tibble(journal_key = r$journal_key, status = "rejected (index list not on captured page)"))
  qpdf::pdf_subset(tmp, pages = as.integer(str_split(out, ",")[[1]]), output = dest)
  add_provenance(dest, r$url, "scripts/05b_journal_site_capture.R (webshot2, pages with the index list)")
  cat(glue("- `{dest}` — {r$url} — captured {format(Sys.time(), '%Y-%m-%d %H:%M')} by scripts/05b_journal_site_capture.R\n\n"),
      file = "raw_data/README.md", append = TRUE)
  tibble(journal_key = r$journal_key, status = paste("saved pages", out))
})
dir_delete("intermediate/tmp_site")
print(res, n = Inf)
log_step("S05b done: ", sum(grepl("saved|exists", res$status)), "/", nrow(res), " journal-site proof pages")
