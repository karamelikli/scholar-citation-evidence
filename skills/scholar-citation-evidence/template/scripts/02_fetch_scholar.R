# S02 — Fetch publications, per-article cite history and citing articles from Google Scholar
# Usage: Rscript scripts/02_fetch_scholar.R [--force]
source("scripts/utils.R")
if (packageVersion("scholar") < "1.0.0")
  cli_abort("scholar >= 1.0.0 required (get_citing_articles). Run: remotes::install_github('YuLab-SMU/scholar')")

cfg   <- load_config()
id    <- cfg$scholar_id
year  <- cfg$target_year
delay <- cfg$request_delay_sec
sdir  <- "raw_data/scholar"
dir_create(c(sdir, "intermediate", "output"))
log_step("S02 start: scholar_id=", id, " year=", year)

blocked <- FALSE
block_msg <- NULL
run_guarded <- function(expr) tryCatch(expr, scholar_refused = function(e) {
  blocked <<- TRUE; block_msg <<- conditionMessage(e); NULL
})

# ---- profile & publications -----------------------------------------------
prof <- cache_rds(path(sdir, "profile.rds"),
                  polite_scholar(scholar::get_profile, id, cfg = cfg, label = "profile"))
write_json(prof, path(sdir, "profile.json"), auto_unbox = TRUE, pretty = TRUE)

pubs <- cache_rds(path(sdir, "publications.rds"),
                  polite_scholar(scholar::get_publications, id, flush = TRUE, cfg = cfg,
                                 expect_rows = TRUE, label = "publications"))
write_csv(pubs, path(sdir, "publications.csv"))
log_step("Profile: ", prof$name, " | publications: ", nrow(pubs), " | total cites: ", sum(pubs$cites, na.rm = TRUE))

# ---- 0) saved browser pages (raw_data/scholar/manual/) take precedence ---------
source("scripts/02a_parse_manual_scholar.R")
manual <- parse_manual_dir()
manual_pubs <- unique(manual$expected$pubid %||% character())
manual_index <- pubs$pubid[!is.na(pubs$cites) & pubs$cites > 0]
manual_index_file <- path(sdir, "manual", "_checked_no_results.txt")  # pubids whose filtered page showed 0 results
zero_pubs <- if (file_exists(manual_index_file)) trimws(readLines(manual_index_file)) else character()

# ---- 1) per-article cite history (pre-filter) for the remaining papers ----------
cited_pubs <- setdiff(manual_index, c(manual_pubs, zero_pubs))
hist <- map_dfr(cited_pubs, function(p) {
  if (blocked) return(NULL)
  f <- path(sdir, "cite_history", paste0(p, ".rds"))
  run_guarded(cache_rds(f, {
    h <- polite_scholar(scholar::get_article_cite_history, id, p, cfg = cfg, expect_rows = TRUE,
                        label = p)  # cites > 0, so empty = refused (e.g. "Verifying…" bot page)
    h$pubid <- p; h
  }))
})
if (!blocked && nrow(hist)) saveRDS(hist, path(sdir, "cite_history.rds"))
expected_api <- if (nrow(hist)) hist |> filter(year == !!year, cites > 0) |> select(pubid, expected = cites) else
  tibble(pubid = character(), expected = integer())
expected <- bind_rows(manual$expected, expected_api)
log_step("Publications with ", year, " citations: ", nrow(expected), " (", length(manual_pubs),
         " from saved pages) | expected citing papers: ", sum(expected$expected))

# ---- 2) citing articles for those publications ----------------------------
citing_api <- map_dfr(expected_api$pubid, function(p) {
  if (blocked) return(NULL)
  n_total <- pubs$cites[pubs$pubid == p][1]
  f <- path(sdir, paste0("citing_", p, ".rds"))
  run_guarded(cache_rds(f, {
    polite_scholar(scholar::get_citing_articles, id, p,
                   max_pages = ceiling(n_total / 10) + 1, delay = delay,
                   publications = pubs, cfg = cfg, expect_rows = TRUE, label = p)
  }))
})
citing <- bind_rows(manual$rows, citing_api)
if (nrow(citing)) write_csv(citing, "intermediate/citing_all.csv")

if (blocked) {
  log_step("S02 BLOCKED: ", block_msg)
  cli_alert_danger(c("Scholar refused requests for: ", paste(setdiff(cited_pubs, hist$pubid), collapse = ", "),
    "\nFetched data is cached. Options:\n",
    "  (a) add/refresh the session cookie (config.yml scholar_cookie_file),\n",
    "  (b) wait and re-run (cached calls are skipped),\n",
    "  (c) save 'Cited by' pages from a real browser to raw_data/scholar/manual/ (see raw_data/README.md)."))
  quit(status = 2)
}

# ---- 3) target-year pairs, keys and numbering ------------------------------
citing$year <- suppressWarnings(as.integer(citing$year))
pairs <- citing |>
  filter(year == !!year) |>
  mutate(citing_key = ifelse(!is.na(cid) & nzchar(cid), as.character(cid),
                             substr(vapply(norm_title(title), digest::digest, "", algo = "md5"), 1, 12))) |>
  distinct(pubid, citing_key, .keep_all = TRUE) |>
  left_join(pubs |> select(pubid, cited_title = title, cited_author = author,
                           cited_journal = journal, cited_year = year, cited_cid = cid),
            by = "pubid") |>
  rename(citing_title = title, citing_author = author, citing_venue = venue,
         citing_year = year, citing_cites = cites, citing_url = url) |>
  mutate(scholar_pdf_url = if ("pdf_url" %in% names(citing)) pdf_url else NA_character_) |>
  arrange(cited_title, citing_title)

w <- if (nrow(pairs) > 99) 3 else 2
pairs <- pairs |>
  mutate(no = formatC(row_number(), width = w, flag = "0"),
         pair_id = paste0(pubid, "__", citing_key)) |>
  relocate(no, pair_id, pubid, citing_key)
write_csv(pairs, "intermediate/pairs.csv")

# ---- 4) reconciliation -----------------------------------------------------
recon <- expected |>
  left_join(pubs |> select(pubid, title), by = "pubid") |>
  left_join(count(pairs, pubid, name = "retrieved"), by = "pubid") |>
  mutate(retrieved = coalesce(retrieved, 0L), gap = expected - retrieved) |>
  select(pubid, title, expected, retrieved, gap)
write_csv(recon, "output/scholar_reconciliation.csv")

log_step("S02 done: ", nrow(pairs), " pairs, ", n_distinct(pairs$citing_key), " unique citing papers; ",
         "total gap = ", sum(recon$gap))
print(recon, n = Inf)
if (any(recon$gap != 0)) cli_alert_warning("Reconciliation gaps present — see output/scholar_reconciliation.csv")
