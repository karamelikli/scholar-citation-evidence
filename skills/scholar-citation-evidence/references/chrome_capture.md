# "Alıntılayanlar" sayfalarını Claude in Chrome ile toplama

Google Scholar, betikten gelen istekleri (R `scholar` paketi, `curl`, oturum çerezi olsa bile) çoğunlukla
"Verifying your request…" sayfası veya **HTTP 429 "unusual traffic"** ile reddeder. Bu yüzden hedef yıla
filtrelenmiş "Alıntılayanlar" (Cited by) sayfaları kullanıcının kendi Chrome'unda açılır.

## Kurallar

- Sayfalar arasında **en az 5 saniye** bekleyin; paralel sekme açmayın.
- CAPTCHA / "Verifying…" / "unusual traffic" görülürse **durun ve kullanıcıdan Chrome'da çözmesini isteyin**.
  CAPTCHA'yı aşmaya veya çözmeye çalışmayın.
- Her sayfa için URL: `https://scholar.google.com/scholar?hl=en&cites=<küme_id>&as_ylo=<yıl>&as_yhi=<yıl>`
  (`<küme_id>` = `raw_data/scholar/publications.csv` içindeki `cid`). 10'dan fazla sonuç varsa `&start=10`,
  `&start=20` … ile sonraki sayfalar (`_p2`, `_p3` …).
- Sonuç vermeyen sayfanın ("Your search did not match any articles") pubid'i
  `raw_data/scholar/manual/_checked_no_results.txt` dosyasına bir satır olarak eklenir.

## Neden JSON?

- Blob indirme ile tam HTML kaydetmek ilk sayfada çalışır, ancak Chrome ardışık otomatik indirmeleri
  ("bu site birden fazla dosya indirmeye çalıştı") engeller.
- Tam `outerHTML`'i araç çıktısı olarak döndürmek, bağlantılardaki sorgu dizgeleri (token) nedeniyle
  eklentinin çıktı filtresine takılır ve sayfa başına ~190 KB'tır.
- Çözüm: her sonuç öğesinin ayrıştırıcının ihtiyaç duyduğu alanları DOM'dan okunur ve **nesne olarak**
  döndürülür (dizge olarak döndürülürse 1000 karakterde kesilir). Bağlantıların sorgu kısmı atılır.

## Sayfa başına çalıştırılacak JavaScript (`javascript_tool`)

```js
(() => {
  if (/unusual traffic|not a robot|Verifying/i.test(document.body.innerText)) return 'CAPTCHA';
  const strip = u => (u && !u.startsWith('javascript')) ? u.split('?')[0] : null;
  return {
    hdr: document.querySelector('#gs_ab_md')?.innerText,
    items: [...document.querySelectorAll('div.gs_r.gs_or.gs_scl')].map(it => ({
      cid: it.dataset.cid,
      title: it.querySelector('h3.gs_rt')?.innerText,
      gs_a: it.querySelector('div.gs_a')?.innerText,
      url: strip(it.querySelector('h3.gs_rt a')?.href),
      pdf_url: strip(it.querySelector('div.gs_ggs a')?.href),
      cited_by: it.querySelector("div.gs_fl a[href*='cites=']")?.innerText || ''
    }))
  };
})()
```

`browser_batch` ile 3–5 sayfayı tek turda işleyin: `computer wait 5` → `navigate` → `javascript_tool`.

## Dosyaya yazma

Dönen nesneyi alanları **değiştirmeden** şu biçimde kaydedin:
`raw_data/scholar/manual/citing_<pubid>_p<N>.json`

```json
{
  "source_url": "https://scholar.google.com/scholar?hl=en&cites=...&as_ylo=2026&as_yhi=2026",
  "captured": "YYYY-AA-GG",
  "method": "Claude in Chrome, DOM extract of result items (link query strings removed)",
  "hdr": "6 results (0.03 sec)",
  "items": [ { "cid": "...", "title": "...", "gs_a": "...", "url": "...", "pdf_url": null, "cited_by": "Cited by 1" } ]
}
```

Ardından her dosya için kaynak kaydı ekleyin (R):

```r
source("scripts/utils.R")
add_provenance("raw_data/scholar/manual/citing_<pubid>_p1.json",
               "<sayfa URL>", "Claude in Chrome: DOM extract of result items")
```

ve `raw_data/README.md` → "Toplama kaydı" bölümüne URL + tarih + yöntem satırı yazın.

## Elle alternatif

Kullanıcı her bağlantıyı Chrome'da açıp **Ctrl+S → "Web sayfası, yalnızca HTML"** ile
`raw_data/scholar/manual/citing_<pubid>_p1.html` olarak kaydedebilir. Ayrıştırıcı (`02a`) HTML ve JSON'u
birlikte okur.
