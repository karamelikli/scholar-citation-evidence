# Execution Prompt: Google Scholar Citation Evidence Collector & PDF Package Builder (R `scholar` + VS Code)

## Role & Execution Environment
You are a coding agent working **inside VS Code** (Copilot agent mode, Claude Code, or similar) on the currently open workspace folder.
- Run every command in the **VS Code integrated terminal** (`Rscript ...`, `python ...`). Do not ask the user to run commands you can run yourself.
- R is the primary language. Python is used **only** for PDF highlighting (PyMuPDF), because no R package writes highlight annotations.
- Every step must be a standalone script that can be re-run from the terminal or from a VS Code task (`Ctrl+Shift+P` → *Tasks: Run Task*).
- Scripts must be **idempotent and resumable**: skip work whose output already exists and is valid, unless `--force` is passed.

## Objective
For one Google Scholar profile and one target year, collect every citing paper published in that year, download each citing paper's full text into `citinigs/`, capture each citing journal's index proof page, build one highlighted evidence PDF per `(cited paper, citing paper)` pair in `citation/<no>_<thecitedPaperName>.pdf`, and produce a summary table built in R.

---

## Step 0 — Ask First (Before Any Network Call)
Ask the user in chat, then write the answers to `config.yml`:
1. **Google Scholar ID** — the `user=` value from the profile URL (e.g. `B7vSqZsAAAAJ`).
2. **Target citing year** — four digits (e.g. `2026`).
3. **Folder name** — keep `citinigs/` (default) or use `citings/`.
4. **Contact email** — used for the Crossref/OpenAlex/Unpaywall "polite pool" (required by Unpaywall).
5. **Scholar session cookie (optional but recommended)** — path to a cookie file exported from the user's own logged-in browser session; it lowers the chance Scholar refuses requests. Never print, log, or commit its contents.

```yaml
# config.yml
scholar_id: "XXXXXXXXXXXX"
target_year: 2026
fulltext_dir: "citinigs"
contact_email: "name@example.org"
scholar_cookie_file: ""        # optional; also settable via SCHOLAR_COOKIE_FILE env var
request_delay_sec: 5           # seconds between Scholar requests
max_retries: 3
```

Add `config.yml` cookie path, `*.cookie`, and `.Renviron` to `.gitignore`.

---

## VS Code Workspace Setup (S01)
1. **Check tools** in the terminal and report versions: `R --version`, `Rscript -e "packageVersion('scholar')"`, `python --version`, `qpdf --version`, `ocrmypdf --version`, `tesseract --version`. Install what is missing (tell the user if admin rights are needed).
2. **Recommended extensions** → write `.vscode/extensions.json`:
   `REditorSupport.r`, `ms-python.python`, `tomoki1207.pdf` (PDF preview for visual checks).
3. **R environment** → `scripts/00_setup.R` initialises `renv` and installs:
   `scholar (>= 1.0.0)`, `yaml`, `dplyr`, `purrr`, `tidyr`, `readr`, `stringr`, `glue`, `fs`, `cli`, `httr2`, `jsonlite`, `pdftools`, `qpdf`, `writexl`, `knitr`, `chromote`/`webshot2`, `digest`.
   Then `renv::snapshot()`.
   **Hard check:** stop with a clear error if `packageVersion("scholar") < "1.0.0"` — older versions lack `get_citing_articles()`. Fall back to `remotes::install_github("YuLab-SMU/scholar")` if CRAN is behind.
4. **Python environment** → `python -m venv .venv` and `pip install pymupdf rapidfuzz`; write `requirements.txt`. Set `.vscode/settings.json` → `"python.defaultInterpreterPath": ".venv/bin/python"` (Windows: `.venv\\Scripts\\python.exe`).
5. **Tasks** → write `.vscode/tasks.json` with one task per step (`S02 Fetch Scholar` → `Rscript scripts/02_fetch_scholar.R`, …) plus `Run all` → `Rscript run_all.R`.
6. Create folders: `raw_data/scholar/`, `raw_data/metadata/`, `raw_data/pdfs/`, `raw_data/index_pages/`, `<fulltext_dir>/`, `citation/`, `intermediate/`, `scripts/`, `output/`, `logs/`.
7. Create `prompts.md`, `README.md`, `raw_data/README.md`, `.gitignore`.

