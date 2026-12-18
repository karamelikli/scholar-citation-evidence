---
name: scholar-citation-evidence
description: Bir Google Scholar profilinin belirli bir yıldaki atıflarını toplar; atıf yapan makalelerin tam metinlerini indirir, dergi indeks kanıt sayfalarını (WoS, Scopus, TR Dizin, DOAJ) ekler, metin içi atıfları ve kaynakçadaki girdiyi sarıyla işaretler ve her (atıf yapılan, atıf yapan) çifti için birleştirilmiş kanıt PDF'i ile özet tablo (csv/xlsx/md) üretir. Akademik teşvik, doçentlik, atama-yükseltme dosyası için "atıf kanıtı", "atıflarımı topla", "Google Scholar atıfları", "citation evidence", "cited by PDF", "atıf dosyası hazırla" isteklerinde kullanın. R (scholar paketi) + Python (PyMuPDF) ile VS Code'da çalışır.
---

# Google Scholar atıf kanıtı paketi

Bu skill, bir araştırmacının hedef yılda aldığı atıfların kanıt dosyalarını üretir:

- `citinigs/<no>_<atıf yapan makale>.pdf`: atıf yapan makalenin tam metni
- `sonuc/<no>_<atıf yapılan makale>.pdf`: yalnızca ve sırasıyla (1) dergi indeks bilgi sayfası (+ varsa kanıt sayfaları), (2) atıf yapan
  makalenin ilk sayfası, (3) metin içi atıfın işaretlendiği sayfa(lar), (4) kaynakça girdisinin
  işaretlendiği sayfa(lar)
- `output/citation_summary.{csv,xlsx,md}`: her çift için bir satır; `output/audit_report.md` denetim raporu

Kod, `template/` klasöründedir. Ayrıntılı insan rehberi için deponun `README.md` dosyasına bakın. Özgün
(İngilizce) yürütme istemi: `references/execution_prompt_en.md`.

## 0. Önce sor (ağ isteği yapmadan önce)

Kullanıcıya sorun ve `config.yml` dosyasına yazın:

