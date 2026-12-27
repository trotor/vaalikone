# Vaalikone

Suomen politiikan data koodausagentille. Kerää puolueiden vaaliohjelmat, varjobudjetit, hallitusohjelmat, kansanedustajien tiedot, äänestyshistorian ja vaalien ehdokkaat yhteen paikkaan. Claude Code, Codex tai muu agentti hakee lähteet MCP:n kautta ja vastaa itse, joten omaa kielimallia tai API-avainta ei tarvita. Sama data on käytettävissä myös komentoriviltä ja REST-rajapinnasta.

Rakennettu kevään 2027 eduskuntavaaleja varten.

## Ominaisuudet

- **22 puoluetta** — kaikki 20 Oikeusministeriön puoluerekisterissä olevaa puoluetta + rekisteristä poistetut PIR ja FP (`config/parties.yaml`)
- **2 650 dokumenttia** — 57 eduskuntavaaliohjelmaa, 22 eurovaaliohjelmaa, 45 kunta- ja aluevaaliohjelmaa, 129 puolue-/periaate-/erityisohjelmaa, 11 varjobudjettia, 1 421 ryhmäpuheenvuoroa, 712 äänestysdokumenttia (asia + eduskuntaryhmien kannat), hallitusohjelmat 2015–2023; kaikki embedattu (bge-m3)
- **Ryhmäpuheenvuorot 2019→** — eduskuntaryhmien viralliset kannat täysistunnoissa (välikysymykset, budjetit, lakiesitykset), puolue puheenvuoron hetken ryhmästä (`vaalikone ingest group-speeches`)
- **Eduskuntavaalit 2027 -aineistot** — vaihtoehtobudjetit 2027 (SDP, VIHR, VAS, LIIK), SDP:n poliittinen ohjelma 2026, Vihreiden puolueohjelma 2027–2031, Vasemmistoliiton tavoiteohjelma 2025–2028, RKP:n puolueohjelma 2025, LIB/SML/VAPL-vaaliohjelmat 2027, KD:n ja Kokoomuksen 2026 erityisohjelmat
- **Puoluerekisterin yleisohjelmat** — puolueiden rekisteriin toimittamat viralliset yleisohjelmat (PDF) suoraan puoluerekisteri.fi:stä (`vaalikone ingest party-register`)
- **FSD Pohtiva -ohjelma-arkisto** — vaali-, euro-, kunta- ja aluevaali-, periaate- ja erityisohjelmat tekstinä vuodesta 2019 (oletus) kaikille puolueille, duplikaattitarkistus puolueiden omia PDF:iä ja sivuja vastaan (`vaalikone ingest pohtiva`)
- **Täysistuntopuheenvuorot** — haettavissa uudesta `api.eduskunta.fi` -hausta (`vaalikone ingest speeches`)
- **Kirjalliset kysymykset (KK)** — 41 900+ kysymystä (`vaalikone ingest questions`)
- **2 677 kansanedustajaa** — eduskunnan avoin data vuodesta 1907
- **6 521 täysistuntoäänestystä 2019→** eduskuntaryhmien jakaumineen (ryhmä äänestyshetkellä) ja **1 297 671 edustajakohtaista ääntä** 2019→ (`vaalikone ingest votes`, api.eduskunta.fi); hakukorpuksessa asiakohtaisina dokumentteina (`vaalikone ingest vote-documents`), joten chat löytää ne
- **2 424 ehdokasta eduskuntavaaleista 2023** — äänimäärät, valintatieto, vaalipiiri (Tilastokeskus)
- **29 950 ehdokasta kuntavaaleista 2025** — kaikki 12 vaalipiiriä, äänimäärät ja valintatieto (`vaalikone ingest candidates --election kuntavaalit --year 2025`)
- **232 ehdokasta europarlamenttivaaleista 2024** — äänimäärät, vertausluku, valintatieto (15 valittua)
- **Presidentinvaali 2024** — 9 ehdokasta × 2 kierrosta, koko maan äänet (valittu: Stubb)
- **3 249 vaalirahoitusriviä** — eduskuntavaalit 2023, eurovaalit 2024, presidentinvaali 2024, kuntavaalit 2025: tukija, summa, ehdokas, puolue. Yksityishenkilöiden nimet ja kotikunnat on anonymisoitu, ja jokaiselta riviltä on linkki alkuperäiseen aineistoon (vaalirahoitusvalvonta.fi; lopullinen ilmoitus korvaa ennakkoilmoituksen)
- **Hallitusohjelmat 2015, 2019 (Rinne), 2019 (Marin), 2023 (Orpo)** — PDF:t valtioneuvostosta (ei puoluesidonnaisia)
- **Hybrid-haku** — SQLite full-text/LIKE + semanttinen vektorihaku (sqlite-vec); PostgreSQL+pgvector valinnainen
- **MCP-serveri** — 11 työkalua agentille: haku, dokumentin lukeminen, vertailu, äänestykset, ehdokkaat, tilastot
- **Tietokanta** — SQLite + sqlite-vec oletuksena (`./vaalikone.db`, ei Dockeria); PostgreSQL+pgvector valinnainen (`--profile pg`)
- **Taustatyöt** — Celery + Redis (`--queue`, profiili `queue`)
- **API-avainauth** — `VAALIKONE_API_KEY` + `X-API-Key` -header, SSRF-suoja
- **Offline-tuki** — haku toimii ilman nettiä


