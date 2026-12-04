# TODO

## Tehty (2026-11-25)

### Tietoturva
- [x] API-autentikaatio (`VAALIKONE_API_KEY` + `X-API-Key`-header, `/health` ja `/` avoinna)
- [x] Malli-allowlist chat-endpointtiin (`CHAT_ALLOWED_MODELS`)
- [x] URL-validointi SSRF-suojaksi (`ingest/url_validation.py`, käytössä web/pdf/crawler)
- [x] ILIKE wildcard -eskalointi (`escape_ilike`, escape `\`, `%`, `_`)
- [x] Docker-porttien sitominen 127.0.0.1:hin
- [x] Dockerfile: non-root user
- [x] Salasanojen siirto ympäristömuuttujiin (docker-compose `${VAR:-default}`)

### Uusi data
- [x] Kaikkien 16 puolueen vaaliohjelmat/puolueohjelmat + varjobudjetit 2026 (`config/sources.yaml`, `vaalikone ingest programs`)
- [x] Täysistuntopuheenvuorot (`ingest speeches`, uusi `api.eduskunta.fi`)
- [x] Kirjalliset kysymykset KK (`ingest questions`, 41 900+ kpl)
- [x] Ehdokasdata eduskuntavaalit 2023 (Tilastokeskus PxWeb `evaa/13t3.px`, 2 424 ehdokasta)
- [x] API: `/elections`, `/elections/{id}/candidates`, `/elections/{id}/stats`, `/representatives/{id}/votes`
- [x] MCP-työkalut: `search_votes`, `party_votes`, `list_candidates`

### Tekninen kehitys
- [x] Celery-työntekijä (`workers/tasks.py`) + `--queue` CLI-komennoissa, worker docker composessa
- [x] Tietokanta: indeksit, unique-constraints (dedup), pg_trgm, `representatives.person_id`
- [x] Haku: N+1-korjattu (snippetit SQL:ssä), ILIKE-escape
- [x] CI/CD (GitHub Actions: ruff, pytest + postgres-palvelu, docker build)
- [x] Dependency lockfile (`uv.lock`)
- [x] Alembic: `DATABASE_URL`-env override

### Web UI
- [x] Vastauksen streaming (SSE, `/api/v1/chat/stream`)
- [x] Keskusteluhistoria (localStorage + sivupaneeli)
- [x] Mobiili-responsiivisuus (media query)
- [x] Tumma/vaalea teema (localStorage)
- [x] Puolueiden värikoodit lähdetageissa
- [x] API-avain -kenttä (X-API-Key, localStorage)

## Tehty (2026-12-04)

### Data
- [x] SDP:n talousohjelma 2028–2031 "Reilumpi vaihtoehto" (4.12.2026) ja vaihtoehtobudjetin 2027 vaikutuslaskelmat
- [x] Sopeutusohjelmat: Vihreät 2027–2031 (2.12.), Keskusta (26.11.), KD (11/2026)
- [x] Keskustan vaihtoehtobudjetti 2027, PS:n koulutus- (27.11.) ja maahanmuuttopoliittinen ohjelma (12/2026), Vihreiden eläinpoliittinen ohjelma (12/2026)
- [x] Löytöajo: puolueiden sivukartat lastmod ≥ 26.11.2026
- [x] Äänestykset 2026 (+26), äänestysdokumentit (+12), ryhmäpuheenvuorot (+8); kaikki 88 lähdelinkkiä tarkistettu (200)

### Haku
- [x] SQLite-tekstihaku termeittäin: kokonainen kysymys ei enää vaadi täsmälleen samaa fraasia (aiemmin text-only/read-only palautti lähes aina "Ei hakutuloksia"); otsikko mukana
- [x] Hybridihaku täyttää `limit`in eri dokumenteilla ja lomittaa teksti- ja semanttiset osumat

### Tietoturva ja tietosuoja
- [x] `/suggestions` ei enää näytä muiden käyttäjien kysymyksiä; LLM-ehdotus välimuistissa (10 min)
- [x] `query_log`-säilytysaika (`QUERY_LOG_RETENTION_DAYS`, oletus 30), tietosuojahuomautus UI:ssa
- [x] Syötteiden pituusrajat, `LLM_MAX_TOKENS`, `/suggest` read-only-suoja, virheviestit eivät vuoda sisäisiä tietoja
- [x] SSRF: uudelleenohjaukset validoidaan, CGNAT estetty, kokoraja; MCP `query` allowlist, `ingest_url` vain `MCP_ALLOW_INGEST`:lla
- [x] UI: read-only-tila toimii, striimausvirheet näytetään, vain http(s)-lähdelinkit, API-avain sessionStorageen
- [x] Embedding: `exists`-tarkistus mallikohtainen, `--force` ei tee duplikaatteja; `OLLAMA_BASE_URL` käytössä
- [x] Engine/yhteyspooli kerran per prosessi (ei per pyyntö)
- [x] Ollama-LLM: `num_ctx` (oletus 2048 katkaisi kontekstin → malli ei nähnyt kärkilähteitä)
- [ ] **OpenAI-avain on julkisen repon historiassa (`.env.bak`, commit bc617db) — mitätöi ja vaihda avain**
- [ ] Vaalirahoitusdatan yksityishenkilölahjoittajat julkisessa dumpissa — päätä anonymisoidaanko
- [ ] PostgreSQL: `query_log.created_at` DEFAULT on jäätynyt vakioksi (vanha migraatio) — korjaava migraatio
- [ ] PostgreSQL-tekstihaku (`plainto_tsquery`) vaatii kaikki sanat — sama termihaku kuin SQLitessä?
- [ ] SSRF: DNS rebinding (httpx resolvoi nimen uudelleen validoinnin jälkeen)
- [ ] Vanha `data/vaalikone-dump.sql.gz` (Postgres-dumppi) sisältää yhä `query_log`-rivejä ja on vanhentunut — poista tai tee uudelleen
- [ ] RKP:n ja Vasemmistoliiton sopeutusohjelmat (odotetaan tammikuussa 2027)

## Seuraavat vaiheet

### Eurooppalaiset AI-mallit (kokeiltava)
- [ ] **Mistral** — `mistral-small`, `mistral-medium` LiteLLM:n kautta
- [ ] **Mistral Embed** — embedding-malli, vertaa bge-m3:een
- [ ] **Grok** (xAI) — `xai/grok-2` (vaatii XAI_API_KEY)
- [ ] **Cohere** — `command-r`, Embed v3 suomeksi
- [ ] **Mistral lokaalit** — `mistral-nemo:12b` Ollamassa

### Lisädata
- [x] Puoluerekisteri-harvesteri: 20 rekisteröityä puoluetta + yleisohjelmat (`ingest party-register`) (2026-11-26)
- [x] FSD Pohtiva -harvesteri: puolueohjelmat 2019→, EU-vaaliohjelmat, duplikaattitarkistus (`ingest pohtiva`) (2026-11-26)
- [x] Ryhmäpuheenvuorot 2019→ (`ingest group-speeches`, 1 421 kpl) (2026-11-26)
- [x] Vaalirahoitus korjattu (CSV:n heittomerkkilainaus + UTF-8: kaikki vanhat rivit olivat tyhjiä) ja laajennettu EU 2024, PV 2024, KV 2025 (2026-11-26)
- [x] Vaihtoehtobudjetit 2027 (SDP, VIHR, VAS, LIIK) ja 2026-ohjelmat sivukarttojen löytöajolla (2026-11-26)
- [x] Äänestykset uudesta api.eduskunta.fi:stä: `votings` 2019→ ryhmäjakaumineen, edustajakohtaiset äänet 2019→ (1,3 milj.); vanhan avoindata-taulun rikkinäiset rivit (99,97 % "poissa", ei päivämääriä) korvattu (2026-11-26)
- [x] Äänestykset RAG-korpukseen: 712 asiakohtaista dokumenttia ryhmien kantoineen (`ingest vote-documents`) (2026-11-26)
- [x] Roskadokumentit poistettu: 119 kpl (tietosuoja-, yhteystieto- ja jäsensivut, navigaatiosivut, ohjelmaksi tyypitetyt laskeutumissivut, Pohtivan listasivut, tarkat kaksoiskappaleet) (2026-11-26)
- [ ] Kirjalliset kysymykset nykyiseltä vaalikaudelta (hakuehto `valtiopaiva` ei suodata valtiopaivaasia-kategoriassa — selvitä oikea kenttä)
- [ ] Eduskuntavaaliohjelmat 2027 — puolueet julkaisevat talvella 2026–27; lisää `config/sources.yaml`:iin ja aja `ingest pohtiva --since 2026` kun FSD on arkistoinut
- [ ] Puolueiden säännöt rekisteristä (`publicapi/attachment/{id}/2/rules.pdf`) — tarvitaanko?
- [ ] Puoluetuki ja puolueiden tukiilmoitukset (vaalirahoitusvalvonta.fi)
- [ ] Kuntavaalit 2025 — ehdokasdata (stat.fi kvaa / oikeusministeriö)
- [ ] Eduskuntavaalit 2027 — ehdokas- ja tulosdata kun julkaistaan
- [ ] Vaalikoneiden vastausdata (YLE, HS) jos saatavilla
- [ ] Kansanedustajien some-tilit (X/Twitter)
- [ ] Vaalirahailsmoitukset (vaalirahoitus.fi)
- [ ] Hallitusohjelma 2023 + budjetit (valtioneuvosto.fi, VM)
- [ ] Eduskunnan vanha avoindata siirtyy 2027 uuteen palveluun — päivitä `EDUSKUNTA_API_URL`

### Tekninen kehitys
- [ ] Keycloak-autentikaatio tuotantoon (dev-profiili jo composessa)
- [ ] Rate limiting API:lle (esim. slowapi)
- [ ] Tietokantadumpin automaattinen päivitys (cron)
- [ ] Lisää testejä: ingest-polkujen integraatiotestit mockatulla API:lla
