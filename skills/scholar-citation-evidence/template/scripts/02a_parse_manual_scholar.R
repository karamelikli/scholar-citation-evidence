# S02a — Parse saved Google Scholar "Cited by" pages (filtered to the target year)
# Input : raw_data/scholar/manual/citing_<pubid>_p<N>.html   (saved untouched from a real browser,
#         URL: https://scholar.google.com/scholar?hl=en&cites=<cid>&as_ylo=<year>&as_yhi=<year>&start=<10*(N-1)>)
# Output: intermediate/citing_manual.rds/.csv (same columns as scholar::get_citing_articles + pdf_url)
#         intermediate/expected_manual.csv (pubid, expected = "About N results" on page 1)
# Sourced by scripts/02_fetch_scholar.R; can also run alone.
source("scripts/utils.R")
suppressPackageStartupMessages(library(rvest))

parse_cited_by_page <- function(f) {
  doc <- read_html(f, encoding = "UTF-8")
  pubid <- sub("^citing_(.+)_p\\d+\\.html?$", "\\1", basename(f))
  hdr <- html_text2(html_element(doc, "#gs_ab_md"))
  n <- suppressWarnings(as.integer(gsub("[^0-9]", "", str_extract(hdr %||% "", "([0-9][0-9.,]*) result"))))
  items <- html_elements(doc, "div.gs_r.gs_or.gs_scl")
  rows <- map_dfr(items, function(it) {
    h3 <- html_element(it, "h3.gs_rt")
    title <- html_text2(h3) |> str_remove_all("^(\\[[A-Z]+\\]\\s*)+") |> str_squish()
    a  <- html_text2(html_element(it, "div.gs_a")) |> str_squish()
    parts <- str_split(a, " - ", n = 3)[[1]]
    mid <- parts[2] %||% ""
    yr <- str_extract_all(mid, "\\b(19|20)\\d{2}\\b")[[1]]
    tibble(pubid = pubid, title = title,
           author = parts[1] %||% NA,
           venue = str_squish(str_remove(mid, ",?\\s*\\b(19|20)\\d{2}\\b\\s*$")),
           year = if (length(yr)) as.integer(tail(yr, 1)) else NA_integer_,
           publisher_host = parts[3] %||% NA,
           cites = suppressWarnings(as.integer(str_extract(
             html_text2(html_element(it, "div.gs_fl a[href*='cites=']")) %||% "", "\\d+"))),
           url = html_attr(html_element(h3, "a"), "href"),
           pdf_url = html_attr(html_element(it, "div.gs_ggs a"), "href"),
           cid = html_attr(it, "data-cid"),
           gs_a_raw = a, source_file = f)
  })
  list(rows = rows, expected = tibble(pubid = pubid, page = f, expected = n))
}

# Same item fields captured as JSON by Claude in Chrome (DOM extract: cid, title, gs_a, url, pdf_url, cited_by)
parse_cited_by_json <- function(f) {
  j <- read_json(f)
  pubid <- sub("^citing_(.+)_p\\d+\\.json$", "\\1", basename(f))
  n <- suppressWarnings(as.integer(gsub("[^0-9]", "", str_extract(j$hdr %||% "", "([0-9][0-9.,]*) result"))))
  rows <- map_dfr(j$items, function(it) {
    a <- str_squish(it$gs_a %||% "")
    parts <- str_split(a, " - ", n = 3)[[1]]
    mid <- if (length(parts) >= 3) parts[2] else ""
    yr <- str_extract_all(mid, "\\b(19|20)\\d{2}\\b")[[1]]
    tibble(pubid = pubid,
           title = str_squish(str_remove_all(it$title %||% "", "^(\\[[A-Z]+\\]\\s*)+")),
           author = parts[1] %||% NA,
           venue = if (nzchar(mid)) str_squish(str_remove(mid, ",?\\s*\\b(19|20)\\d{2}\\b\\s*$")) else NA_character_,
           year = if (length(yr)) as.integer(tail(yr, 1)) else NA_integer_,
           publisher_host = tail(parts, 1) %||% NA,
           cites = suppressWarnings(as.integer(str_extract(it$cited_by %||% "", "\\d+"))),
           url = it$url %||% NA_character_, pdf_url = it$pdf_url %||% NA_character_,
           cid = it$cid %||% NA_character_, gs_a_raw = a, source_file = as.character(f))
  })
  list(rows = rows, expected = tibble(pubid = pubid, page = as.character(f), expected = n))
}

parse_manual_dir <- function(dir = "raw_data/scholar/manual", year = NULL) {
  files <- dir_ls(dir, regexp = "citing_.+_p\\d+\\.(html?|json)$", fail = FALSE)
  if (!length(files)) return(NULL)
  parsed <- map(files, \(f) if (grepl("\\.json$", f)) parse_cited_by_json(f) else parse_cited_by_page(f))
  rows <- bind_rows(map(parsed, "rows")) |> distinct(pubid, cid, title, .keep_all = TRUE)
  # pages were filtered to the target year (as_ylo = as_yhi = year); an item whose author line shows no
  # year is assigned that year by Scholar's own filter -> use it, and flag it
  year <- year %||% tryCatch(load_config()$target_year, error = function(e) NA_integer_)
  rows <- rows |> mutate(year_from_filter = is.na(year), year = coalesce(year, as.integer(!!year)))
  exp  <- bind_rows(map(parsed, "expected")) |> filter(grepl("_p1\\.(html?|json)$", page)) |>
    select(pubid, expected)
  # a page with < 10 results and no "About N" header: count rows instead
  exp <- exp |> left_join(count(rows, pubid, name = "n_rows"), by = "pubid") |>
    mutate(expected = coalesce(expected, n_rows)) |> select(pubid, expected)
  saveRDS(rows, "intermediate/citing_manual.rds"); write_csv(rows, "intermediate/citing_manual.csv")
  write_csv(exp, "intermediate/expected_manual.csv")
  log_step("S02a parsed ", length(files), " saved pages -> ", nrow(rows), " citing rows for ",
           n_distinct(rows$pubid), " cited papers")
  list(rows = rows, expected = exp)
}

if (sys.nframe() == 0) invisible(parse_manual_dir())
