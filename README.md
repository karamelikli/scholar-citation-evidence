# scholar-citation-evidence: Google Scholar atıf kanıtı paketi (Claude Code skill)

Bir Google Scholar profilinin **belirli bir yılda aldığı atıfları** toplayıp akademik teşvik, doçentlik
veya atama-yükseltme dosyaları için **kanıt paketi** hazırlayan bir Claude Code skill'i.

Her atıf için şunları üretir:

| Çıktı | İçerik |
|---|---|
| `citinigs/<no>_<atıf_yapan_makale>.pdf` | Atıf yapan makalenin tam metni |
| `sonuc/<no>_<atıf_yapılan_makale>.pdf` | Birleştirilmiş kanıt, yalnızca: **1)** dergi indeks bilgi sayfası (dergi, ISSN, her indeksin durumu ve kaynağı) + varsa indeks kanıt sayfaları (WoS / Scopus / TR Dizin / DOAJ), **2)** atıf yapan makalenin ilk sayfası, **3)** metin içi atıfın **sarıyla işaretlendiği** sayfa(lar), **4)** kaynakçadaki girdinin işaretlendiği sayfa(lar) |
| `output/citation_summary.xlsx` / `.csv` / `.md` | Özet tablo (tümü + her makale için ayrı sayfa) |
| `output/summary_stats.md`, `output/citations_per_paper.png` | Makale, indeks ve durum bazında sayımlar |
| `output/audit_report.md` | Denetim raporu: eksikler, `Blocked` / `needs_review` satırları |

Pipeline R ağırlıklıdır: veri çekme, tablo ve PDF birleştirme R'da yapılır. Python yalnızca PDF
işaretleme için kullanılır (PyMuPDF). Tüm adımlar VS Code terminalinden veya görevlerinden çalışır.

---

## İçindekiler

