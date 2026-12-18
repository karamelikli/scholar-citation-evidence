# S01 — R environment setup (renv) for the citation evidence pipeline
# Usage: Rscript scripts/00_setup.R
# pdftools needs system libs first (Debian/Ubuntu): sudo apt-get install -y libpoppler-cpp-dev
# OCR (optional, scanned PDFs):                       sudo apt-get install -y ocrmypdf tesseract-ocr tesseract-ocr-tur
pkgs <- c("scholar", "yaml", "dplyr", "purrr", "tidyr", "readr", "stringr", "stringi", "glue", "fs", "cli",
          "httr2", "jsonlite", "rvest", "qpdf", "writexl", "knitr", "ggplot2", "chromote", "webshot2", "digest", "remotes")
optional <- c("pdftools")

if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv", repos = "https://cloud.r-project.org")
if (!file.exists("renv.lock")) renv::init(bare = TRUE, restart = FALSE)
renv::install(pkgs, prompt = FALSE)
for (p in optional) tryCatch(renv::install(p, prompt = FALSE),
                             error = function(e) message("Optional package ", p, " not installed: ", conditionMessage(e)))

if (packageVersion("scholar") < "1.0.0") {
  message("CRAN scholar < 1.0.0; installing from GitHub")
  renv::install("YuLab-SMU/scholar", prompt = FALSE)
}
if (packageVersion("scholar") < "1.0.0") stop("scholar >= 1.0.0 is required (get_citing_articles()).")
renv::snapshot(prompt = FALSE)
message("R setup done. Python: python3 -m venv .venv && .venv/bin/pip install -r requirements.txt")
