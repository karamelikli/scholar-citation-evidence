#!/usr/bin/env bash
# Proje şablonunu hedef klasöre kopyalar (var olan dosyaların üzerine YAZMAZ) ve klasörleri oluşturur.
# Kullanım: bash <skill_klasörü>/scripts/init_project.sh [hedef_klasör]   (varsayılan: bulunulan klasör)
set -euo pipefail
SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEST="${1:-$PWD}"
mkdir -p "$DEST"
cp -Rn "$SKILL_DIR/template/." "$DEST/" 2>/dev/null || true   # -n: var olan dosyanın üzerine yazma
[ -f "$DEST/config.yml" ] || cp "$DEST/config.example.yml" "$DEST/config.yml"
mkdir -p "$DEST"/{raw_data/{scholar/manual,metadata,pdfs,index_pages},intermediate,output,logs,citation,citinigs}
echo "Şablon kopyalandı: $DEST"
echo "Sonraki adım: config.yml dosyasını doldurun, ardından:"
echo "  Rscript scripts/00_setup.R"
echo "  python3 -m venv .venv && .venv/bin/pip install -r requirements.txt"
