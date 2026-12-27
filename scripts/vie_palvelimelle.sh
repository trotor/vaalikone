#!/usr/bin/env bash
# Vie sovelluksen aineisto julkiseen MCP-palveluun. Vain kanta: ei koodia, sivua eikä nginxiä.
#   VAALIKONE_SSH=kayttaja@palvelin scripts/vie_palvelimelle.sh
# Kohde annetaan vain ympäristömuuttujassa, ei repossa. Vanha kanta jää palvelimelle kansioon
# ~/vaalikone-mcp/kannat, ja se palautetaan, jos kontti ei käynnisty uudella.
set -euo pipefail
cd "$(dirname "$0")/.."
PATH="$PWD/.venv/bin:$PATH"

: "${VAALIKONE_SSH:?aseta VAALIKONE_SSH=kayttaja@palvelin}"
APP=ios/Vaalikone/Vaalikone/vaalikone-app.db
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

python scripts/palvelimen_aineisto.py muunna "$APP" "$TMP/uusi.db"
[[ "$(sqlite3 "$TMP/uusi.db" 'PRAGMA integrity_check')" == ok ]] || { echo "Kanta on rikki"; exit 1; }
chmod 644 "$TMP/uusi.db"    # kontin käyttäjä lukee kannan
SUM=$(shasum -a 256 "$TMP/uusi.db" | cut -d' ' -f1)

rsync -az "$TMP/uusi.db" "$VAALIKONE_SSH:vaalikone-mcp/uusi.db"
ssh "$VAALIKONE_SSH" bash -s "$SUM" <<'REMOTE'
set -euo pipefail
cd ~/vaalikone-mcp
DB=deploy/kanta/vaalikone-app.db
echo "$1  uusi.db" | sha256sum -c --quiet
mkdir -p kannat
OLD=kannat/vaalikone-app-$(date -u +%Y%m%dT%H%M%SZ).db
cp -p "$DB" "$OLD"
cmp "$DB" "$OLD"
echo "Vanha kanta: ~/vaalikone-mcp/$OLD"
start() {
  docker restart vaalikone-mcp > /dev/null
  for _ in $(seq 20); do
    curl -fsS http://127.0.0.1:8004/health > /dev/null 2>&1 && return 0
    sleep 1
  done
  return 1
}
mv uusi.db "$DB"
start && { echo "Kontti kunnossa uudella kannalla"; exit 0; }
docker logs --tail 20 vaalikone-mcp
cp -p "$OLD" kanta.tmp && mv kanta.tmp "$DB"
start && echo "Kontti ei käynnistynyt uudella kannalla, vanha palautettu" || echo "Kontti ei vastaa"
exit 1
REMOTE

python scripts/palvelimen_aineisto.py vertaa "$APP"
