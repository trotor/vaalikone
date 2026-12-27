#!/usr/bin/env bash
# Tee jaettava tietokantadumppi data/vaalikone.db.gz paikallisesta ./vaalikone.db:stä.
# Tietosuoja: vanhan chatin kyselyloki (query_log) poistetaan, jos taulu on yhä kannassa,
# ja yksityisten lahjoittajien nimet ja kotikunnat anonymisoidaan (source_url jää).
# Tekijänoikeus: Ylen sivut poistetaan.
set -euo pipefail
cd "$(dirname "$0")/.."

SRC=./vaalikone.db
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# WAL:n sisältö päätiedostoon, sitten johdonmukainen kopio
sqlite3 "$SRC" "PRAGMA wal_checkpoint(TRUNCATE);" >/dev/null
sqlite3 "$SRC" ".backup '$TMP/vaalikone.db'"

sqlite3 -bail "$TMP/vaalikone.db" >/dev/null <<'SQL'
DROP TABLE IF EXISTS query_log;
UPDATE campaign_finances
   SET donor_name = 'Yksityishenkilö', donor_first_names = NULL,
       donor_last_name = NULL, donor_municipality = NULL
 WHERE form_numbers = '2.3' OR trim(coalesce(donor_last_name, '')) <> '';
UPDATE campaign_finances SET loan_name = NULL;
CREATE TEMP TABLE yle AS SELECT id FROM sources
 WHERE url LIKE 'https://yle.fi%' OR url LIKE 'http://yle.fi%' OR url LIKE '%.yle.fi/%';
DELETE FROM embeddings WHERE document_id IN
 (SELECT id FROM documents WHERE source_id IN (SELECT id FROM yle));
DELETE FROM documents WHERE source_id IN (SELECT id FROM yle);
DELETE FROM sources WHERE id IN (SELECT id FROM yle);
PRAGMA journal_mode=DELETE;
VACUUM;
SQL

# Vajaata aineistoa ei jaeta: sama tarkastus kuin scripts/paivita_sovelluskanta.sh:ssä
PATH="$PWD/.venv/bin:$PATH"
vaalikone export app --source "$TMP/vaalikone.db" --out "$TMP/app.db"
vaalikone coverage --db "$TMP/vaalikone.db" --app "$TMP/app.db"

gzip -9 -c "$TMP/vaalikone.db" > data/vaalikone.db.gz
ls -lh data/vaalikone.db.gz