## Käyttöönotto agentilla

Helpoin tapa: avaa **[trotor.github.io/vaalikone](https://trotor.github.io/vaalikone/)** tai anna osoite suoraan agentillesi: *"Asenna minulle Vaalikone-MCP tämän sivun ohjeella: https://trotor.github.io/vaalikone/"*. Samat vaiheet käsin:

Tarvitset [uv:n](https://docs.astral.sh/uv/getting-started/installation/). Python ja riippuvuudet asentuvat sen kautta.

```bash
# 1. Lataa tietokanta (lataus 165 Mt, levyllä 430 Mt)
uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp --lataa

# 2. Kytke agenttiin
claude mcp add --scope user vaalikone -- uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp
codex mcp add vaalikone -- uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp
gemini mcp add -s user vaalikone uvx --from git+https://github.com/trotor/vaalikone vaalikone-mcp
```

Käynnistä agentti uudelleen ja kysy esimerkiksi: *Miten eduskuntaryhmät äänestivät Nato-jäsenyydestä?*

Kohta 1 uudelleen ajettuna hakee uuden version, jos sellainen on julkaistu. Kanta on kansiossa `~/Library/Application Support/vaalikone` (macOS), `~/.local/share/vaalikone` (Linux) tai `%LOCALAPPDATA%\vaalikone` (Windows); paikan voi vaihtaa muuttujalla `VAALIKONE_DATA_DIR`. Oman kannan saa käyttöön muuttujalla `VAALIKONE_DB`.

**Tarkempi haku (valinnainen):** `ollama pull bge-m3` ja Ollama käyntiin. Silloin haku ymmärtää myös kokonaiset kysymykset. Ilman sitä agentti hakee hakusanoilla.

**Vain itsepuuhaajille:** oma data alusta asti (tyhjä kanta, hae lähteistä): ks. [Asennus](#asennus) alla — `alembic upgrade head` luo skeeman, `vaalikone ingest ...` täyttää datan. Ei pakollista valmiilla dumpilla.

## Missä data säilyy?

**Kaikki data on paikallisessa SQLite-tiedostossa** `./vaalikone.db` — ei pilvessä, ei jaetussa kannassa, ei Dockeria:

- Tietokanta: `sqlite+aiosqlite:///./vaalikone.db` (projektin juuressa, git-ignoroitu)
- Vektorihaku: `sqlite-vec`-laajennus (ladataan automaattisesti yhteydessä)
- Taulut: `parties`, `representatives`, `votings` (täysistuntoäänestykset + eduskuntaryhmien jakaumat), `votes` (edustajakohtaiset äänet, `subject` = `votings.voting_id`), `documents`, `embeddings` (float32-BLOB), `sources`, `elections`, `candidates`, `campaign_finances` (vaalirahoitus)
- Valinnainen PostgreSQL+pgvector: `docker compose --profile pg up -d postgres` + `DATABASE_URL=postgresql+...` (ks. `.env.example`); datan siirto: `scripts/migrate_pg_to_sqlite.py`
- Valmis data jaettavaksi: `data/vaalikone.db.gz` (Git LFS, ~164 MB)
- GitHub-repo on julkinen: `data/`-kansion dumpit ovat kaikkien ladattavissa

**Mitä lähtee ulos koneelta?**
- Datan haku lähteistä (eduskunta.fi, stat.fi, puolueiden sivut) — vain HTTP GET
- Agentti näkee hakutulokset ja lähettää ne omalle kielimallilleen, kuten muunkin lukemansa. Vaalikone itse ei lähetä kysymyksiä mihinkään eikä tallenna niitä.
- Embeddingit voi generoida täysin lokaalisti Ollamalla (`ollama/bge-m3`) — silloin mikään teksti ei lähde koneelta.

## Järjestelmävaatimukset

- **Python** 3.12+ — **ei Dockeria tarvita oletuksena** (data on SQLite-tiedostossa)
- **Docker** valinnainen: PostgreSQL/pgvector (`--profile pg`) tai Celery-jono (`--profile queue`)
- **Levytila**: ~0,6 GB (Ollaman kanssa ~2 GB)
- **RAM**: vähintään 4 GB, suositus 8+ GB
- **GPU/Apple Silicon**: valinnainen, nopeuttaa lokaaleja malleja

### Valinnaiset

- **Ollama**: semanttinen haku (`bge-m3`)

### Tietosuoja ja tietoturva

- **Palvelin**: käynnistä `--host 127.0.0.1`; jos sidot `0.0.0.0`:aan, aseta `VAALIKONE_API_KEY`. Syötteiden pituus on rajattu.
- **MCP**: `ingest_url` vaatii `MCP_ALLOW_INGEST=true`.
- **Ingest**: SSRF-suoja tarkistaa myös jokaisen uudelleenohjauksen, estää ei-julkiset osoitteet (myös CGNAT) ja rajaa ladattavan koon.


## Asennus

### 1. Kloonaa ja konfiguroi

```bash
git clone https://github.com/trotor/vaalikone.git
cd vaalikone
cp .env.example .env
```

Muokkaa `.env`-tiedostoa:

```env
# Oletus: paikallinen SQLite (ei asennusta)
DATABASE_URL=sqlite+aiosqlite:///./vaalikone.db
# PostgreSQL vaihtoehtona: docker compose --profile pg up -d postgres
# DATABASE_URL=postgresql+asyncpg://vaalikone:vaalikone@localhost:5435/vaalikone
REDIS_URL=redis://localhost:6382/0  # vain --queue-taustatyöt

# Valinnainen: semanttinen haku
OLLAMA_BASE_URL=http://localhost:11434
DEFAULT_EMBED_MODEL=ollama/bge-m3
```

### 2. Asenna Python-riippuvuudet

```bash
python -m venv .venv
source .venv/bin/activate
pip install -e ".[dev]"     # pelkkä keruu ja API: ".[kaikki]"
```

### 3. Aja tietokantamigraatiot (luo SQLite-tiedoston skeeman)

```bash
alembic upgrade head
# tämä luo ./vaalikone.db:n ja kaikki taulut
```

### 4. Lataa valmis tietokanta (valinnainen)

Jos haluat aloittaa valmiilla datalla (2 650 dokumenttia, 22 puoluetta, 6 521 äänestystä + 1,3 milj. edustajan ääntä, 32 000+ ehdokasta, 3 249 vaalirahoitusriviä):

```bash
git lfs pull
gunzip -k data/vaalikone.db.gz    # → ./vaalikone.db
```

### 5. Tai syötä data alusta

```bash
# Puolueet (22 kpl, config/parties.yaml)
vaalikone seed parties

# Puoluerekisteri: lisää puuttuvat rekisteröidyt puolueet ja hae niiden yleisohjelmat (PDF)
vaalikone ingest party-register

# Kansanedustajat eduskunnan avoimesta datasta
vaalikone ingest representatives

# Täysistuntojen äänestykset (api.eduskunta.fi): äänestykset + ryhmäjakaumat 2019→,
# edustajakohtaiset äänet 2019→ (~200 riviä/äänestys). Idempotentti, ajettavissa uudelleen.
vaalikone ingest votes
vaalikone ingest votes --since 2026             # vain tuoreet
vaalikone ingest vote-documents                # äänestykset hakukorpukseen (dokumentti per asia), sitten embed

# Täysistuntopuheenvuorot ja kirjalliset kysymykset (uusi api.eduskunta.fi)
vaalikone ingest speeches ilmastonmuutos --max-results 100
vaalikone ingest group-speeches                    # ryhmäpuheenvuorot 2019→ (eduskuntaryhmien kannat)
vaalikone ingest questions --max-results 100 --valtiopaiva "2023 vp"

# Ehdokkaat eduskuntavaaleista 2023 (Tilastokeskus PxWeb)
vaalikone ingest candidates --year 2023

# Ehdokkaat kuntavaaleista 2025 — kaikki 12 vaalipiiriä kerralla
vaalikone ingest candidates --election kuntavaalit --year 2025

# Ehdokkaat europarlamenttivaaleista 2024 ja presidentinvaalista 2024
vaalikone ingest candidates --election europarlamenttivaalit --year 2024
vaalikone ingest candidates --election presidentinvaali --year 2024

# Vaalirahoitusrivit (vaalirahoitusvalvonta.fi CSV; tiedostot haetaan listaussivulta,
# uudempi versio ja lopullinen ilmoitus korvaavat vanhemman / ennakkoilmoituksen)
vaalikone ingest campaign-finance --election eduskuntavaalit --year 2023
vaalikone ingest campaign-finance --election europarlamenttivaalit --year 2024
vaalikone ingest campaign-finance --election presidentinvaali --year 2024
vaalikone ingest campaign-finance --election kuntavaalit --year 2025

# Kaikkien puolueiden vaaliohjelmat, puolueohjelmat ja varjobudjetit
# (osoitteet konfiguroitu: config/sources.yaml)
vaalikone ingest programs                          # kaikki
vaalikone ingest programs --party SDP              # vain yksi puolue
vaalikone ingest programs --kind varjobudjetti     # vain varjobudjetit
vaalikone ingest programs --party KD --refresh     # korvaa aiemmin haetut (esim. ohuet sivut)

# FSD Pohtiva: puolueohjelmat 2019→ (vaali-, EU-, kunta- ja alue-, periaate- ja erityisohjelmat).
# Aja VASTA party-registerin ja programsin JÄLKEEN: Pohtiva ohittaa ohjelmat, jotka on jo
# haettu puolueen omilta sivuilta tai rekisteristä (duplikaattitarkistus toimii vain tähän suuntaan).
vaalikone ingest pohtiva --dry-run                 # näytä mitä haettaisiin
vaalikone ingest pohtiva                           # kaikki kannan puolueet, suomeksi, 2019→
vaalikone ingest pohtiva --party VAS --since 2023  # yksi puolue, uudemmat
vaalikone ingest pohtiva --party RKP --lang sv     # ruotsinkieliset ohjelmat
vaalikone ingest pohtiva --type yleisohjelma --since 1990   # periaateohjelmien historia

# Kattavuus: puuttuuko odotettuja ohjelmia, budjetteja tai äänestyksiä (odotukset: config/kattavuus.yaml)
vaalikone export app && vaalikone coverage --online

# Kaikki komennot voi myös jonottaa taustalle (--queue, vaatii workerin):
vaalikone ingest url "https://..." --party SDP --queue

# Puolueohjelmia verkosta
vaalikone ingest url "https://www.kokoomus.fi/periaateohjelma/" --party KOK
vaalikone ingest crawl "https://www.vihreat.fi/ohjelmat/" --party VIHR --depth 2

# PDF-dokumentteja
vaalikone ingest pdf "https://www.perussuomalaiset.fi/wp-content/uploads/2018/10/periaateohjelma.pdf" --party PS

# Embeddings (semanttinen haku)
vaalikone ingest embed --model ollama/bge-m3
```

### 6. Käynnistä palvelin

```bash
uvicorn vaalikone.api.app:app --host 127.0.0.1 --port 8003   # 0.0.0.0 vain VAALIKONE_API_KEY:n kanssa
```

Rajapinnan kuvaus: **http://localhost:8003/docs**

## Ollama-mallien asennus (valinnainen)

Ollamaa käytetään vain semanttiseen hakuun.

```bash
# Asenna Ollama: https://ollama.com/download

# Embedding-mallit (vektorihaku)
ollama pull bge-m3             # 1.2 GB — paras suomenkielinen (suositus)
ollama pull mxbai-embed-large  # 669 MB — vaihtoehto
```

## Käyttö

### CLI

```bash
# Datan syöttö
vaalikone seed parties                          # Syötä puolueet
vaalikone ingest representatives                # Hae kansanedustajat
vaalikone ingest votes                          # Äänestykset + edustajien äänet 2019→
vaalikone ingest vote-documents                 # Äänestykset hakukorpukseen (aja embed perään)
vaalikone ingest speeches ilmastonmuutos        # Täysistuntopuheenvuorot
vaalikone ingest group-speeches                 # Ryhmäpuheenvuorot 2019→
vaalikone ingest questions --max-results 100   # Kirjalliset kysymykset
vaalikone ingest candidates --year 2023         # Ehdokkaat eduskuntavaalit 2023
vaalikone ingest candidates --election kuntavaalit --year 2025  # Kuntavaalit 2025
vaalikone ingest candidates --election europarlamenttivaalit --year 2024
vaalikone ingest campaign-finance --election kuntavaalit --year 2025  # Vaalirahoitus
vaalikone ingest programs                       # Vaaliohjelmat + varjobudjetit + hallitusohjelmat (config/sources.yaml)
vaalikone ingest programs --kind kuntavaaliohjelma  # Kuntavaaliohjelmat 2025
vaalikone ingest party-register                 # Puoluerekisteri: puolueet + yleisohjelmat
vaalikone ingest pohtiva                        # FSD Pohtiva: puolueohjelmat 2019→ (programsin jälkeen)
vaalikone ingest url <URL> --party SDP          # Indeksoi web-sivu
vaalikone ingest pdf <URL> --party PS           # Indeksoi PDF
vaalikone ingest crawl <URL> --party VIHR --depth 2  # Rekursiivinen crawlaus
vaalikone ingest embed --model ollama/bge-m3    # Generoi embeddings

# Haku ja kysely
vaalikone search "metsäkeskus"                  # Tekstihaku
vaalikone search "verotus" --party KOK          # Puoluekohtainen haku

# Tilastot ja hallinta
vaalikone stats                                 # Tietokannan tilastot
vaalikone documents                             # Dokumentit puolueittain
vaalikone documents --party VIHR                # Yhden puolueen dokumentit
vaalikone sources list                          # Lähteet
vaalikone compare-embeddings                    # Vertaile embedding-malleja
```

### REST API

```
GET  /health                    Terveystarkistus
GET  /api/v1/stats              Tietokannan tilastot
GET  /api/v1/parties            Puolueet
GET  /api/v1/parties/{abbr}     Puolueen tiedot + tilastot
GET  /api/v1/representatives    Kansanedustajat (?party=SDP)
GET  /api/v1/documents          Dokumentit (?party=VIHR)
GET  /api/v1/sources            Datalähteet
GET  /api/v1/search?q=...       Tekstihaku (?party=KOK&limit=10)
GET  /api/v1/compare?q=...      Puoluevertailu (lähdeotteet per puolue)
GET  /api/v1/elections          Vaalit
GET  /api/v1/elections/{id}/candidates  Ehdokkaat (?party=SDP&elected_only=true&q=...)
GET  /api/v1/elections/{id}/stats       Puoluekohtaiset tilastot vaaleista
GET  /api/v1/representatives/{id}/votes  Kansanedustajan äänestyshistoria otsikoilla
```

### MCP-serveri

Käyttöönotto: ks. [Käyttöönotto agentilla](#käyttöönotto-agentilla). Kehityksessä oman kannan kanssa: `VAALIKONE_DB=./vaalikone.db .venv/bin/vaalikone-mcp`.

Työkalut: `search` (hybridihaku: hakusanat tai kokonainen kysymys), `read_document` (dokumentin teksti sivuittain), `compare`, `list_parties`, `get_party`, `list_documents`, `party_votes` (eduskuntaryhmien äänet asiasta), `search_votes` (edustajien äänet), `list_candidates`, `stats`, `ingest_url` (oletuksena estetty).

`search` ja `compare` käyttävät samaa hybridihakua (tekstihaku + bge-m3-vektorihaku), joten ne löytävät myös asiakohtaiset äänestysdokumentit ("Miten puolueet äänestivät Natoon liittymisestä?"). `party_votes` hakee ensin tekstiosumat asian otsikosta tai asiakirjatunnuksesta ("HE 315/2022", "työttömyysturva"); jos niitä ei ole, se hakee semanttisesti lähimmät asiat, joten arkikielinen aihe toimii ("Nato" → Pohjois-Atlantin sopimus ja Nato-selonteko, "hyvinvointialueet" → sote-uudistus). Kustakin asiasta näytetään enintään kolme äänestystä, hyväksymisäänestykset ensin, ja osuman tyyppi. `search_votes` (edustajien äänet) hakee osamerkkijonolla. Vektorihaku vaatii käynnissä olevan Ollaman ja `bge-m3`-mallin; ilman sitä haku palaa pelkkään tekstihakuun.

### Tietoturva

Kun `VAALIKONE_API_KEY` on asetettu, kaikki `/api/v1/*`-päätteet vaativat
`X-API-Key`-headerin. URL-connectoreissa on
SSRF-suoja (yksityiset IPt, localhost ja muut kuin http/https -skeemat estetään).
Docker Compose -portit on sidottu 127.0.0.1:een ja kontit ajavat non-root-käyttäjänä.

## Docker Compose

### Portit

| Palvelu | Portti | Huom |
|---------|--------|------|
| FastAPI | 8003 | REST API (profiili `api`) |
| PostgreSQL | 5435 | valinnainen, profiili `pg` (+ pgvector) |
| Redis | 6382 | valinnainen, profiili `queue` (Celery) |
| Keycloak | 8083 | profiili `auth` |

Oletus: ei kontteja — SQLite-tiedosto `vaalikone.db` projektin juuressa.

Portit on siirretty +3 oletuksesta päällekkäisyyksien välttämiseksi.

### Komennot

```bash
docker compose --profile pg up -d postgres    # Valinnainen: PostgreSQL/pgvector
docker compose --profile queue up -d redis worker  # Valinnainen: Celery-taustatyöt
docker compose --profile api up -d            # Valinnainen: API konttina
# Oletuksena ei tarvita mitään: data on ./vaalikone.db (SQLite + sqlite-vec)
docker compose down                          # Sammuta
docker compose down -v                       # Poista pgdata (SQLite-tiedosto ei katoa)
```

## Embedding-mallien vertailu

Benchmark suomenkielisellä politiikkadatalla (15 kyselyä):

| Malli | Keskiarvo | Voitot | Puoluekattavuus | Koko |
|-------|-----------|--------|-----------------|------|
| **bge-m3 (lokaali)** | **0.578** | **12/15** | **11/16** | 1.2 GB |
| OpenAI text-embedding-3-small | 0.513 | 2/15 | 7/16 | — |
| zembed-1 (lokaali) | 0.486 | 0/15 | 11/16 | 2.5 GB |
| mxbai-embed-large (lokaali) | 0.637* | 10/15* | 8/16* | 669 MB |

\* mxbai-embed-large sai parhaat pisteet mutta vain 5 % dokumenteista embeddautui onnistuneesti (epävakaa).

**Suositus: bge-m3** — paras vakaus (100 %) + hyvä laatu suomeksi.

## Puolueet

Puoluelista seuraa Oikeusministeriön puoluerekisteriä (https://puoluerekisteri.fi, 20 puoluetta 11/2026).
`config/parties.yaml` yhdistää rekisterin (`registry_id`) ja Pohtivan (`pohtiva`) puoluekoodit vaalikoneen lyhenteisiin.

### Eduskuntapuolueet
SDP, KOK, PS, KESK, VIHR, VAS, RKP, KD, LIIK

### Muut rekisteröidyt puolueet
SKP, VKK, LIB, EOP, SML, AP (Avoin Puolue), KRI (Kristallipuolue), VAPL (Vapauden liitto),
TP (Totuuspuolue), HAMP (Hamppupuolue), SGP (Suomen Graniittipuolue)

### Rekisteristä poistetut (data säilytetty)
PIR (Piraattipuolue), FP (Feministinen puolue)

### Puoluedatan lähteet ja kattavuus

| Lähde | Komento | Mitä tuo |
|-------|---------|----------|
| Puolueiden omat sivut | `ingest programs` | Vaaliohjelmat, varjobudjetit, uusimmat puolueohjelmat (esim. Vihreiden puolueohjelma 2027–2031, Vapauden liiton eduskuntavaaliohjelma 2027) — `config/sources.yaml` |
| Puoluerekisteri | `ingest party-register` | Viralliset yleisohjelmat niiltä 10 puolueelta 20:stä, joilla liite on rekisterissä (AP, KRI, VKK, VAPL, TP, LIB, EOP, HAMP, SML, SGP). |
| Eduskunta (api.eduskunta.fi) | `ingest group-speeches` | 1 421 ryhmäpuheenvuoroa 2019→ — eduskuntaryhmän virallinen kanta jokaiseen isoon keskusteluun |
| Eduskunta (api.eduskunta.fi) | `ingest votes` | 6 521 täysistuntoäänestystä 2019→ ryhmäjakaumineen + 1 297 671 edustajan ääntä, 712 asiakohtaista dokumenttia hakukorpuksessa — miten puolueet oikeasti äänestivät (MCP: `party_votes`, `search_votes`) |
| FSD Pohtiva | `ingest pohtiva` | ~190 suomenkielistä ohjelmaa 2019→: eurovaaliohjelmat 2024, kunta- ja aluevaaliohjelmat 2025, periaate- ja erityisohjelmat. Jo kannassa olevat (3-sanajonojen kattavuus ≥ 50 %) ohitetaan, ja tyypittömälle kopiolle annetaan Pohtivan tyyppi ja vuosi. |

Järjestys tuoreeseen kantaan: `seed parties` → `party-register` → `programs` → `pohtiva` → `embed`.

Uusien ohjelmien löytäminen: puolueiden WordPress-sivukartat (`/sitemap_index.xml`, `lastmod`) kertovat
mitkä ohjelmasivut ovat uusia tai päivittyneitä; lisää löydökset `config/sources.yaml`:iin ja aja `ingest programs`
(jo haetut ohitetaan ennen latausta). keskusta.fi estää harvesterin (403) 11/2026 — Keskustan ohjelmat tulevat Pohtivasta.

Ohjelmatyypit (`content_type`): `vaaliohjelma` (eduskunta), `eurovaaliohjelma`, `kuntavaaliohjelma` (kunta + alue),
`puolueohjelma` (yleis-, periaate-, tavoite- ja erityisohjelmat), `varjobudjetti`, `hallitusohjelma`.
Pohtivan dokumenteissa on lisäksi `metadata.year`, `metadata.election` ja `published_at` (ohjelman vuosi).

## Kehitys

```bash
python -m pytest tests/ -v                # Testit
ruff check src/ tests/                    # Linting
alembic revision --autogenerate -m "..."  # Uusi migraatio
alembic upgrade head                      # Aja migraatiot
```

## Vianmääritys

### Portti varattu

```bash
lsof -ti:8003 | xargs kill -9
```

### Tietokantayhteys ei toimi

```bash
docker compose ps
docker compose logs postgres
```

### Embedding-dimensiovirhe

```bash
docker exec $(docker ps -qf "name=postgres") psql -U vaalikone \
  -c "DELETE FROM embeddings; ALTER TABLE embeddings ALTER COLUMN embedding TYPE vector;"
vaalikone ingest embed --model ollama/bge-m3 --force
```

## Datalähteet

- **Eduskunnan avoin data**: https://avoindata.eduskunta.fi ja https://api.eduskunta.fi (kansanedustajat, äänestykset, puheenvuorot, kirjalliset kysymykset)
- **Tilastokeskus PxWeb**: https://pxdata.stat.fi — ehdokkaat ja äänimäärät eduskunta- ja kuntavaaleissa (`evaa/`, `kvaa/`-taulut)
- **Puolueiden verkkosivut**: vaaliohjelmat, puolueohjelmat, varjobudjetit (osoitteet: `config/sources.yaml`)
- **Oikeusministeriön puoluerekisteri**: https://puoluerekisteri.fi — rekisteröidyt puolueet ja niiden yleisohjelmat (julkinen `publicapi`, `vaalikone ingest party-register`)
- **Valtioneuvoston julkaisut**: hallitusohjelmat (julkaisut.valtioneuvosto.fi)
- **Vaalirahoitusvalvonta**: vaalirahoitusilmoitusten tutkittavat aineistot, CSV (`vaalikone ingest campaign-finance`)
- **FSD Pohtiva**: POHTIVA – Poliittisten ohjelmien tietovaranto, Yhteiskuntatieteellinen tietoarkisto (FSD), Tampereen yliopisto, https://www.fsd.tuni.fi/pohtiva/ (`vaalikone ingest pohtiva`). Pohtivaan viitataan tieteellisen käytännön mukaan; Tietoarkisto pyytää tiedon julkaisuista, joissa aineistoa on hyödynnetty. Harvesteri pitää pyyntöjen välillä 1 s tauon.
- **vaalit.fi**: vaalilainsäädäntö ja äänestysinfo

> Huom: Eduskunnan nykyinen API (avoindata.eduskunta.fi) poistuu käytöstä vuoden 2026 lopussa.

## Tekijä ja julkaisija

Tekijä: Tero Rönkkö. Julkaisija: [Inetor](https://inetor.fi).

## Lisenssi

Ohjelmakoodi: [MIT](LICENSE). Lisenssi ei koske tietokannan aineistoja: ohjelmien, puheenvuorojen ja muiden lähteiden oikeudet kuuluvat niiden alkuperäisille julkaisijoille.
