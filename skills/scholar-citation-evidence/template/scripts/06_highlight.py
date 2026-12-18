#!/usr/bin/env python3
"""S06 — locate the reference entry and in-text citations of the cited paper, highlight them.

Called by scripts/06_run_highlight.R:
    .venv/bin/python scripts/06_highlight.py intermediate/highlight_jobs.json [--force]

Each job: {pair_id, pdf, cited_title, surname, year, doi}
Writes, per pair:
    intermediate/highlighted/<pair_id>.pdf   full citing paper with yellow highlight annotations
    intermediate/matches/<pair_id>.json      pages, matched text, style, confidence, status
    intermediate/previews/<pair_id>_p<N>.png preview of each highlighted page
Never fabricates: if the reference entry or in-text citation is not found, status = needs_review.
"""
import json
import os
import re
import shutil
import subprocess
import sys
import unicodedata

import pymupdf
from rapidfuzz import fuzz

HL_DIR, MATCH_DIR, PREV_DIR, OCR_DIR = ("intermediate/highlighted", "intermediate/matches",
                                         "intermediate/previews", "intermediate/ocr")
REF_HEAD = re.compile(r"^\s*(\d+\.?\s*)?(references?|bibliography|kaynaklar|kaynak[cç]a|literature cited|"
                      r"works cited|referanslar|literat[uü]r)\s*:?\s*$", re.I)
YELLOW = (1, 1, 0)


def norm(s):
    s = unicodedata.normalize("NFKD", s or "")
    s = "".join(c for c in s if not unicodedata.combining(c)).lower()
    s = s.replace("ı", "i")
    return re.sub(r"\s+", " ", re.sub(r"[^a-z0-9 ]", " ", s)).strip()


def page_lines(page):
    """Lines as (text, rect), in reading order of the text layer."""
    out = []
    for b in page.get_text("dict")["blocks"]:
        for ln in b.get("lines", []):
            t = "".join(sp["text"] for sp in ln["spans"]).strip()
            if t:
                out.append((t, pymupdf.Rect(ln["bbox"])))
    return out


def needs_ocr(doc):
    short = sum(1 for p in doc if len(p.get_text().strip()) < 200)
    return short > len(doc) / 2


def find_ref_start(doc):
    """Last page/line that is a References heading; fall back to None."""
    for pno in range(len(doc) - 1, -1, -1):
        for i, (t, r) in enumerate(page_lines(doc[pno])):
            if REF_HEAD.match(t):
                return pno, r.y1
    return None


NUM_LABEL = re.compile(r"^\s*\[?(\d{1,3})[\].)]?\s*$")        # a number alone on its line
NUM_START = re.compile(r"^\s*\[?(\d{1,3})[\].)]\s")


def segment_entries(doc, start_pno, start_y):
    """Group reference lines into entries. Numbered lists: a new entry starts only at a number label
    (also a label alone on its own line). Otherwise: a line at the column's left margin that starts
    with a capitalised surname (hanging-indent author-year styles)."""
    all_lines = []
    for pno in range(start_pno, len(doc)):
        lines = [(t, r) for t, r in page_lines(doc[pno]) if not (pno == start_pno and r.y0 < start_y)]
        mid = doc[pno].rect.width / 2
        col_left = {}
        for t, r in lines:
            c = 0 if r.x0 < mid else 1
            col_left[c] = min(col_left.get(c, 1e9), r.x0)
        for t, r in lines:
            c = 0 if r.x0 < mid else 1
            all_lines.append((pno, t, r, r.x0 - col_left[c] < 4))
    # numbered list = a chain of consecutive labels n, n+1, n+2, ... (stray page/volume numbers are ignored)
    cands = []
    for i, (_, t, _, _) in enumerate(all_lines):
        m = NUM_START.match(t) or NUM_LABEL.match(t)
        if m:
            cands.append((i, int(m.group(1))))
    best_chain = []
    for k, (i0, n0) in enumerate(cands):
        chain, want = [i0], n0 + 1
        for i, n in cands[k + 1:]:
            if n == want:
                chain.append(i)
                want += 1
        if len(chain) > len(best_chain):
            best_chain = chain
    numbered_mode = len(best_chain) >= 5
    label_idx = set(best_chain)
    entries, cur, pending = [], None, False
    for i, (pno, t, r, at_margin) in enumerate(all_lines):
        if numbered_mode:
            if i in label_idx:
                m = NUM_START.match(t) or NUM_LABEL.match(t)
                cur = {"num": int(m.group(1)), "lines": []}
                entries.append(cur)
                if NUM_LABEL.match(t):
                    continue          # label alone on its line: text follows on the next line
            elif cur is None:
                continue              # lines before the first label (e.g. heading remnants)
        else:
            starts = at_margin and re.match(r"^[A-ZÇĞİÖŞÜ][^\s,]+,?\s", t)
            if cur is None or starts:
                cur = {"num": None, "lines": []}
                entries.append(cur)
        cur["lines"].append((pno, t, r))
    entries = [e for e in entries if e["lines"]]
    for e in entries:
        e["text"] = " ".join(t for _, t, _ in e["lines"])
    return entries