---

## Shared Helpers (`scripts/utils.R`)
- `load_config()` — reads `config.yml`, validates ID/year, calls `scholar::set_scholar_cookie(file = ...)` when a cookie file is given.
- `slugify(x, max = 80)` — ASCII transliteration, spaces → `_`, strip `\/:*?"<>|`, collapse repeats, truncate at a word boundary.
- `polite_scholar(fun, ...)` — wraps every `scholar::` call with `Sys.sleep(delay)`, retries with exponential backoff, and **treats an empty result for a publication that should have citations as "refused", not "no citations"**. Log every call to `logs/scholar_calls.log`.
- `log_step()` — appends timestamped lines to `logs/run.log`.
- `cache_rds(path, expr)` — returns the cached raw file if present, otherwise evaluates and saves it (this is what makes reruns free).

---

## Pipeline Scripts & Roadmap

### S02 — Fetch citations with `scholar` → `scripts/02_fetch_scholar.R`
```r
prof  <- scholar::get_profile(id)                      # save raw → raw_data/scholar/profile.rds/json
pubs  <- scholar::get_publications(id, flush = TRUE)   # all pubs: title, author, journal, year, cites, cid, pubid

# 1) Pre-filter: only query publications that actually received citations in the target year
hist  <- purrr::map_dfr(pubs$pubid[pubs$cites > 0], \(p) {
  Sys.sleep(delay); scholar::get_article_cite_history(id, p)
})                                                     # columns: year, cites, pubid
expected <- dplyr::filter(hist, year == target_year, cites > 0)

# 2) Pull citing papers only for those publications.
#    get_citing_articles() has no year filter and returns ~10 rows per page in relevance order,
#    so size max_pages from the publication's TOTAL citation count, then filter by year locally.
citing <- purrr::map_dfr(expected$pubid, \(p) {
  n_total <- pubs$cites[pubs$pubid == p]
  scholar::get_citing_articles(id, p,
                               max_pages    = ceiling(n_total / 10) + 1,
                               delay        = delay,
                               publications = pubs)
})                                                     # columns: pubid, title, author, venue, year, cites, url, cid
pairs <- dplyr::filter(citing, year == target_year)
```
- Save **every** untouched response to `raw_data/scholar/` (`publications.rds/.csv`, `cite_history.rds`, `citing_<pubid>.rds`) *before* filtering.
- **Completeness check (required):** for each pubid compare `nrow(pairs)` with `expected$cites`. Write `output/scholar_reconciliation.csv` (`pubid`, `title`, `expected`, `retrieved`, `gap`). Gaps are normal for small differences (Scholar's year bars and its listing disagree slightly) but any gap > 0 must be reported to the user and noted in `prompts.md`.
- Assign stable keys: `citing_key` = Scholar `cid` of the citing paper (fallback: hash of normalised title); `pair_id` = `pubid` + `citing_key`. A citing paper that cites several of the researcher's works gets **one row per pair** but is **downloaded only once**.
- Assign `no` = zero-padded sequence (`01`, `02`, …; widen to `001` if > 99), ordered by cited-paper title then citing-paper title. Save `intermediate/pairs.csv`.
- If Scholar refuses (CAPTCHA/429/empty when citations are expected): stop the loop, keep what was fetched, mark S02 `Blocked`, and tell the user to (a) add/refresh the session cookie, (b) wait and re-run (cached calls are skipped), or (c) export the "Cited by" pages manually per `raw_data/README.md`.

### S02b — Enrich metadata → `scripts/02b_resolve_metadata.R`
Scholar rows have truncated author lists and venues ("…") and no DOI. For each unique citing paper:
- Query **Crossref** (`https://api.crossref.org/works?query.bibliographic=<title>&rows=3&mailto=<email>`) and/or **OpenAlex** (`https://api.openalex.org/works?search=<title>&mailto=<email>`).
- Accept a match only if title similarity ≥ 0.90 (normalised) **and** year matches ± 1; otherwise flag `needs_review`.
- Store DOI, full author list, full journal name, ISSN-L / ISSNs, publisher, OA PDF URL. Raw JSON → `raw_data/metadata/<citing_key>.json`.
- Also resolve the **cited** paper's DOI and full reference details (needed for reliable matching in S06).

### S03 — Download citing-paper PDFs → `scripts/03_download_pdfs.R`
Try sources in this order, stop at the first valid PDF:
1. OpenAlex `best_oa_location$pdf_url`
2. Unpaywall `https://api.unpaywall.org/v2/<doi>?email=<email>`
3. Scholar `url` column (when it ends in `.pdf` or the response is `application/pdf`)
4. Publisher DOI landing page (only if it serves the PDF directly)

Rules: use `httr2` with a descriptive User-Agent and the contact email; validate each file (starts with `%PDF`, `pdftools::pdf_info()` succeeds, page count > 0); save untouched to `raw_data/pdfs/<citing_key>.pdf`; record URL, date, SHA-256 in `raw_data/metadata/downloads.csv`.
Never bypass paywalls or log-ins. Anything not retrievable → status `Blocked (PDF unavailable)` with DOI/URL in `output/manual_downloads.csv`, so the user can drop the file into `raw_data/pdfs/<citing_key>.pdf` and re-run (the script picks it up automatically).

### S04 — Full-text copies → `scripts/04_copy_fulltext.R`
Copy (never move) each raw PDF to `<fulltext_dir>/<no>_<citingPaperName>.pdf`. When one citing paper maps to several pairs, create one copy per `no` so every summary-table row links to a file. Verify each copy opens and its SHA-256 matches the raw file. No Zotero.

### S05 — Journal index status & proof pages → `scripts/05_index_status.R`
- Build `intermediate/journals.csv` (unique journals by ISSN).
- Check, in order, and record the source of each verdict:
  - **Web of Science (SCIE/SSCI/AHCI/ESCI):** Clarivate Master Journal List (`mjl.clarivate.com`, search by ISSN).
  - **Scopus:** Scopus Sources list / source page by ISSN.
  - **TR Dizin:** TR Dizin journal list (for Turkish journals).
  - Others (PubMed/MEDLINE, DOAJ) when relevant.
- Capture the proof page to PDF with `chromote`/`webshot2` → `raw_data/index_pages/<issn>_<index>.pdf`, untouched, with URL and capture date in `raw_data/README.md`.
- Several of these sites require a login or block headless browsers. In that case **do not guess**: write the journal to `output/manual_index_capture.csv` with the exact search URL and instructions ("open → search ISSN → *Print → Save as PDF* → save as `raw_data/index_pages/<issn>_<index>.pdf`"), mark it `Blocked`, and continue. Re-running S05 detects manually added files.
- Journals not found in any index → status `Not indexed (checked: <list>, <date>)`; generate a one-page PDF note stating this, so the merged-PDF page order stays consistent.

### S06 — Locate, highlight, extract pages → `scripts/06_highlight.py` (called from R via `system2()`)
For each pair with a PDF:
1. **Text layer check:** if `pdftools::pdf_text()` returns < 200 characters on most pages, run `ocrmypdf --skip-text` into `intermediate/ocr/` first.
2. **Find the reference entry first** (search the References/Bibliography section, starting from the last pages): fuzzy-match the cited paper's title (`rapidfuzz` ≥ 85), confirm with first-author surname + year or DOI. Highlight every line of the matched entry (handle entries spanning two columns/pages).
3. **Detect the citation style from that entry:**
   - Numbered (`[12]`, `12.`, superscript): read the entry number, then search the body for that number inside brackets/ranges (`[12]`, `[10–14]`, `[3, 12]`) or as a superscript.
   - Author–year: search for `Surname (Year)`, `Surname et al., Year`, `Surname and Co-author, Year`, tolerating hyphenation and line breaks.
4. Highlight every in-text occurrence (yellow, `page.add_highlight_annot(quads)`); include all matching pages in ascending order, excluding the reference pages themselves.
5. Write per-pair JSON to `intermediate/matches/<pair_id>.json` (pages, match text, confidence). If no in-text citation or no reference entry is found, mark `needs_review` — **never fabricate a highlight**.
6. Render a PNG of each highlighted page to `intermediate/previews/` for quick visual checking in VS Code.

### S07 — Merge evidence PDFs → `scripts/07_merge.R`
Order is strict, using `qpdf::pdf_subset()` + `qpdf::pdf_combine()`:
1. Journal index proof page(s)
2. Citing paper page 1
3. Highlighted in-text citation page(s), ascending
4. Highlighted reference page(s), ascending

Remove duplicate pages (e.g. when an in-text citation sits on page 1 — keep page 1 once, highlighted). Save as `citation/<no>_<thecitedPaperName>.pdf`. Verify page count = expected count from the S06 JSON and that annotations survived the merge (`fitz` annotation count > 0 on evidence pages).

### S08 — Summary table → `scripts/08_build_citation_table.R`
Columns: `No`, `Cited Paper`, `Cited Year`, `Citing Paper`, `Citing Authors`, `Citing Year`, `Citing Journal`, `ISSN`, `Index Status`, `DOI / URL`, `Full-Text PDF (citinigs/)`, `Merged PDF (citation/)`, `Status`, `Notes`.
Export `output/citation_summary.csv`, `.xlsx` (`writexl`, one sheet per cited paper + an "All" sheet), and `.md` (`knitr::kable`). Add `output/summary_stats.md` with counts per cited paper, per index, and per status, plus an optional `ggplot2` bar chart `output/citations_per_paper.png`.

### S09 — Audit → `scripts/09_audit.R`
Fail loudly (non-zero exit) and print a checklist for:
- every `pairs.csv` row has a summary-table row, and vice versa;
- every `Complete` row has existing files in `<fulltext_dir>/` and `citation/`, with names that match the table exactly;
- every merged PDF: page 1 is the index proof, page 2 is the citing paper's page 1, highlight annotations present on all evidence pages;
- every raw file in `raw_data/` has a provenance row (URL, date, method, SHA-256);
- reconciliation gaps from S02 and all `Blocked` / `needs_review` rows are listed in `output/audit_report.md`.

### `run_all.R`
Runs S02 → S09 in order, stops at the first failure, and prints which step to resume from. Each script must also run on its own.

---

## Roadmap (track in `prompts.md`)
- [ ] **S01** — VS Code workspace, environments, folders, config, docs; user inputs confirmed `(P01, P02, P03)`.
- [ ] **S02** — Scholar publications, per-article history, citing articles via `get_citing_articles()`; target-year pairs saved and reconciled `(P01, P03)`. Depends on S01.
- [ ] **S02b** — DOI/author/ISSN enrichment `(P03)`. Depends on S02.
- [ ] **S03** — Raw PDFs downloaded or documented as `Blocked` `(P01)`. Depends on S02b.
- [ ] **S04** — Full-text copies in `citinigs/` `(P02)`. Depends on S03.
- [ ] **S05** — Index status + proof pages or documented manual capture `(P01)`. Depends on S02b.
- [ ] **S06** — OCR (if needed), matching, highlighting, previews `(P01)`. Depends on S03.
- [ ] **S07** — Merged evidence PDFs in `citation/` `(P01)`. Depends on S05, S06.
- [ ] **S08** — R summary table (`.md/.csv/.xlsx`) `(P01, P02)`. Depends on S04, S07.
- [ ] **S09** — Audit, finalize `prompts.md` and `README.md` `(P01, P02, P03)`. Depends on S08.

---

## Mandatory Project Rules
1. **Raw data is never modified.** Everything downloaded goes to `raw_data/` first; all processing writes elsewhere. `raw_data/README.md` lists, for each file: source URL, retrieval date, script/command, and manual retrieval steps.
2. **R first** for fetching, tables, and merging; Python only for highlighting. All scripts live in `scripts/`; outputs in `output/`.
3. **Respect source limits.** Keep a ≥ 5 s delay between Scholar requests, cache every response, never run parallel Scholar requests, never try to solve or bypass CAPTCHAs. If blocked, stop and hand back to the user.
4. **No fabrication.** Missing PDFs, unverifiable indexes, and unmatched citations are recorded as `Blocked` or `needs_review`, never filled in by guesswork.
5. **Secrets.** Cookie files and emails stay out of logs, outputs, and git.

---

## `prompts.md` Specification
Sections in this exact order:
1. **Execution prompt** — paste this full prompt.
2. **Original prompts** — dated, verbatim, stable IDs:
   - **P01 (2026-12-18):** *(Zotero storage superseded by P02.)*
   - **P02 (2026-12-18):** *(Overrides Zotero storage in P01.)*
   - **P03 (2026-12-18):** *(Adds R `scholar` package for citation retrieval and VS Code execution.)*
3. **Roadmap** — the checklist above.
4. **Work completed by step** — table: `Step | Status | What was done | Outputs or evidence | Outstanding work` (one row per step; untouched steps = `Pending` / `No work recorded`).
5. **Next steps / Resume point** — the exact next step, the VS Code task or command to run, active parameters (Scholar ID, year), blockers (e.g. files awaiting manual upload), and which files to open first.

**Status rules:** allowed statuses are `Pending`, `In progress`, `Blocked`, `Complete`. Tick `[x]` only with observed evidence (file paths, counts, audit output, or user confirmation) cited in the work log. Update roadmap, work log, and resume point together after every step. New user instructions become `P04`, `P05`, … verbatim; reopen any step whose acceptance criteria change.

**Resuming in a new chat or with another agent:** read `prompts.md` first, run `Rscript scripts/09_audit.R --quick` to confirm the recorded state, then continue from the resume point. Do not repeat completed steps.

---

## `README.md` (keep in sync with the code)
- **Overview** — purpose and workflow in a few lines.
- **Capabilities** — bullet list of what the pipeline does today.
- **Requirements** — R ≥ 4.3, `scholar` ≥ 1.0.0, Python 3.10+, qpdf, ocrmypdf/tesseract, Chrome (for `chromote`), VS Code extensions.
- **Usage** — edit `config.yml`; run `Rscript run_all.R` or the VS Code tasks; how to add manual PDFs/index pages and re-run.
- **Outputs** — `citinigs/`, `citation/`, `output/`, `raw_data/`.
- **Project layout** — tree of key files and folders.
- **Known limitations** — Scholar rate limits and listing/year-count mismatches, paywalled PDFs, index sites requiring login, highlight matching on unusual citation styles.

---

## Final Deliverables & Acceptance Criteria
1. `citinigs/` — one readable full-text PDF per available pair, named `<no>_<citingPaperName>.pdf`, matching the table.
2. `citation/<no>_<thecitedPaperName>.pdf` — page 1 index proof, page 2 citing paper's first page, then highlighted in-text page(s), then highlighted reference page(s).
3. `output/citation_summary.{md,csv,xlsx}` — built by `scripts/08_build_citation_table.R`, 1:1 with both folders; plus `scholar_reconciliation.csv`, `manual_downloads.csv`, `manual_index_capture.csv`, `audit_report.md`.
4. `raw_data/` + `raw_data/README.md` — untouched Scholar exports, metadata JSON, PDFs, and index captures with full provenance.
5. `.vscode/` (tasks, settings, extensions), `renv.lock`, `requirements.txt`, `run_all.R` — the whole pipeline re-runs from a fresh clone.
6. `prompts.md` and `README.md` — current audit log, resume point, and documentation.

---