1. Google Scholar ID (profil URL'sindeki `user=` değeri, 12 karakter)
2. Atıf yılı (ör. 2026)
3. Tam metin klasörü adı (varsayılan `citinigs`)
4. İletişim e-postası (Crossref/OpenAlex/Unpaywall "polite pool"; Unpaywall için zorunlu)
5. (İsteğe bağlı) Scholar oturum çerezi dosyası. İçeriği asla yazdırmayın, loglamayın, commit etmeyin.

## 1. Projeyi kur

```bash
bash <bu_skill_klasörü>/scripts/init_project.sh .      # şablonu kopyalar, var olan dosyaya dokunmaz
Rscript scripts/00_setup.R                              # renv + R paketleri (scholar >= 1.0.0)
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
```

`pdftools` isteğe bağlıdır (`libpoppler-cpp-dev` ister). Taranmış PDF'ler için `ocrmypdf` ve
`tesseract-ocr-tur` gerekir. Eksikse kullanıcıya söyleyin (sudo gerekir).

Ardından proje kökünde bir `prompts.md` oluşturun: yürütme istemi, kullanıcının istemleri (P01, P02 …
tarihli ve kelimesi kelimesine), yol haritası (S01–S09), adım adım iş kaydı tablosu
(`Adım | Durum | Yapılan | Çıktı/kanıt | Kalan iş`) ve "Sonraki adım / devam noktası". Her adımdan sonra
güncelleyin. Durumlar: `Pending`, `In progress`, `Blocked`, `Complete`. Bir adımı yalnızca gözlenen kanıtla
`[x]` yapın.

## 2. Adımlar

| Adım | Komut | Not |
|---|---|---|
| S02 | `Rscript scripts/02_fetch_scholar.R` | Profil + yayınlar `scholar` ile. Atıf listeleri için aşağıya bakın. |
| S02b | `Rscript scripts/02b_resolve_metadata.R` | OpenAlex + Crossref: DOI, yazarlar, dergi, ISSN, OA bağlantısı |
| S03 | `Rscript scripts/03_download_pdfs.R` | Yalnızca açık erişim; başlık doğrulaması yapılır |
| S04 | `Rscript scripts/04_copy_fulltext.R` | `citinigs/` kopyaları (SHA-256 doğrulamalı) |
| S05 | `Rscript scripts/05_index_status.R` | DOAJ API otomatik; WoS/Scopus/TR Dizin elle |
| S06 | `Rscript scripts/06_run_highlight.R` | Kaynakça + metin içi atıf eşleştirme ve işaretleme |
| S07 | `Rscript scripts/07_merge.R` | Kanıt PDF'lerinin birleştirilmesi |
| S08 | `Rscript scripts/08_build_citation_table.R` | Özet tablo |
| S09 | `Rscript scripts/09_audit.R` (`--quick` = durum) | Denetim; hata varsa çıkış kodu 1 |
| Hepsi | `Rscript run_all.R` | İlk hatada durur, devam edilecek adımı yazar |

Tüm adımlar önbellekli ve yeniden çalıştırılabilir; `--force` yeniden hesaplatır.

### S02: Atıf listeleri (en kritik adım)

1. `02_fetch_scholar.R` önce profili ve yayın listesini alır (genellikle çalışır).
2. Yıl bazlı atıf geçmişi ve "Alıntılayanlar" listeleri betikten istenince Scholar genellikle
   "Verifying your request…" veya HTTP 429 döndürür. Betik bunu "reddedildi" sayar ve durur. **Tekrar
   denemeyin, atlatmaya çalışmayın.**
3. `publications.csv` içinde `cites > 0` olan her yayın için hedef yıla filtrelenmiş "Alıntılayanlar"
   sayfasını **kullanıcının Chrome'unda** açın (Claude in Chrome). Prosedür, JavaScript ve dosya biçimi:
   `references/chrome_capture.md`. Araçlar yoksa kullanıcıdan `claude --chrome` ile yeni oturum açmasını
   veya sayfaları elle (Ctrl+S) kaydetmesini isteyin.
4. Sonra `Rscript scripts/02_fetch_scholar.R` komutunu yeniden çalıştırın: kaydedilen sayfalar
   (`raw_data/scholar/manual/*.html|*.json`) ayrıştırılır, `intermediate/pairs.csv` ve
   `output/scholar_reconciliation.csv` (beklenen ile bulunan farkı) yazılır. Fark > 0 ise kullanıcıya bildirin.

### S05: İndeks kanıtları

- DOAJ, API ile otomatik kontrol edilir. Ancak doaj.org, Clarivate MJL, Scopus ve TR Dizin başsız
  tarayıcıya Cloudflare/giriş sayfası gösterir. Bu yüzden otomatik ekran görüntüsü kapalıdır
  (`--capture` ile açılır; bot-kontrol sayfası olan çıktı reddedilir).
- `output/manual_index_capture.csv` listesindeki her dergi için kullanıcı arama URL'sini açar, dergi
  kaydını bulur, **Yazdır → PDF olarak kaydet** ile `raw_data/index_pages/<issn>_<wos|scopus|trdizin|doaj|pubmed>.pdf`
  dosyasını oluşturur. Dergi listede yoksa `raw_data/index_pages/manual_verdicts.csv` dosyasına
  `issn,index,not_found,<tarih>` satırı eklenir. Hiçbir indekste bulunamayan dergi için "Not indexed" not
  sayfası üretilir.

### Elle eklenen PDF'ler

`output/manual_downloads.csv` listesindeki (ücretli erişimli) makaleleri kullanıcı kurum erişimiyle
indirip `raw_data/pdfs/<citing_key>.pdf` adıyla koyar; S03 bunları algılar ve kaynak kaydı ekler.

## 3. Doğrulama: "ok" sonucuna güvenmeyin

Her çalıştırmadan sonra şunları kontrol edin:

- **İndirilen PDF doğru makale mi?** S03 ilk iki sayfada başlığı arar (rapidfuzz ≥ 75). Zayıf metadata
  eşleşmesi (benzerlik < 0.85) DOI/dergi/ISSN vermez. Yine de `needs_review` satırlarına bakın.
- **Kaynakça girdisi tek ve doğru girdi mi?** `intermediate/matches/*.json` içindeki `ref_entry_text`
  ve `intext_matches` alanlarını okuyun. Birleşmiş girdiler (çok uzun metin, sayfa numarası gibi tuhaf
  numaralar) bölümleme hatasıdır.
- **İşaretlemeler doğru yerde mi?** `intermediate/previews/*.png` dosyalarından birkaçına bakın.
- **İndeks kanıtı gerçek bir kayıt sayfası mı?** Bir CAPTCHA/Cloudflare sayfası kanıt değildir.
- Ön baskı (Research Square vb.) ile dergi sürümü farklı olabilir. Ön baskı atıf içermiyorsa satır
  `needs_review` kalır.
- Scholar aynı makaleyi iki kez listeleyebilir (dergi kaydı + PDF kopyası). Kullanıcıya sorun.

## 4. Kurallar

1. `raw_data/` asla değiştirilmez; her dosyanın kaynak kaydı `raw_data/provenance.csv` dosyasındadır.
   Yanlış indirilen dosyalar silinmez, `intermediate/rejected_*/` klasörüne taşınır ve kaynak kaydı
   satırları kaldırılır.
2. Scholar isteklerinde ≥ 5 sn bekleme, paralel istek yok, CAPTCHA çözme/atlatma yok.
3. Uydurma yok: bulunamayan PDF, doğrulanamayan indeks ve eşleşmeyen atıf `Blocked` veya `needs_review` olarak kalır; tahminle işaretleme yapılmaz.
4. Ücretli erişim veya giriş engeli aşılmaz.
5. Çerez dosyaları ve e-posta loglara, çıktılara ve git'e girmez (`config.yml`, `*.cookie`, `cookies.txt` `.gitignore` içindedir).

## 5. Bitiş

`Rscript scripts/09_audit.R` 5/5 geçmeli ve tüm satırlar `Complete` (veya gerekçeli `Blocked`/`needs_review`)
olmalı. Kullanıcıya şunları özetleyin: tamamlanan çift sayısı, elle yapılacaklar
(`output/manual_downloads.csv`, `output/manual_index_capture.csv`), `needs_review` satırları ve
`prompts.md` dosyasındaki devam noktası.