def dehyphen(s):
    return re.sub(r"(\w)-\s+(\w)", r"\1\2", s)


def match_reference(entries, job):
    title, sur, year, doi = norm(job["cited_title"]), norm(job["surname"]), str(job["year"]), (job.get("doi") or "").lower()
    best = None
    for e in entries:
        et = norm(dehyphen(e["text"]))
        score = fuzz.partial_ratio(title, et) if title else 0
        has_doi = bool(doi) and doi in e["text"].lower()
        years = [int(y) for y in re.findall(r"\b(?:19|20)\d{2}\b", et)]
        year_ok = year.isdigit() and any(abs(y - int(year)) <= 2 for y in years)
        # surname + year confirms; surname + a near-exact title also confirms (Scholar's year can be off)
        confirm = has_doi or (sur and sur in et and (year_ok or score >= 95))
        if (score >= 85 and confirm) or has_doi:
            cand = (score + (10 if has_doi else 0), e)
            if best is None or cand[0] > best[0]:
                best = cand
    return best


def hl_text_in_rect(page, text, rect):
    quads = page.search_for(text, clip=rect + (-2, -2, 2, 2), quads=True)
    if quads:
        annot = page.add_highlight_annot(quads)
        annot.set_colors(stroke=YELLOW)
        annot.update()
    return len(quads)


def numbered_patterns(n):
    """Regex finding bracket/paren groups; caller checks whether n is inside."""
    return re.compile(r"[\[(]\s*\d{1,3}(?:\s*[-–—,;]\s*\d{1,3})*\s*[\])]")


def group_contains(group, n):
    nums = re.findall(r"\d{1,3}|[-–—]", group)
    vals, i = set(), 0
    while i < len(nums):
        if nums[i] in "-–—":
            i += 1
            continue
        a = int(nums[i])
        if i + 2 < len(nums) and nums[i + 1] in "-–—":
            b = int(nums[i + 2])
            if 0 < b - a < 100:
                vals.update(range(a, b + 1))
            i += 3
        else:
            vals.add(a)
            i += 1
    return n in vals


def author_year_regex(surname, year):
    s = re.escape(surname)
    etal = r"(?:\s+et\s*al\.?|\s+ve\s+ark\.?|\s+vd\.?|\s+(?:and|&|ve)\s+[\w\-çğıöşüÇĞİÖŞÜ]+)?"
    return re.compile(rf"{s}{etal}\s*,?\s*\(?\s*(?:[a-z]\.?\s*)?{year}[a-z]?", re.I)


def find_intext(doc, ref_pno, ref_y, job, entry):
    """Return list of (pno, match_text, rect) for in-text citations before the reference section."""
    hits = []
    num = entry["num"]
    rx_num = numbered_patterns(num) if num else None
    rx_ay = author_year_regex(job["surname"], job["year"]) if job["surname"] else None
    for pno in range(0, ref_pno + 1):
        lines = [(t, r) for t, r in page_lines(doc[pno]) if not (pno == ref_pno and r.y0 >= ref_y - 1)]
        for i, (t, r) in enumerate(lines):
            if num:
                for m in rx_num.finditer(t):
                    if group_contains(m.group(0), num):
                        hits.append((pno, m.group(0), r))
            if rx_ay:
                for m in rx_ay.finditer(t):
                    hits.append((pno, m.group(0), r))
                # citation broken across a line end: surname at end of this line, year at start of next
                if i + 1 < len(lines) and re.search(re.escape(job["surname"]) + r"[^\n]{0,25}$", t, re.I):
                    t2, r2 = lines[i + 1]
                    joined = t.rstrip("-") + " " + t2
                    for m in rx_ay.finditer(joined):
                        if m.start() < len(t) < m.end():
                            hits.append((pno, m.group(0)[: len(t) - m.start()].strip(), r))
                            hits.append((pno, str(job["year"]), r2))
    return hits


