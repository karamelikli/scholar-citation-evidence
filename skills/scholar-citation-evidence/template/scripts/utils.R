# scripts/utils.R — shared helpers for the citation evidence pipeline
suppressPackageStartupMessages({
  library(yaml); library(dplyr); library(purrr); library(readr)
  library(stringr); library(glue); library(fs); library(cli); library(jsonlite)
})

PROJECT_ROOT <- normalizePath(".")
ARGS  <- commandArgs(trailingOnly = TRUE)
FORCE <- "--force" %in% ARGS

# ---- logging ---------------------------------------------------------------
log_step <- function(..., file = "logs/run.log") {
  dir_create(path_dir(file))
  msg <- paste0(format(Sys.time(), "%Y-%m-%d %H:%M:%S"), " | ", paste0(...))
  cat(msg, "\n", file = file, append = TRUE)
  cli_alert_info(paste0(...))
}

# ---- config ----------------------------------------------------------------
load_config <- function(path = "config.yml") {
  if (!file_exists(path)) cli_abort("config.yml not found — run Step 0 first.")
  cfg <- read_yaml(path)
  if (!grepl("^[A-Za-z0-9_-]{12}$", cfg$scholar_id)) cli_abort("Invalid scholar_id: {cfg$scholar_id}")
  if (!grepl("^\\d{4}$", as.character(cfg$target_year))) cli_abort("Invalid target_year")
  cfg$target_year <- as.integer(cfg$target_year)
  cfg$request_delay_sec <- max(5, as.numeric(cfg$request_delay_sec %||% 5))
  cfg$max_retries <- as.integer(cfg$max_retries %||% 3)
  cookie <- Sys.getenv("SCHOLAR_COOKIE_FILE", cfg$scholar_cookie_file %||% "")
  if (nzchar(cookie)) {
    if (!file_exists(cookie)) cli_abort("Cookie file not found (path not shown for privacy).")
    if ("set_scholar_cookie" %in% getNamespaceExports("scholar")) {
      scholar::set_scholar_cookie(file = cookie)
    } else cli_warn("This scholar version has no set_scholar_cookie(); cookie ignored.")
  }
  cfg
}

# ---- names -----------------------------------------------------------------
slugify <- function(x, max = 80) {
  x <- ifelse(is.na(x) | !nzchar(trimws(x)), "unknown", x)
  x <- stringi::stri_trans_general(x, "Any-Latin; Latin-ASCII")
  x <- gsub("[\\\\/:*?\"<>|]", "", x)
  x <- gsub("[^A-Za-z0-9 _-]", "", x)
  x <- gsub("\\s+", "_", trimws(x))
  x <- gsub("_+", "_", x)
  vapply(x, function(s) {
    if (nchar(s) <= max) return(s)
    cut <- substr(s, 1, max)
    b <- max(gregexpr("_", cut)[[1]])
    if (b > max / 2) substr(cut, 1, b - 1) else cut
  }, character(1), USE.NAMES = FALSE)
}

norm_title <- function(x) {
  x <- tolower(stringi::stri_trans_general(x, "Any-Latin; Latin-ASCII"))
  x <- gsub("[^a-z0-9 ]", " ", x)
  trimws(gsub("\\s+", " ", x))
}

title_sim <- function(a, b) {
  a <- norm_title(a); b <- norm_title(b)
  if (!nzchar(a) || !nzchar(b)) return(0)
  1 - utils::adist(a, b)[1, 1] / max(nchar(a), nchar(b))
}

# ---- caching ---------------------------------------------------------------
cache_rds <- function(path, expr, force = FORCE) {
  if (!force && file_exists(path)) return(readRDS(path))
  val <- force(expr)
  dir_create(path_dir(path))
  saveRDS(val, path)
  val
}

sha256_file <- function(path) digest::digest(file = path, algo = "sha256")

# ---- polite Scholar wrapper -----------------------------------------------
ScholarRefused <- function(msg) structure(class = c("scholar_refused", "error", "condition"),
                                          list(message = msg, call = NULL))

polite_scholar <- function(fun, ..., cfg, expect_rows = FALSE, label = "") {
  fname <- deparse(substitute(fun))
  for (i in seq_len(cfg$max_retries)) {
    Sys.sleep(cfg$request_delay_sec * (if (i > 1) 2^(i - 1) else 1))
    res <- tryCatch(fun(...), error = function(e) e)
    ok  <- !inherits(res, "error") &&
           !(expect_rows && (is.null(res) || (is.data.frame(res) && nrow(res) == 0)))
    status <- if (ok) "ok" else if (inherits(res, "error")) paste("error:", conditionMessage(res)) else "empty (treated as refused)"
    cat(format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "|", fname, "|", label, "| try", i, "|",
        gsub("\n", " ", status), "\n", file = "logs/scholar_calls.log", append = TRUE)
    if (ok) return(res)
    if (inherits(res, "error") && grepl("429|captcha|unusual traffic|503", conditionMessage(res), ignore.case = TRUE)) break
  }
  stop(ScholarRefused(glue("Scholar refused or returned nothing for {fname} {label}")))
}

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0 || (length(a) == 1 && is.na(a))) b else a

# ---- HTTP (non-Scholar APIs) ----------------------------------------------
api_get_json <- function(url, cfg) {
  req <- httr2::request(url) |>
    httr2::req_user_agent(glue("citation-evidence-pipeline/1.0 (mailto:{cfg$contact_email})")) |>
    httr2::req_retry(max_tries = 3) |>
    httr2::req_timeout(60) |>
    httr2::req_error(is_error = function(r) FALSE)
  resp <- tryCatch(httr2::req_perform(req), error = function(e) {
    log_step("HTTP error: ", sub("\\?.*", "", url), " — ", conditionMessage(e)); NULL })
  if (is.null(resp) || httr2::resp_status(resp) != 200) return(NULL)
  httr2::resp_body_json(resp, simplifyVector = FALSE)
}

# ---- provenance ------------------------------------------------------------
add_provenance <- function(file, url, method) {
  p <- "raw_data/provenance.csv"
  row <- tibble(file = as.character(file), source_url = url,
                retrieved = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
                method = method, sha256 = sha256_file(file))
  old <- if (file_exists(p)) read_csv(p, show_col_types = FALSE, col_types = cols(.default = "c")) else NULL
  out <- bind_rows(filter(old %||% row[0, ], .data$file != row$file), row)
  write_csv(out, p)
}
