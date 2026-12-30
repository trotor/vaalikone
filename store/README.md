# Julkaisu kauppoihin

Sama versio ja samat tekstit App Storeen ja Google Playhin.

| Tiedosto | Sisältö |
|---|---|
| `kauppatiedot.json` | nimi, kuvaukset, avainsanat ja luokat |
| `arvostelu-en.txt` | muistiinpanot Applen arvostelijalle |
| `raw/`, `frames.json` | raakakuvat ja kehysten asetukset, tulos `kuvat/` (ei gitissä) |
| `play/` | Playn kuvake ja esittelykuva |
| `site/` | tuki- ja tietosuojasivu, osoite `https://inetor.fi/vaalikone/` |
| `asc.js`, `play.py` | täyttävät kauppojen luonnokset, eivät lähetä arvosteluun |

```bash
node ~/.claude/skills/app-store-release/scripts/store-frames/render.mjs --config store/frames.json
node store/asc.js                 # näytä, sitten --kirjoita
python3 store/play.py             # tarkista, sitten --kirjoita
```

## Ehdotetut ilmoitukset

Julkaisija vahvistaa nämä. Niitä ei ole vielä tehty kummassakaan kaupassa.

- **App Privacy ja Data safety: tietoja ei kerätä.** Vastaukset ja haut jäävät puhelimeen. Ainoa verkkopyyntö hakee kyselyjen väitteet,
  eikä siinä ole tunnistetta. Palvelin käyttää IP-osoitetta hetkellisesti eikä tallenna sitä onnistuneista pyynnöistä. Epäonnistuneesta TLS-yhteydestä osoite voi jäädä virhelokiin (todettu 30.12.2026). Android-paketin ainoa pyydetty lupa on INTERNET.
- **Ikäraja: kaikki kohdat "ei".** Poikkeus harkittavaksi: aineistossa on poliittista tekstiä esimerkiksi päihteistä, aseista, sodasta ja
  väkivallasta. Totuudenmukainen vastaus on harvoin tai lievästi kohtiin päihteet, aseet ja realistinen väkivalta (viittauksia tekstissä).
- **Sisältöoikeudet: sisältää kolmannen osapuolen sisältöä.** Vastaus vahvistaa samalla, että julkaisijalla on oikeus näyttää se. Eduskunnan
  data on avointa. Puolueiden ohjelmat näytetään kokonaisina, ja niiden käyttöoikeutta ei ole selvitetty puolue kerrallaan.
- **Play:** ei mainoksia, ei mainostunnusta, ei viranomaisen sovellus, ei talous- eikä terveysominaisuuksia, kaikki käytettävissä ilman
  kirjautumista, kohderyhmä 18+, luokka Books & Reference. Ei uutissovellus.

## Loki

### 1.0.0 (9), valmisteltu 29.12.2026

- iOS: ladattu TestFlightiin ja liitetty App Store Connectin luonnokseen. Tekstit, 6 kuvaa, hinta (ilmainen) ja maat (kaikki paitsi Manner-Kiina) täytetty. Sovellus 6852781798, versio 7d3fa8f1-807a-4be7-a3ef-8715ee06b82b.
- Android: allekirjoitettu paketti tehty (latausvarmenteen SHA-256 19d3c7e515a1340b57af6884ee4b04e652467c034b89c0677c08581555000c83). `play.py --kirjoita` on vielä kokeilematta. Sovellusta ei ole vielä luotu Play Consoleen.
- Ei lähetetty arvosteluun. Kyselyt ovat luonnoksia, ja `store/site/` on viemättä palvelimelle.