def process(job, force):
    pid = job["pair_id"]
    out_pdf, out_json = f"{HL_DIR}/{pid}.pdf", f"{MATCH_DIR}/{pid}.json"
    if not force and os.path.exists(out_json):
        return json.load(open(out_json))
    res = {"pair_id": pid, "source_pdf": job["pdf"], "status": "needs_review", "notes": []}
    src = job["pdf"]
    doc = pymupdf.open(src)
    if needs_ocr(doc):
        if shutil.which("ocrmypdf"):
            ocr = f"{OCR_DIR}/{os.path.basename(src)}"
            subprocess.run(["ocrmypdf", "--skip-text", "-l", "eng+tur", src, ocr], check=False)
            if os.path.exists(ocr):
                doc, src = pymupdf.open(ocr), ocr
                res["notes"].append("OCR applied")
        else:
            res["notes"].append("scanned PDF; ocrmypdf not installed")
    rs = find_ref_start(doc)
    if not rs:
        res["notes"].append("reference section heading not found")
        json.dump(res, open(out_json, "w"), indent=2, ensure_ascii=False)
        return res
    ref_pno, ref_y = rs
    entries = segment_entries(doc, ref_pno, ref_y)
    best = match_reference(entries, job)
    if not best:
        res["notes"].append(f"cited paper not matched among {len(entries)} reference entries")
        json.dump(res, open(out_json, "w"), indent=2, ensure_ascii=False)
        return res
    score, entry = best
    ref_pages = sorted({p for p, _, _ in entry["lines"]})
    pages = {p: doc[p] for p in range(len(doc))}  # keep page objects alive while annotating
    for p, t, r in entry["lines"]:
        annot = pages[p].add_highlight_annot(r)
        annot.set_colors(stroke=YELLOW)
        annot.update()
    hits = find_intext(doc, ref_pno, ref_y, job, entry)
    n_hl = 0
    for p, txt, r in hits:
        n_hl += hl_text_in_rect(pages[p], txt, r)
    intext_pages = sorted({p for p, _, _ in hits})
    res.update({
        "style": "numbered" if entry["num"] else "author-year",
        "ref_entry_number": entry["num"], "ref_entry_text": entry["text"], "ref_match_score": round(score, 1),
        "ref_pages": [p + 1 for p in ref_pages], "intext_pages": [p + 1 for p in intext_pages],
        "intext_matches": [{"page": p + 1, "text": t} for p, t, _ in hits], "intext_highlights": n_hl,
        "page_count": len(doc),
    })
    if hits and n_hl:
        res["status"] = "ok"
        res["confidence"] = "high" if score >= 95 else "medium"
    else:
        res["notes"].append("reference entry found, no in-text citation located (superscript style?)")
    doc.save(out_pdf, garbage=3, deflate=True)
    res["highlighted_pdf"] = out_pdf
    for p in sorted(set(ref_pages) | set(intext_pages)):
        doc[p].get_pixmap(dpi=80, annots=True).save(f"{PREV_DIR}/{pid}_p{p + 1}.png")
    json.dump(res, open(out_json, "w"), indent=2, ensure_ascii=False)
    return res


def main():
    jobs = json.load(open(sys.argv[1]))
    force = "--force" in sys.argv
    for d in (HL_DIR, MATCH_DIR, PREV_DIR, OCR_DIR):
        os.makedirs(d, exist_ok=True)
    summary = []
    for job in jobs:
        try:
            r = process(job, force)
        except Exception as e:  # keep going; record failure
            r = {"pair_id": job["pair_id"], "status": "needs_review", "notes": [f"error: {e}"]}
            json.dump(r, open(f"{MATCH_DIR}/{job['pair_id']}.json", "w"), indent=2)
        summary.append(r)
        print(f"{r['pair_id']}: {r['status']} {'; '.join(r.get('notes', []))}")
    ok = sum(r["status"] == "ok" for r in summary)
    print(f"S06: {ok}/{len(summary)} pairs fully matched")


if __name__ == "__main__":
    main()
