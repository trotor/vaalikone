# Louhi Vaalikone, iOS

Natiivi SwiftUI-sovellus, jolla vaalikoneen aineistoa louhitaan puhelimessa ilman verkkoa. Ei ulkoisia
riippuvuuksia eikä kielimallia. Vain Kysely käyttää verkkoa: se hakee väitteet julkisesta MCP-palvelusta. Sovellus ei anna äänestyssuositusta.
Kotinäytön nimi on Louhi. Bundle id on `fi.inetor.vaalikone`. Kehittäjätiimi annetaan komennossa (`DEVELOPMENT_TEAM=…`), ei repossa.

| Välilehti | Sisältö |
|---|---|
| Tutki | Lupaus ja äänestys, aihe ajassa, ketkä äänestävät samoin, rivit hajosivat, hallitus ja oppositio |
| Haku | Dokumenttihaku, rajaus puolueen ja tyypin mukaan, lukunäkymä ja lähdelinkki |
| Puolueet | Puolueen dokumentit, 2–3 puolueen vertailu aiheesta |
| Kysely | Kyselyn valinta, väitteet mukana ja palvelimelta (`Kyselylahde`), vertailu puolueiden äänestyksiin. Vastaukset vain puhelimessa (`Vastausvarasto`) |
| Äänestykset | Haku otsikoista tai tunnuksella (HE 113/2025), tulos ja ryhmien äänet |

## Aineisto

Kantaa ei ole gitissä. Luo se täydestä kannasta (`vaalikone.db`):

```bash
scripts/paivita_sovelluskanta.sh
```

Skripti kokoaa kannan, ajaa kattavuustarkastuksen (`vaalikone coverage --online`) ja kopioi kannan sovelluksen
kansioon, josta Xcode ottaa sen mukaan pakettiin. Jos aineistoa puuttuu, kantaa ei kopioida.

Ilman tiedostoa sovellus kääntyy, mutta näyttää vain ilmoituksen "Aineisto puuttuu". Sovellus tarkistaa
kannan `schema_version`-arvon: kun `SCHEMA_VERSION` muuttuu tiedostossa `src/vaalikone/export/app_db.py`,
päivitä myös `Kanta.rakenneversio` ja kyselyt.

Säännöllinen päivitys ja julkaisu: `docs/aineiston-paivitys.md`.

### Sama aineisto palvelimelle

Aina kun sovelluksen aineisto päivittyy, sama aineisto viedään julkiseen MCP-palveluun samalla kertaa:

```bash
VAALIKONE_SSH=kayttaja@palvelin scripts/vie_palvelimelle.sh
.venv/bin/python scripts/palvelimen_aineisto.py vertaa vaalikone-app.db    # vain vertailu, voi ajaa milloin vain
```

Vienti ottaa palvelimen vanhasta kannasta kopion, vie vain kannan (ei koodia eikä sivua), käynnistää kontin
uudelleen ja vertaa lopuksi palvelun aineistoa sovelluksen kantaan. Vertailu palauttaa virheen, jos ne eroavat.

## Rakenne

- `VaalikoneData/`: Swift-paketti, jossa ovat kysely- ja laskentalogiikka ja testit.
- `Vaalikone/`: näkymät.

Haku kokeilee portaat järjestyksessä ja käyttää ensimmäistä, jolla on osumia: (1) yli viiden merkin
sanoista viimeinen kirjain pois ja etuliitehaku, kaikki sanat vaaditaan, (2) sama palvelinpuolen
`search_terms`-katkaisulla, (3) portaan 1 sanoista riittää yksi. Kolmatta ei käytetä laskelmissa. Käytetty
ehto näkyy aina näkymässä.

### Kyselyt

Väitteet ovat tiedostoissa `ios/kyselyt/<tunnus>.json`, samassa muodossa kuin palvelimella. `python scripts/kyselyt_sovellukseen.py`
lisää äänet sovelluskannasta ja kirjoittaa sovelluksen mukana tulevat tiedostot `Resources/`-kansioon. Aja se, kun
väitteet tai kanta muuttuvat (`--check` vain tarkistaa).

- Nosta `version`, kun muutat kyselyä: sovellus käyttää mukana tulevasta, haetusta ja välimuistissa olevasta uusinta.
- Sovellus hakee palvelimelta puoluekyselyn ja kaikki muut, jotka palvelin luettelee (`available`). Kyselyt, joita
  palvelin ei tunne, toimivat mukana tulevina.
- Sama äänestys on kaikissa kyselyissä sanasta sanaan sama väite, koska vastaus on yhteinen.
- Vastaukset ovat tiedostossa `Application Support/Vastaukset/vastaukset.json`. Kansio on suljettu pois varmuuskopiosta.
- Testi `puolueLöytyyOmillaVastauksillaan` vaatii, että puolue on omilla äänillään lähin tai tasatuloksessa.

## Versiot

Numero on muotoa major.minor.patch, ja sen ainoa lähde on `Versio.xcconfig`. Jokainen testiversio saa uuden numeron:

- uusi ominaisuus nostaa keskimmäistä (0.2.0 → 0.3.0), korjaus viimeistä (0.2.0 → 0.2.1)
- 1.0.0 on ensimmäinen App Store -julkaisu
- buildinumero (`CURRENT_PROJECT_VERSION`) kasvaa aina yhdellä eikä nollaudu.

Kirjaa jokainen versio tiedostoon `ios/CHANGELOG.md`. Tietoja-näkymä ja palautelinkki lukevat numeron paketista.

## Testit

```bash
swift test --package-path ios/Vaalikone/VaalikoneData

# Kyselyn haku oikealta palvelimelta (paikallinen kontti: docs/https-mcp.md)
VAALIKONE_PALVELIN=http://127.0.0.1:8004/mcp swift test --package-path ios/Vaalikone/VaalikoneData --filter KyselynPalvelin

# Hakujen kesto oikealla kannalla
VAALIKONE_KANTA=$PWD/vaalikone-app.db swift test --package-path ios/Vaalikone/VaalikoneData --filter NopeusTests
```

Testikanta luodaan ajon aikana `app_db.py`:n skeemasta, joten testit huomaavat rakenteen muutokset.

Kehitysversion voi avata suoraan näkymään: `-valilehti louhi|haku|puolueet|aanestykset|kysely`,
`-louhi aihe|parit|hajonta|rintamat|lupaus`, `-kysely ydinvoima`, `-vertaa SDP,KOK`, `-valilehti kysely -sarja talous -vastaa 12`,
`-palvelin http://localhost:8004/mcp`.
