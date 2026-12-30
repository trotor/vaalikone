# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Fresh Environment Setup (for AI agents)

Run these commands in order to set up a new development environment:

```bash
# 1. Install dependencies
python -m venv .venv && source .venv/bin/activate
pip install -e ".[dev]"

# 2. Start database
docker compose up -d postgres redis
sleep 5  # wait for healthy

# 3. Configure
cp .env.example .env
# No API key or LLM needed: the coding agent answers via MCP

# 4. Run migrations
alembic upgrade head

# 5. Load existing data (SQLite, the default database)
git lfs pull
gunzip -c data/vaalikone.db.gz > vaalikone.db

# 6. OR seed fresh data
vaalikone seed parties
vaalikone ingest representatives
vaalikone ingest votes
vaalikone ingest embed --model ollama/bge-m3

# 7. Install Ollama models (macOS)
# brew install ollama  # or download from https://ollama.com/download
ollama pull bge-m3              # embedding (1.2 GB) — required for semantic search

# 8. Start server
uvicorn vaalikone.api.app:app --host 127.0.0.1 --port 8003   # 0.0.0.0 vain VAALIKONE_API_KEY:n kanssa
```

## Common Commands

```bash
# Tests (SQLite by default; CI runs them against PostgreSQL on 5435 via DATABASE_URL)
python -m pytest tests/ -v
python -m pytest tests/test_api.py::test_health -v

# Lint
ruff check src/ tests/

# Migrations
alembic upgrade head
alembic revision --autogenerate -m "description"

# Server (must run from project root for .env)
uvicorn vaalikone.api.app:app --host 127.0.0.1 --port 8003   # 0.0.0.0 vain VAALIKONE_API_KEY:n kanssa

# Data ingestion
vaalikone ingest url <URL> --party SDP
vaalikone ingest pdf <URL> --party PS
vaalikone ingest crawl <URL> --party VIHR --depth 2 --max-pages 50
vaalikone ingest embed --model ollama/bge-m3
vaalikone ingest representatives            # kansanedustajat (dedup person_id:llä)
vaalikone ingest votes                     # äänestykset 2019→ (votings + ryhmäjakaumat + edustajien äänet, api.eduskunta.fi)
vaalikone ingest vote-documents            # votings -> AANESTYS-dokumentit (asiakirja + kohta), sitten ingest embed
vaalikone ingest speeches ilmastonmuutos --max-results 100   # täysistuntopuheet (api.eduskunta.fi)
vaalikone ingest questions --max-results 100                 # kirjalliset kysymykset (KK)
vaalikone ingest candidates --year 2023    # ehdokkaat Tilastokeskuksesta
vaalikone ingest programs                  # vaaliohjelmat + varjobudjetit kaikilta puolueilta (config/sources.yaml)
vaalikone ingest party-register            # puoluerekisteri.fi: puolueet (registry_id parties.yaml:ssa) + yleisohjelma-PDF:t
vaalikone ingest pohtiva                   # FSD Pohtiva: ohjelmat 2019→, aja programsin jälkeen (dedup vain siihen suuntaan)
vaalikone ingest group-speeches            # ryhmäpuheenvuorot 2019→ (api.eduskunta.fi, puolue = ryhmä puheen hetkellä)
vaalikone ingest campaign-finance --election kuntavaalit --year 2025   # vaalirahoitus (CSV-tiedostot listaussivulta)
# Kaikki yllä --queue:lla taustatöiksi Celeryyn (docker compose up worker)

# Worker
celery -A vaalikone.workers.tasks worker --loglevel=info

# Queries
vaalikone search "verotus"
vaalikone stats
vaalikone documents
vaalikone compare-embeddings

# Kevyt kanta mobiilisovellukselle (ei upotuksia, edustajien ääniä, ehdokkaita eikä lahjoittajia)
vaalikone export app                       # → vaalikone-app.db
vaalikone coverage --online                # onko odotettu aineisto kannassa ja sovelluksessa (virhe, jos puuttuu)
vaalikone update                           # koko päivitys yhdellä komennolla, ohje: docs/aineiston-paivitys.md
scripts/paivita_sovelluskanta.sh           # vain koonti, tarkastus ja kopio iOS-projektiin
```

The public MCP service must always hold the same data as the app: whenever the app DB is released, run `scripts/vie_palvelimelle.sh` too (data only; the target comes from `VAALIKONE_SSH`, never from the repo).

Expected material is in `config/kattavuus.yaml` (party, year, kind, expectation, reason, source). Never derive expectations from the database; add rows from the original source. Budgets carry `year` (published) and `budget_year` in `config/sources.yaml`.

## Architecture

Finnish political data for coding agents. Ingests party programs, shadow budgets, parliamentary votes, and MP data; the agent retrieves sources over MCP and writes the answer itself. **No LLM, API key or chat UI in this project** (removed 2026-12-22 on purpose; do not add back).

### Data flow

```
Ingest: URL/PDF/API/crawl -> connectors -> chunking -> embedding -> PostgreSQL+pgvector
Query:  Question -> hybrid search (FTS + ILIKE + vector) -> excerpts with URL + document_id -> agent (read_document) -> answer
```

### Key layers

- **`models/`** — SQLAlchemy 2.0 async. All use `UUIDMixin` from `base.py`. `Embedding` uses `pgvector` with flexible dimensions (`Vector()`) to support multiple embedding models simultaneously.

- **`ingest/`** — Ingestion pipeline. `connectors/` has eduskunta API, web/trafilatura, PDF/PyMuPDF, recursive crawler. `pipeline.py` orchestrates chunk->embed->store with per-document commits and isolated sessions. `embedder.py` calls Ollama directly; other providers are not supported.

