# raw_data/ — dokunulmamış kaynak dosyalar ve kaynak kaydı (provenance)

Bu klasördeki hiçbir dosya pipeline tarafından değiştirilmez; tüm işlemler başka klasörlere yazar.
Her dosyanın kaynağı (URL, tarih, yöntem, SHA-256) `raw_data/provenance.csv` dosyasına eklenir.

| Yol | Kaynak | Yöntem |
|---|---|---|
| `scholar/profile.*`, `scholar/publications.*` | Google Scholar profili | `scripts/02_fetch_scholar.R` (R `scholar` paketi) |
| `scholar/manual/citing_<pubid>_p<N>.(html\|json)` | Hedef yıla filtrelenmiş "Alıntılayanlar" sayfası | Gerçek tarayıcıdan (Claude in Chrome veya elle) |
| `scholar/manual/_checked_no_results.txt` | Sonuç vermeyen pubid'ler | Gerçek tarayıcı |
| `metadata/<citing_key>.json` | OpenAlex + Crossref başlık araması | `scripts/02b_resolve_metadata.R` |
| `pdfs/<citing_key>.pdf` | Açık erişim PDF veya elle eklenen dosya | `scripts/03_download_pdfs.R` / elle |
| `index_pages/<issn>_<indeks>.pdf` | WoS MJL / Scopus / TR Dizin / DOAJ kanıt sayfası | Elle (tarayıcı → Yazdır → PDF olarak kaydet) |

## Toplama kaydı

<!-- Her elle toplama için bir satır ekleyin: dosya — URL — tarih — yöntem -->
