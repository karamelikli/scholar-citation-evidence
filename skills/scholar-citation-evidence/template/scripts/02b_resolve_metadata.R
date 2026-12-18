# S02b — Enrich citing & cited papers with DOI, full authors, journal, ISSN, OA PDF URL
# Sources: OpenAlex (primary), Crossref (fallback). Raw JSON -> raw_data/metadata/
# Usage: Rscript scripts/02b_resolve_metadata.R [--force]
source("scripts/utils.R")
cfg <- load_config()
mdir <- "raw_data/metadata"
dir_create(mdir)
pairs <- read_csv("intermediate/pairs.csv", show_col_types = FALSE, col_types = cols(.default = "c"))
log_step("S02b start: ", n_distinct(pairs$citing_key), " citing, ", n_distinct(pairs$pubid), " cited papers")

enc <- function(x) utils::URLencode(x, reserved = TRUE)

fetch_raw <- function(key, title) {
  f <- path(mdir, paste0(key, ".json"))
  if (!FORCE && file_exists(f)) return(read_json(f, simplifyVector = FALSE))
  q <- substr(norm_title(title), 1, 250)
  oa <- api_get_json(glue("https://api.openalex.org/works?search={enc(q)}&per-page=5&mailto={cfg$contact_email}"), cfg)
  Sys.sleep(0.3)
  cr <- api_get_json(glue("https://api.crossref.org/works?query.bibliographic={enc(q)}&rows=3&mailto={cfg$contact_email}"), cfg)
  Sys.sleep(0.3)
  raw <- list(query_title = title, retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
              openalex = oa, crossref = cr)
  if (is.null(oa) && is.null(cr)) { log_step("S02b: both APIs failed for ", key, " — not cached, re-run later"); return(raw) }
  write_json(raw, f, auto_unbox = TRUE, pretty = TRUE, null = "null")
  add_provenance(f, "https://api.openalex.org/works?search=… ; https://api.crossref.org/works?query.bibliographic=…",
                 "scripts/02b_resolve_metadata.R (API search by title)")
  raw
}

g <- function(x, ...) { for (k in list(...)) { if (!is.list(x) || is.null(x[[k]])) return(NA); x <- x[[k]] }; if (is.null(x)) NA else x }
clean_doi <- function(d) if (is.na(d)) NA else sub("^https?://(dx\\.)?doi\\.org/", "", d)

pick <- function(raw, title, year) {
  year <- suppressWarnings(as.integer(year))
  cands <- list()
  for (w in raw$openalex$results %||% list()) {
    auth <- vapply(w$authorships %||% list(), function(a) g(a, "author", "display_name") %||% NA_character_, "")
    so   <- g(w, "primary_location", "source")
    cands[[length(cands) + 1]] <- tibble(
      src = "openalex", m_title = g(w, "title") %||% "", m_year = as.integer(g(w, "publication_year")),
      doi = clean_doi(g(w, "doi")), authors = paste(auth, collapse = "; "),
      journal = g(so, "display_name"), issn_l = g(so, "issn_l"),
      issns = paste(unlist(g(so, "issn")), collapse = "; "),
      publisher = g(so, "host_organization_name"),
      oa_pdf_url = g(w, "best_oa_location", "pdf_url") %||% NA,
      oa_url = g(w, "open_access", "oa_url") %||% NA, openalex_id = g(w, "id"))
  }
  for (w in raw$crossref$message$items %||% list()) {
    auth <- vapply(w$author %||% list(), function(a) paste(a$given %||% "", a$family %||% ""), "")
    yr <- g(w, "issued", "date-parts"); yr <- if (length(yr)) as.integer(yr[[1]][[1]] %||% NA) else NA
    cands[[length(cands) + 1]] <- tibble(
      src = "crossref", m_title = unlist(w$title)[1] %||% "", m_year = yr, doi = w$DOI %||% NA,
      authors = paste(trimws(auth), collapse = "; "),
      journal = unlist(w$`container-title`)[1] %||% NA, issn_l = NA,
      issns = paste(unlist(w$ISSN), collapse = "; "), publisher = w$publisher %||% NA,
      oa_pdf_url = NA, oa_url = NA, openalex_id = NA)
  }
  if (!length(cands)) return(tibble(match_source = NA, title_sim = 0, needs_review = TRUE))
  cands <- bind_rows(cands) |>
    mutate(title_sim = map_dbl(m_title, ~ title_sim(.x, title)),
           year_ok = is.na(year) | (!is.na(m_year) & abs(m_year - year) <= 1),
           accept = title_sim >= 0.90 & year_ok) |>
    arrange(desc(accept), desc(title_sim), src != "openalex")
  best <- cands[1, ]
  # Fill ISSN / OA from the other source when the same DOI appears there
  if (!is.na(best$doi)) {
    same <- cands |> filter(tolower(doi) == tolower(best$doi))
    for (col in c("issn_l", "issns", "publisher", "journal", "oa_pdf_url", "oa_url", "openalex_id"))
      if (is.na(best[[col]]) || !nzchar(best[[col]])) best[[col]] <- na.omit(c(same[[col]][nzchar(same[[col]] %||% "")], NA))[1]
  }
  # a weak match (wrong paper) must not lend its DOI/journal/ISSN/PDF links to the citing paper
  if (!best$accept && best$title_sim < 0.85)
    for (col in c("doi", "authors", "journal", "issn_l", "issns", "publisher", "oa_pdf_url", "oa_url", "openalex_id"))
      best[[col]] <- NA
  best |> transmute(match_source = src, matched_title = m_title, matched_year = m_year, doi, authors,
                    journal, issn_l, issns, publisher, oa_pdf_url, oa_url, openalex_id,
                    title_sim = round(title_sim, 3), needs_review = !accept)
}

citing_u <- pairs |> distinct(citing_key, citing_title, citing_year)
citing_meta <- pmap_dfr(citing_u, function(citing_key, citing_title, citing_year) {
  raw <- fetch_raw(citing_key, citing_title)
  bind_cols(tibble(citing_key = citing_key), pick(raw, citing_title, citing_year))
})
write_csv(citing_meta, "intermediate/citing_metadata.csv")

cited_u <- pairs |> distinct(pubid, cited_title, cited_year)
cited_meta <- pmap_dfr(cited_u, function(pubid, cited_title, cited_year) {
  raw <- fetch_raw(paste0("cited_", pubid), cited_title)
  bind_cols(tibble(pubid = pubid), pick(raw, cited_title, cited_year))
})
write_csv(cited_meta, "intermediate/cited_metadata.csv")

log_step("S02b done: citing matched ", sum(!citing_meta$needs_review), "/", nrow(citing_meta),
         "; cited matched ", sum(!cited_meta$needs_review), "/", nrow(cited_meta))
if (any(citing_meta$needs_review)) {
  cli_alert_warning("needs_review (citing):")
  print(citing_meta |> filter(needs_review) |> left_join(citing_u, by = "citing_key") |>
          select(citing_key, citing_title, matched_title, title_sim), n = Inf, width = 200)
}