1. [Gereksinimler](#1-gereksinimler)
2. [Kurulum (skill olarak)](#2-kurulum-skill-olarak)
3. [Skill kullanımı (Claude Code ile)](#3-skill-kullanımı-claude-code-ile)
4. [Adım adım iş akışı](#4-adım-adım-iş-akışı)
5. [Elle yapılması gerekenler](#5-elle-yapılması-gerekenler)
6. [Yarıda kalan işe devam etmek](#6-yarıda-kalan-işe-devam-etmek)
7. [Klasör yapısı](#7-klasör-yapısı)
8. [Sonuçları kontrol etme](#8-sonuçları-kontrol-etme)
9. [Bilinen sınırlamalar ve sorun giderme](#9-bilinen-sınırlamalar-ve-sorun-giderme)
10. [Güvenlik ve gizlilik](#10-güvenlik-ve-gizlilik)
11. [Skill'i Claude olmadan kullanmak](#11-skilli-claude-olmadan-kullanmak)

---

## 1. Gereksinimler

| Araç | Sürüm | Not |
|---|---|---|
| [Claude Code](https://claude.com/claude-code) | güncel | CLI veya VS Code eklentisi |
| R | ≥ 4.3 | `scholar` paketi ≥ 1.0.0 (`get_citing_articles()` için) |
| Python | ≥ 3.10 | `pymupdf`, `rapidfuzz` |
| qpdf | herhangi | PDF bölme/birleştirme (`qpdf` R paketi) |
| Google Chrome | güncel | **Claude in Chrome** eklentisi (Scholar sayfalarını toplamak için önerilir) |
| ocrmypdf + tesseract-ocr-tur | isteğe bağlı | Yalnızca taranmış (metin katmanı olmayan) PDF'ler için |
| VS Code eklentileri | isteğe bağlı | `REditorSupport.r`, `ms-python.python`, `tomoki1207.pdf` |

Ubuntu/Debian için sistem paketleri:

```bash
sudo apt-get install -y r-base qpdf libcurl4-openssl-dev libssl-dev libxml2-dev
# isteğe bağlı:
sudo apt-get install -y libpoppler-cpp-dev ocrmypdf tesseract-ocr tesseract-ocr-tur
```

---

## 2. Kurulum (skill olarak)

### Yöntem A: Claude Code eklentisi (plugin) olarak, önerilen

Depoyu GitHub'a yükledikten sonra Claude Code içinde:

```text
/plugin marketplace add karamelikli/scholar-citation-evidence
/plugin install scholar-citation-evidence@scholar-citation-evidence
```

Kurulduktan sonra skill `scholar-citation-evidence:scholar-citation-evidence` adıyla görünür.

### Yöntem B: Kişisel skill klasörüne kopyalama

```bash
git clone https://github.com/karamelikli/scholar-citation-evidence.git
mkdir -p ~/.claude/skills
cp -r scholar-citation-evidence/skills/scholar-citation-evidence ~/.claude/skills/
```

Skill artık tüm projelerinizde `scholar-citation-evidence` adıyla kullanılabilir.

### Yöntem C: Yalnızca tek bir projede

```bash
mkdir -p <proje>/.claude/skills
cp -r scholar-citation-evidence/skills/scholar-citation-evidence <proje>/.claude/skills/
```

Kurulumu doğrulamak için Claude Code'da `/skills` yazın veya "hangi skill'ler yüklü?" diye sorun.

---

## 3. Skill kullanımı (Claude Code ile)

### 3.1 Başlatma

Boş bir klasör açın (ör. `~/tesvik/2026_atiflar`) ve Claude Code'u **Chrome desteğiyle** başlatın:

```bash
cd ~/tesvik/2026_atiflar
claude --chrome
```

VS Code kullanıyorsanız klasörü açın, Claude Code panelinde `/chrome` yazarak Chrome bağlantısını etkinleştirin.
Araçlar görünmüyorsa terminalden `claude --chrome` kullanın.

Sonra şunlardan birini yazın:

```text
/scholar-citation-evidence
```

veya doğal dille:

```text
Google Scholar atıflarımı 2026 yılı için topla ve teşvik dosyası için kanıt PDF'lerini hazırla.
```

Skill açıklamasındaki "atıflarımı topla", "atıf kanıtı", "citation evidence", "teşvik" gibi ifadeler
skill'i otomatik olarak tetikler.

### 3.2 Claude'un soracağı bilgiler

Claude, ağa hiçbir istek atmadan önce şunları sorar ve `config.yml` dosyasına yazar:

| Bilgi | Örnek | Açıklama |
|---|---|---|
| Scholar ID | `B7vSqZsAAAAJ` | Profil URL'sindeki `user=` değeri. Tam URL de yapıştırabilirsiniz. |
| Atıf yılı | `2026` | Atıf yapan makalelerin yayın yılı |
| Tam metin klasörü | `citinigs` | Varsayılan ad korunabilir |
| Sonuç klasörü | `sonuc` | Kanıt PDF'lerinin klasörü (`result_dir`) |
| E-posta | `ad@kurum.edu.tr` | OpenAlex/Crossref/Unpaywall için. Unpaywall zorunlu tutar. |
| Çerez dosyası | (boş) | İsteğe bağlı. Genelde gerekmez, çünkü Chrome yöntemi kullanılır. |

### 3.3 Örnek oturum

```text
Siz   : /scholar-citation-evidence
Claude: Scholar ID, yıl ve e-posta? ...
Siz   : https://scholar.google.com/citations?user=XXXXXXXXXXXX  2026  ad@kurum.edu.tr
Claude: [şablonu kurar, R/Python paketlerini kontrol eder]
        [profil ve yayınları çeker: 19 yayın, 13'ü atıflı]
        Scholar betik isteklerini reddediyor; "Alıntılayanlar" sayfalarını Chrome'unuzda açacağım.
        [13 sayfayı 5'er saniye arayla açar ve kaydeder]
        [metadata, PDF indirme, işaretleme, birleştirme, tablo, denetim]
        Sonuç: 21 atıf; 11 PDF indirildi, 10'u ücretli (liste: output/manual_downloads.csv);
        indeks kanıtları elle alınmalı (output/manual_index_capture.csv).
Siz   : [PDF'leri ve indeks sayfalarını ekler] tamam, devam et
Claude: [run_all.R] 21/21 Complete, denetim 5/5.
```

### 3.4 Claude'a verebileceğiniz yararlı komutlar

| İstek | Ne olur |
|---|---|
| "prompts.md'yi oku ve devam et" | Kaldığı yerden sürdürür (bkz. [6. bölüm](#6-yarıda-kalan-işe-devam-etmek)) |
| "PDF'leri ekledim, S03'ten itibaren çalıştır" | `Rscript run_all.R` (önbellek sayesinde biten adımlar atlanır) |
| "needs_review satırlarını göster ve nedenlerini açıkla" | `intermediate/matches/*.json` ve tabloyu inceler |
| "03 numaralı kanıt PDF'inin önizlemesini göster" | `intermediate/previews/` PNG'lerini açar |
| "Şu iki satır aynı makale, birini çıkar" | Çifti işaretler/çıkarır ve tabloyu yeniden üretir |
| "Denetimi çalıştır" | `Rscript scripts/09_audit.R` |

---

## 4. Adım adım iş akışı

| Adım | Betik | Ne yapar | Sonuç |
|---|---|---|---|
| S01 | `scripts/00_setup.R`, `init_project.sh` | Şablonu kopyalar, R (renv) ve Python ortamını kurar | `config.yml`, `.venv/`, `renv.lock` |
| S02 | `scripts/02_fetch_scholar.R` (+ `02a_parse_manual_scholar.R`) | Profil ve yayın listesi (`scholar` paketi). Hedef yıla filtrelenmiş "Alıntılayanlar" sayfaları (Chrome'dan kaydedilmiş HTML/JSON) ayrıştırılır. Beklenen ile bulunan sayısı karşılaştırılır. | `intermediate/pairs.csv`, `output/scholar_reconciliation.csv` |
| S02b | `scripts/02b_resolve_metadata.R` | OpenAlex + Crossref ile DOI, tam yazar listesi, dergi adı, ISSN, açık erişim bağlantısı. Başlık benzerliği ≥ 0.90 ve yıl ±1 ise kabul. Zayıf eşleşme bilgi vermez. | `intermediate/citing_metadata.csv` |
| S03 | `scripts/03_download_pdfs.R` | Açık erişim PDF'i sırasıyla OpenAlex, Unpaywall, Scholar bağlantısı ve DOI üzerinden dener. İndirilen dosyanın ilk iki sayfasında makale başlığını doğrular. | `raw_data/pdfs/`, `output/manual_downloads.csv` |
| S04 | `scripts/04_copy_fulltext.R` | Tam metinleri `citinigs/<no>_<ad>.pdf` olarak kopyalar (SHA-256 kontrolü) | `citinigs/` |
| S05 | `scripts/05_index_status.R` | Dergileri ISSN ile gruplar. DOAJ'ı API ile kontrol eder. WoS/Scopus/TR Dizin için elle yakalama listesi hazırlar. Hiçbir indekste yoksa "Not indexed" sayfası üretir. Dergi web sitesi bilgisi varsa durumu "Dergi sitesine göre: …" olarak ayrıca yazar. | `intermediate/index_status.csv`, `output/manual_index_capture.csv` |
| S05b | `scripts/05b_journal_site_capture.R` (isteğe bağlı) | `raw_data/index_pages/journal_site/journal_sites.csv` dosyasındaki dergi web sitesi sayfalarını PDF olarak kaydeder. Yalnızca indeks listesini içeren sayfayı tutar; bot-kontrol sayfalarını reddeder. | `raw_data/index_pages/journal_site/<anahtar>_site.pdf` |
| S06 | `scripts/06_run_highlight.R` → `06_highlight.py` | Kaynakçayı bulur ve girdilere böler (numaralı veya yazar-yıl). Atıf yapılan makaleyi bulanık eşleştirir (rapidfuzz ≥ 85 + soyadı + yıl veya DOI). Metin içi atıfları bulur (`[12]`, `(3, 5–7)`, `Soyad et al., 2020`, `Soyad ve ark., 2020`, `vd.`) ve sarıyla işaretler. | `intermediate/matches/*.json`, `intermediate/highlighted/`, `intermediate/previews/*.png` |
| S07 | `scripts/07_merge.R` | Sırayla indeks bilgi sayfası (+ varsa kanıt sayfaları), ilk sayfa, metin içi atıf sayfaları ve kaynakça sayfalarını birleştirir. İndeks bilgi sayfasında yalnızca API kaydı veya ekli kanıt sayfasıyla doğrulanan indeksler 'VAR' yazar; derginin kendi sitesindeki beyan ayrı bir satırda "Dergi web sitesine göre: …" olarak ve listenin aynısıyla verilir, site sayfası da eklenir. Sayfa sayısını ve işaretlerin korunduğunu doğrular. | `sonuc/` |
| S08 | `scripts/08_build_citation_table.R` | Özet tablo ve istatistikler | `output/citation_summary.*` |
| S09 | `scripts/09_audit.R` | Tablo ile klasörlerin birebir eşleşmesini, PDF yapısını, işaretleri ve kaynak kayıtlarını denetler | `output/audit_report.md` |

Tümünü sırayla çalıştırmak için `Rscript run_all.R` kullanın. İlk hatada durur ve hangi adımdan devam
edileceğini yazar. VS Code'da: `Ctrl+Shift+P` → **Tasks: Run Task** → `S02 Fetch Scholar` … `Run all`.

Tüm adımlar **önbelleklidir**: yeniden çalıştırmak bitmiş işi tekrarlamaz. Bir adımı baştan yapmak için
`--force` ekleyin (ör. `Rscript scripts/06_run_highlight.R --force`).

### Özet tablodaki durumlar

| Durum | Anlamı |
|---|---|
| `Complete` | Tam metin ve kanıt PDF'i hazır, işaretler doğrulandı |
| `Blocked` | Dış engel: PDF ücretli veya indeks kanıtı henüz eklenmedi |
| `needs_review` | Otomatik eşleştirme emin değil (atıf bulunamadı, ön baskı, zayıf metadata). İnsan kontrolü gerekir. |
| `In progress` | Önceki adımlar henüz tamamlanmadı |

---

## 5. Elle yapılması gerekenler

Bazı kaynaklar otomatik erişime izin vermez. Skill bunları **tahmin etmez**, listeler:

### 5.1 Scholar "Alıntılayanlar" sayfaları (S02)

Google Scholar, betik isteklerine "Verifying your request…" veya HTTP 429 ile yanıt verir. İki çözüm var:

- **Claude in Chrome (önerilen):** Claude sayfaları kendi Chrome'unuzda 5'er saniye arayla açar ve
  sonuçları `raw_data/scholar/manual/citing_<pubid>_p1.json` olarak kaydeder. CAPTCHA çıkarsa durur ve
  sizden çözmenizi ister. Ayrıntı: [`references/chrome_capture.md`](skills/scholar-citation-evidence/references/chrome_capture.md).
- **Elle:** her bağlantıyı Chrome'da açın, **Ctrl+S → "Web sayfası, yalnızca HTML"** ile
  `raw_data/scholar/manual/citing_<pubid>_p1.html` olarak kaydedin. Bağlantı listesini Claude verir.

### 5.2 Ücretli makaleler (S03)

`output/manual_downloads.csv` dosyasındaki makaleleri kurum erişiminizle (kütüphane proxy'si vb.) indirin ve
**`raw_data/pdfs/<citing_key>.pdf`** adıyla kaydedin. Sonra `Rscript run_all.R` çalıştırın.

### 5.3 İndeks kanıt sayfaları (S05)

`output/manual_index_capture.csv` dosyasında her dergi için arama bağlantısı ve kaydedilecek dosya adı
bulunur:

| İndeks | Nereden | Dosya adı |
|---|---|---|
| Web of Science (SCIE/SSCI/AHCI/ESCI) | Clarivate Master Journal List (mjl.clarivate.com) | `<issn>_wos.pdf` |
| Scopus | scopus.com → Sources | `<issn>_scopus.pdf` |
| TR Dizin | search.trdizin.gov.tr → Dergi | `<issn>_trdizin.pdf` |
| DOAJ | doaj.org | `<issn>_doaj.pdf` |

1. Bağlantıyı açın, ISSN ile arayın, derginin kayıt sayfasını açın.
2. **Yazdır → Hedef: PDF olarak kaydet** ile `raw_data/index_pages/<issn>_<indeks>.pdf` olarak kaydedin.
3. Dergi o indekste **yoksa** `raw_data/index_pages/manual_verdicts.csv` dosyasına bir satır ekleyin:
   ```csv
   issn,index,verdict,checked_on
   1234-5678,scopus,not_found,2026-12-19
   ```
4. `Rscript run_all.R` çalıştırın. Dosyalar otomatik algılanır ve kaynak kaydına eklenir.

> CAPTCHA/Cloudflare "Verify you are human" sayfası kanıt değildir. Skill bu tür sayfaları otomatik reddeder.

### 5.4 Dergi web sitesindeki indeks bilgisi (S05b, isteğe bağlı)

Resmî veri tabanlarına (WoS, Scopus, TR Dizin) giriş yapamıyorsanız, atıf yapan derginin **kendi web
sitesindeki** indeks listesini kanıt olarak ekleyebilirsiniz. Claude'a şöyle deyin:

```text
atıf veren derginin websitesindeki bilgiler kullanarak endeksleri elde et
```

Claude, Chrome'da her derginin "Hakkında / Indexing / Dizinler" sayfasını açar ve listeyi **aynen**
`raw_data/index_pages/journal_site/journal_sites.csv` dosyasına yazar:

```csv
journal_key,journal,url,needle,indexes_listed,wos,scopus,trdizin,doaj,pubmed,note,captured,method
1234-5678,Örnek Dergi,https://.../indexing,Indexed in,"SCIE; Scopus; DOAJ",SCIE,yes,,yes,,,2026-12-19,Claude in Chrome
```

- `journal_key`: ISSN-L (ISSN yoksa `noissn_<Dergi_Adı>`), `needle`: sayfada listenin başladığı metin.
- Sonra `Rscript scripts/05b_journal_site_capture.R` sayfaları PDF olarak kaydeder. Çerez duvarı veya
  Cloudflare yüzünden başsız tarayıcı başarısız olursa Claude Chrome'da ekran görüntüsü alır; görüntü
  `.jpg` olarak saklanır, yanına başlıklı `<journal_key>_site.pdf` üretilir.
- Bilgi alınamayan dergiler `journal_site/not_obtained.csv` dosyasına nedeniyle yazılır.

> **Önemli:** dergi sitesindeki bilgi derginin **kendi beyanıdır**, resmî doğrulama değildir. Kanıt
> sayfasında "Dergi web sitesine göre" olarak ayrı gösterilir; 'VAR' yalnızca resmî kayıt için kullanılır.
> Sitede yalnızca Impact Factor / CiteScore gösteriliyorsa WoS/Scopus bunlardan **çıkarım** olarak not edilir.
> "Türk Medline", MEDLINE değildir; "Türk Tıp Dizini", TR Dizin'in eski adıdır.

### 5.5 Elle düzeltme dosyaları

| Dosya | Ne için | Sütunlar |
|---|---|---|
| `raw_data/metadata/manual_journal_overrides.csv` | Metadata'da yanlış/eksik dergi adı veya ISSN (PDF'in ilk sayfasından düzeltme) | `citing_key,journal,issn,note` |
| `raw_data/metadata/manual_pair_flags.csv` | Bir atıfı incelemeye işaretleme: yanlış yıl (`wrong_year`), mükerrer kayıt (`duplicate`) vb. Tabloda `needs_review` olur, not eklenir | `citing_key,flag,note` |

---

## 6. Yarıda kalan işe devam etmek

Skill, proje kökünde **`prompts.md`** dosyasını tutar:

1. Yürütme istemi
2. Sizin istemleriniz (P01, P02 …, tarihli ve kelimesi kelimesine)
3. Yol haritası (S01–S09, `[x]` yalnızca kanıtla işaretlenir)
4. Adım adım iş kaydı: `Adım | Durum | Yapılan | Çıktı/kanıt | Kalan iş`
5. **Sonraki adım / devam noktası**: hangi komut, hangi engeller, önce hangi dosyalar açılmalı

Yeni bir oturumda (veya başka bir ajanla) yazmanız yeterli:

```text
prompts.md'yi oku ve devam noktasından sürdür
```

Claude önce `Rscript scripts/09_audit.R --quick` ile gerçek durumu doğrular, sonra kaldığı adımdan devam eder.

---

## 7. Klasör yapısı

### Bu depo

```text
scholar-citation-evidence/
├── .claude-plugin/
│   ├── plugin.json            # eklenti tanımı
│   └── marketplace.json       # /plugin marketplace add için
├── skills/scholar-citation-evidence/
│   ├── SKILL.md               # Claude'un izlediği talimatlar
│   ├── scripts/init_project.sh
│   ├── references/
│   │   ├── chrome_capture.md  # Scholar sayfalarını Chrome ile toplama
│   │   └── execution_prompt_en.md
│   └── template/              # projeye kopyalanan pipeline
│       ├── config.example.yml
│       ├── run_all.R
│       ├── requirements.txt
│       ├── .vscode/{tasks,settings,extensions}.json
│       ├── raw_data/README.md
│       └── scripts/
│           ├── utils.R
│           ├── 00_setup.R
│           ├── 02_fetch_scholar.R, 02a_parse_manual_scholar.R, 02b_resolve_metadata.R
│           ├── 03_download_pdfs.R, 04_copy_fulltext.R, 05_index_status.R
│           ├── 06_run_highlight.R, 06_highlight.py
│           ├── 07_merge.R, 08_build_citation_table.R, 09_audit.R
└── README.md
```

### Skill'in oluşturduğu proje

```text
<proje>/
├── config.yml                 # ayarlar (git'e girmez)
├── prompts.md                 # istem kaydı + devam noktası
├── raw_data/                  # dokunulmamış kaynaklar + provenance.csv
│   ├── scholar/ (manual/)     # profil, yayınlar, "Alıntılayanlar" sayfaları
│   ├── metadata/              # OpenAlex/Crossref JSON
│   ├── pdfs/                  # indirilen / elle eklenen PDF'ler
│   └── index_pages/           # indeks kanıt sayfaları
├── intermediate/              # ara dosyalar, işaretli PDF'ler, önizlemeler
├── citinigs/                  # tam metinler
├── sonuc/                     # birleştirilmiş kanıt PDF'leri
└── output/                    # tablo, istatistik, denetim, elle yapılacaklar listeleri
```

---

## 8. Sonuçları kontrol etme

Otomatik eşleştirme güçlüdür ancak hatasız değildir. Teslimden önce:

- [ ] `output/audit_report.md`: tüm kontroller `PASS` mı?
- [ ] `output/scholar_reconciliation.csv`: `gap` sütunu 0 mı?
- [ ] `needs_review` satırları: `Notes` sütunundaki nedeni okuyun.
- [ ] Birkaç `intermediate/previews/*.png` dosyasında sarı işaretin doğru atıfta olduğunu görün.
- [ ] `intermediate/matches/<pair_id>.json` → `ref_entry_text` alanında **tek ve doğru** kaynakça girdisi olmalı.
- [ ] Kanıt PDF'lerinin 1. sayfasındaki indeks bilgisi doğru mu? Eklenen kanıt sayfaları gerçek bir kayıt mı (CAPTCHA değil)?
- [ ] Scholar aynı makaleyi iki kez listelemiş olabilir (dergi sayfası + PDF kopyası). Gerekirse birini çıkarın.
- [ ] Ön baskı (Research Square, SSRN vb.) indirilmişse dergi sürümünü elle ekleyin.

---

## 9. Bilinen sınırlamalar ve sorun giderme

| Sorun | Neden / Çözüm |
|---|---|
| `S02 BLOCKED: Verifying your request` | Scholar betik isteklerini reddediyor. Çerez de çoğu zaman işe yaramaz. Sayfaları Chrome ile toplayın ([5.1](#51-scholar-alıntılayanlar-sayfaları-s02)). |
| HTTP 429 "unusual traffic" | Durun, tekrar denemeyin. Birkaç saat bekleyin veya tarayıcı yöntemine geçin. |
| Claude in Chrome araçları görünmüyor | Oturumu `claude --chrome` ile başlatın. Eklentinin kurulu ve aynı hesapta oturum açık olduğundan emin olun. |
| Chrome dosyaları indirmiyor | Ardışık otomatik indirme engeli. Skill bu yüzden JSON yöntemi kullanır. |
| Scholar'daki yıl ile kaynakçadaki yıl farklı | ±2 yıl tolerans var. Başlık neredeyse aynıysa (≥ 95) yıl farkı kabul edilir. |
| Üst simge (superscript) numaralı atıflar | Her zaman bulunamaz; satır `needs_review` kalır. |
| Taranmış PDF | `ocrmypdf` kuruluysa otomatik OCR yapılır, değilse not düşülür. |
| `pdftools` kurulamıyor | Gerekli değildir; qpdf ve PyMuPDF kullanılır. |
| ISSN bulunamadı | Dergi `noissn_<ad>` anahtarıyla izlenir. İndeks kanıtını dergi adıyla arayın. |
| Metadata yanlış makaleyle eşleşmiş | Benzerlik < 0.85 ise DOI/ISSN kullanılmaz ve satır `needs_review` olur. İndirilen PDF başlık kontrolünden geçemezse reddedilir. |

---

## 10. Güvenlik ve gizlilik

- `config.yml` (e-posta), `*.cookie` ve `cookies.txt` **asla** commit edilmez (`.gitignore` içinde).
- Tarayıcıdan dışa aktarılan çerez dosyaları **tüm sitelerin** oturumlarını içerebilir. Yalnızca
  Google çerezlerini tutun, işiniz bitince silin.
- Skill CAPTCHA çözmez, ücretli erişimi veya girişi aşmaz, Scholar'a paralel istek göndermez.
- `raw_data/` hiçbir zaman değiştirilmez. Her dosyanın URL'si, tarihi, yöntemi ve SHA-256 değeri
  `raw_data/provenance.csv` dosyasındadır.
- Bu depoya **kişisel veri, indirilmiş makale PDF'i veya çıktı koymayın**. Yalnızca kod ve şablon içerir.

---

## 11. Skill'i Claude olmadan kullanmak

Pipeline bağımsız olarak da çalışır:

```bash
bash skills/scholar-citation-evidence/scripts/init_project.sh ~/tesvik/2026_atiflar
cd ~/tesvik/2026_atiflar
nano config.yml                      # Scholar ID, yıl, e-posta
Rscript scripts/00_setup.R
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
Rscript scripts/02_fetch_scholar.R   # profil + yayınlar; atıf listeleri için 5.1'e bakın
# raw_data/scholar/manual/ içine sayfaları kaydedin, sonra:
Rscript run_all.R
```

---

## GitHub'a yükleme

```bash
cd scholar-citation-evidence
git init && git add . && git commit -m "scholar-citation-evidence skill"
git branch -M main
git remote add origin https://github.com/karamelikli/scholar-citation-evidence.git
git push -u origin main
```

---

## Lisans

Bu proje **GNU Genel Kamu Lisansı sürüm 3 (GPL-3.0)** ile lisanslanmıştır; tam metin için
[`LICENSE`](LICENSE) dosyasına bakın. Kodu kullanabilir, değiştirebilir ve dağıtabilirsiniz; değiştirilmiş
sürümleri dağıtırsanız kaynak kodunu da aynı lisansla paylaşmanız gerekir.

Telif hakkı © 2026 karamelikli
