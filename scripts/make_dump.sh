#!/usr/bin/env bash
# Tee jaettava tietokantadumppi data/vaalikone.db.gz paikallisesta ./vaalikone.db:stä.
# Tietosuoja: vanhan chatin kyselyloki (query_log) poistetaan, jos taulu on yhä kannassa.
set -euo pipefail
cd "$(dirname "$0")/.."

SRC=./vaalikone.db
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# WAL:n sisältö päätiedostoon, sitten johdonmukainen kopio
sqlite3 "$SRC" "PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null
sqlite3 "$SRC" ".backup '$TMP/vaalikone.db'"

sqlite3 "$TMP/vaalikone.db" "DROP TABLE IF EXISTS query_log; PRAGMA journal_mode=DELETE; VACUUM;" >/dev/null

gzip -9 -c "$TMP/vaalikone.db" > data/vaalikone.db.gz
ls -lh data/vaalikone.db.gz
