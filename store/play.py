#!/usr/bin/env python3
"""Lataa Google Playhin paketin, kauppatekstit ja kuvat yhtenä muutoksena.

    python3 store/play.py              tarkistaa tiedostot (ei verkkoa)
    python3 store/play.py --kirjoita   luo luonnokset sisäiseen testiin ja tuotantoon

Tuotantojulkaisu jää luonnokseksi: sen lähettää julkaisija Play Consolesta, kun App content -ilmoitukset on tehty.
Avain: HEARTH_PLAY_JSON tiedostossa ~/code/googleplay.env, sitä ei koskaan tulosteta.
"""

import json
import re
import sys
from pathlib import Path

JUURI = Path(__file__).resolve().parent.parent
PAKETTI, KIELI = "fi.inetor.vaalikone", "fi-FI"
AAB = JUURI / "android/app/build/outputs/bundle/release/app-release.aab"
KUVAT = {
    "icon": [JUURI / "store/play/kuvake-512.png"],
    "featureGraphic": [JUURI / "store/play/esittelykuva-1024x500.png"],
    "phoneScreenshots": sorted((JUURI / "store/kuvat/fi/android-phone").glob("*.png")),
}


def main() -> None:
    t = json.loads((JUURI / "store/kauppatiedot.json").read_text())
    versio = (JUURI / "ios/Vaalikone/Versio.xcconfig").read_text()
    numero = re.search(r"MARKETING_VERSION = (\S+)", versio)[1]
    koodi = re.search(r"CURRENT_PROJECT_VERSION = (\d+)", versio)[1]
    teksti = {"language": KIELI, "title": t["nimi"], "shortDescription": t["lyhytKuvaus"], "fullDescription": "\n".join(t["kuvaus"])}
    for kentta, raja in (("title", 30), ("shortDescription", 80), ("fullDescription", 4000)):
        if len(teksti[kentta]) > raja:
            sys.exit(f"{kentta}: {len(teksti[kentta])} merkkiä, raja {raja}")
    tieto = json.loads((JUURI / "android/app/build/outputs/apk/release/output-metadata.json").read_text())["elements"][0]
    if (tieto["versionName"], str(tieto["versionCode"])) != (numero, koodi):
        sys.exit(f"Paketti on {tieto['versionName']} ({tieto['versionCode']}), pitäisi olla {numero} ({koodi}). Rakenna uudelleen.")
    puuttuvat = [str(p) for p in [AAB, *sum(KUVAT.values(), [])] if not p.exists()]
    if puuttuvat or len(KUVAT["phoneScreenshots"]) < 2:
        sys.exit(f"Puuttuu: {puuttuvat or 'kauppakuvat'}")
    print(f"{PAKETTI} {numero} ({koodi}), {AAB.stat().st_size // 2**20} Mt, {len(KUVAT['phoneScreenshots'])} kuvaa: tiedostot kunnossa")
    if "--kirjoita" not in sys.argv:
        return

    from google.oauth2 import service_account
    from googleapiclient.discovery import build
    from googleapiclient.http import MediaFileUpload

    avain = re.search(r"HEARTH_PLAY_JSON=[\"']?([^\"'\n]+)", (Path.home() / "code/googleplay.env").read_text())[1]
    tunnus = service_account.Credentials.from_service_account_file(
        Path(avain.replace("$HOME", str(Path.home()))).expanduser(), scopes=["https://www.googleapis.com/auth/androidpublisher"])
    muokkaus = build("androidpublisher", "v3", credentials=tunnus, cache_discovery=False).edits()
    kohde = {"packageName": PAKETTI, "editId": muokkaus.insert(packageName=PAKETTI, body={}).execute()["id"]}
    try:
        muokkaus.details().patch(**kohde, body={"defaultLanguage": KIELI, "contactEmail": "tero@inetor.fi", "contactWebsite": t["tukisivu"]}).execute()
        muokkaus.listings().update(**kohde, language=KIELI, body=teksti).execute()
        for tyyppi, tiedostot in KUVAT.items():
            muokkaus.images().deleteall(**kohde, language=KIELI, imageType=tyyppi).execute()
            for p in tiedostot:
                muokkaus.images().upload(**kohde, language=KIELI, imageType=tyyppi, media_body=MediaFileUpload(str(p), "image/png")).execute()
        muokkaus.bundles().upload(**kohde, media_body=MediaFileUpload(str(AAB), "application/octet-stream", resumable=True)).execute()
        julkaisu = {"name": numero, "versionCodes": [koodi], "releaseNotes": [{"language": KIELI, "text": t["julkaisutiedot"]}]}
        # Ennen ensimmäistä julkaisua Play hyväksyy vain luonnoksia
        for raita in ("internal", "production"):
            muokkaus.tracks().update(**kohde, track=raita, body={"track": raita, "releases": [{**julkaisu, "status": "draft"}]}).execute()
        muokkaus.commit(**kohde).execute()
    except Exception:
        muokkaus.delete(**kohde).execute()
        raise
    print("Playssa on nyt tekstit, kuvat ja paketti luonnoksina (sisäinen testi ja tuotanto).")


if __name__ == "__main__":
    main()