- **`query/`** — `hybrid_search.py` combines PostgreSQL FTS (`plainto_tsquery('finnish', ...)`) with ILIKE fallback for compound words, plus pgvector cosine similarity filtered by `model_name`. `pipeline.py` merges text + semantic results, deduplicates.

- **`api/`** — FastAPI app. `routes/query.py` has search and compare. `/` redirects to `/docs`. Queries are not logged.

- **`mcp/`** — `server.py` tools, `main.py` the `vaalikone-mcp` launcher (runs from any folder, overrides a foreign `.env`), `data.py` downloads the published DB (Git LFS) with sha256 check. Base dependencies are only what MCP needs; ingest/API need the `kaikki` extra.

- **`ios/Vaalikone/`** — native SwiftUI trial app on the exported app DB, offline; see its `README.md`. `Hakusanat.swift` mirrors `search_terms` and `Kanta.rakenneversio` mirrors `SCHEMA_VERSION`: change both sides together. Every test build gets a new major.minor.patch in `Versio.xcconfig` (feature = minor, fix = patch, 1.0.0 = App Store; build number always +1) and an entry in `ios/CHANGELOG.md`.

- **`android/`** — native Kotlin/Compose app with the same screens, data and results as iOS; see its `README.md`. `data/` ports the Swift package `VaalikoneData` one to one: change both sides together and run the comparison (`Vertailuajo`). The DB, quizzes and version number are read from the iOS project.

- **`store/`** — store texts, screenshots, privacy/support page and the draft-filling scripts for both stores; see its `README.md` (also the release log).

- **`cli/`** — Click CLI as `vaalikone` entrypoint. Each file is a command registered in `main.py`.

### Configuration

`.env` is loaded by pydantic-settings in `core/config.py`. `MCP_ALLOW_INGEST` (false) guards the only writing MCP tool. Shared dump: `scripts/make_dump.sh` (always use it: it anonymises private donors and removes yle.fi pages, which must not be published).

### Database

PostgreSQL 16 + pgvector + pg_trgm on port **5435** (all ports +3: Redis 6382, Keycloak 8083, API 8003). Test DB `vaalikone_test` auto-created by `docker/postgres/init.sql`. Alembic reads `DATABASE_URL` env override. Newer schema: `votes.subject_title`, `representatives.person_id` (unique), `elections` + `candidates` tables, trigram index on `documents.content_text`, unique (representative_id, subject) on votes.

### New data sources (2026-11)

- `api.eduskunta.fi` (new search API): `ingest speeches` (category puheenvuoro, full text), `ingest questions` (KK via expression `eduskuntatunnus:KK`, XML body via `/valtiopaivaasiat/{tunnus}/xml`). Old `avoindata.eduskunta.fi` table API moves to the new service in 2027 — override with `EDUSKUNTA_API_URL` / `EDUSKUNTA_SEARCH_URL`.
- Votes: `ingest/votes.py`, category `aanestys` filtered by `istuntovpvuosi` (max 100 per page, unstable order → passes until all ids seen). `votings` table holds title/asia/document + `group_results` computed from per-MP events (group at vote time); `votes.subject` = `votings.voting_id`. SQLite: harvester creates `votings` itself; Postgres: Alembic `b7e1c2d3f4a5`. `representatives.party_id` = group in the newest voting, sitting MPs only (former MPs and the non-voting Speaker → NULL; needs a run that reaches the current year). MCP: `search_votes`, `party_votes` (`query/votes.py:find_votings`: text hits capped 3/matter; if none, semantic over AANESTYS docs using chunk_index 0 only — later chunks are numeric group lines that match everything — within 0.04 of the best, mapped back via `metadata.voting_ids`). MCP `search`/`compare` share one hybrid retrieval. RAG: `ingest vote-documents` builds one AANESTYS document per (document_ref, item_title) — budget HEs split per pääluokka — replaced when the voting count changes.
- Tilastokeskus PxWeb `StatFin/evaa/13t3.px`: candidate votes 2023 (`ingest connectors/tilastokeskus.py`).

### Multi-model embeddings

Multiple models coexist via `model_name` column. `semantic_search()` filters by `embed_model`. Best model for Finnish: `ollama/bge-m3` (benchmark: 0.578 avg, 12/15 wins, 11/16 parties found).

### Finnish language gotchas

- FTS misses compound words ("Metsäkeskuslain" vs "metsäkeskus"). ILIKE fallback catches these. ILIKE-only hits get baseline relevance 0.01.
- bge-m3 is best for Finnish embeddings. nomic-embed-text is weak for Finnish.
- Crawler uses Finnish political keyword heuristics with optional LLM relevance check.

### Security (implemented)

- API key auth: set `VAALIKONE_API_KEY`, then all `/api/v1/*` require `X-API-Key` header (`api/deps.py:verify_api_key`). `/` and `/health` stay open.
- SSRF guard: `ingest/url_validation.py:validate_public_url` blocks non-http(s), localhost, private/loopback/link-local IPs (incl. DNS resolution); wired into web/pdf/crawler connectors.
- ILIKE wildcards escaped in `query/hybrid_search.py:escape_ilike`.
- Docker ports bound to 127.0.0.1, passwords via env vars, Dockerfile runs as non-root `app` user.

### Still open (pre-production)

- Keycloak for real user auth (dev profile in docker-compose).
- Rate limiting on the API.
- PostgreSQL text search (`plainto_tsquery`) still ANDs every word; SQLite has term-based min-should-match (`hybrid_search.search_terms`).
- SSRF: DNS rebinding (httpx re-resolves after validation) is not closed.
