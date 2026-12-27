# Aineiston säännöllinen päivitys

Aja repon juuressa. Ollaman pitää olla käynnissä (merkityshaku). Kesto on noin 2–4 minuuttia.

```bash
.venv/bin/vaalikone update
```

Komento tekee järjestyksessä:

1. varmuuskopio kannasta (`../vaalikone-varmuus/`)
2. uudet äänestykset, ryhmäpuheenvuorot sekä `config/sources.yaml`:n uudet ohjelmat ja budjetit
3. uusien ohjelmien etsintä puolueiden sivuilta, Pohtivasta ja eduskunnan aloitteista (`config/ohjelmahaku.yaml`)
4. sovelluskannan koonti, kattavuustarkastus ja testit
5. yhteenveto, joka jää myös kansioon `tmp/paivitykset/`

Haut ajetaan työkopioon. Jos haku epäonnistuu, määrät pienenevät, kattavuudessa on puute tai testi ei
mene läpi, komento pysähtyy ja vanha aineisto jää voimaan. Jos uutta ei ole, se sanoo niin eikä uutta
versiota tarvita. Varmuuskopiot (noin 0,5 Gt) poistetaan käsin. Palautus: kopioi varmuuskopio
`vaalikone.db`:n paikalle ja aja `scripts/paivita_sovelluskanta.sh`.

Jos määrän kuuluu pienentyä, esimerkiksi lajin korjauksen jälkeen, aja `vaalikone update --allow-decrease`.

## Ohjelmaehdokkaat

Yhteenveto listaa osoitteet, joita ei ole ennen nähty. Laji ja vuosi ovat arvauksia. Avaa jokainen ja tarkista
puolue, laji, vuosi ja se, onko teksti koko ohjelma eikä uutinen, luonnos tai käännös.

- **Kuuluu aineistoon:** lisää rivi tiedostoon `config/sources.yaml` (budjetille `year` ja `budget_year`). Jos se on
  eduskuntavaaliohjelma tai vaihtoehtobudjetti, päivitä myös `config/kattavuus.yaml`: `odotus: mukana` ja
  `asiakirja`. Aja `vaalikone update` uudelleen.
- **Ei kuulu:** `vaalikone update --seen OSOITE`. Ehdokas näkyy yhteenvedossa, kunnes se on käsitelty.

Keskustan sivusto torjuu automaattisen haun, joten tarkista se käsin.

## Julkaisu, kun aineisto vaihtui

Sovellus ja palvelin saavat aina saman kannan samalla kertaa.

1. Nosta `ios/Vaalikone/Versio.xcconfig`: patch-numero ja buildinumero yhdellä. Kirjaa muutokset
   tiedostoon `ios/CHANGELOG.md`.
2. Tee commit, arkistoi ja lähetä TestFlightiin:

   ```bash
   cd ios/Vaalikone
   xcodebuild -scheme Vaalikone -configuration Release -destination 'generic/platform=iOS' \
     -archivePath build/Vaalikone.xcarchive DEVELOPMENT_TEAM=… archive
   xcodebuild -exportArchive -archivePath build/Vaalikone.xcarchive \
     -exportOptionsPlist OMA.plist -exportPath build/vienti
   xcrun altool --upload-app --type ios -f build/vienti/Vaalikone.ipa --apiKey … --apiIssuer …
   ```

3. Vie sama kanta palvelimelle. Skripti ottaa vanhasta kopion ja vertaa lopuksi palvelinta sovellukseen:

   ```bash
   VAALIKONE_SSH=kayttaja@palvelin scripts/vie_palvelimelle.sh
   ```

Tunnukset, tiimi ja palvelimen osoite annetaan komennossa tai ympäristömuuttujina, ei repossa.
