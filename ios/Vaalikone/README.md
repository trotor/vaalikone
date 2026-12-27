# Vaalikone (kokeilu), iOS

Natiivi SwiftUI-sovellus, jolla vaalikoneen aineistoa louhitaan puhelimessa ilman verkkoa. Ei ulkoisia
riippuvuuksia, kielimallia eikä palvelinta. Sovellus ei anna äänestyssuositusta. Nimi ja bundle id
(`fi.inetor.vaalikone.kokeilu`) ovat väliaikaisia.

| Välilehti | Sisältö |
|---|---|
| Louhi | Aihe ajassa, ketkä äänestävät samoin, rivit hajosivat |
| Haku | Dokumenttihaku, rajaus puolueen ja tyypin mukaan, lukunäkymä ja lähdelinkki |
| Puolueet | Puolueen dokumentit, 2–3 puolueen vertailu aiheesta |
| Kysely | Luonnos: 20 väitettä, vertailu puolueiden äänestyksiin. Vastauksia ei tallenneta |
| Äänestykset | Haku otsikoista tai tunnuksella (HE 113/2025), tulos ja ryhmien äänet |

## Aineisto

Kantaa ei ole gitissä. Luo se repon juuressa täydestä kannasta (`vaalikone.db`) ja kopioi sovelluksen
kansioon, josta Xcode ottaa sen mukaan pakettiin:

```bash
vaalikone export app --out vaalikone-app.db
cp vaalikone-app.db ios/Vaalikone/Vaalikone/
```

Ilman tiedostoa sovellus kääntyy, mutta näyttää vain ilmoituksen "Aineisto puuttuu". Sovellus tarkistaa
kannan `schema_version`-arvon: kun `SCHEMA_VERSION` muuttuu tiedostossa `src/vaalikone/export/app_db.py`,
päivitä myös `Kanta.rakenneversio` ja kyselyt.

## Rakenne

- `VaalikoneData/`: Swift-paketti, jossa ovat kysely- ja laskentalogiikka ja testit.
- `Vaalikone/`: näkymät.

Haku kokeilee portaat järjestyksessä ja käyttää ensimmäistä, jolla on osumia: (1) yli viiden merkin
sanoista viimeinen kirjain pois ja etuliitehaku, kaikki sanat vaaditaan, (2) sama palvelinpuolen
`search_terms`-katkaisulla, (3) portaan 1 sanoista riittää yksi. Kolmatta ei käytetä laskelmissa. Käytetty
ehto näkyy aina näkymässä.

## Testit

```bash
swift test --package-path ios/Vaalikone/VaalikoneData

# Kyselyn äänestykset ja tarkistusluvut oikealla kannalla
VAALIKONE_KANTA=$PWD/vaalikone-app.db swift test --package-path ios/Vaalikone/VaalikoneData --filter KyselynAineisto

# Hakujen kesto oikealla kannalla
VAALIKONE_KANTA=$PWD/vaalikone-app.db swift test --package-path ios/Vaalikone/VaalikoneData --filter NopeusTests
```

Testikanta luodaan ajon aikana `app_db.py`:n skeemasta, joten testit huomaavat rakenteen muutokset.

Kehitysversion voi avata suoraan näkymään: `-valilehti louhi|haku|puolueet|aanestykset|kysely`,
`-louhi aihe|parit|hajonta`, `-kysely ydinvoima`, `-vertaa SDP,KOK`, `-valilehti kysely -vastaa 20`.
