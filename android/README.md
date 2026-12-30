# Louhi Vaalikone, Android

Natiivi Kotlin- ja Compose-sovellus. Näkymät, aineisto ja laskelmat ovat samat kuin iOS:ssä (`ios/Vaalikone/`).

- `data/` on suora vastine Swift-paketille `VaalikoneData`. Muuta aina molempia, myös `Hakusanat` ja `Kanta.RAKENNEVERSIO`.
- `ui/` sisältää näkymät. Tekstit ovat samat kuin iOS:ssä.
- Kanta, kyselyt ja aiheet kopioidaan koonnissa iOS-projektista, joten sovelluskannan on oltava siellä (`scripts/paivita_sovelluskanta.sh`).
- Versio luetaan tiedostosta `ios/Vaalikone/Versio.xcconfig`. Buildinumero on myös versionCode.

## Koonti ja testit

```bash
export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home" ANDROID_HOME=~/Library/Android/sdk
cd android
./gradlew testDebugUnitTest lintDebug
./gradlew connectedDebugAndroidTest          # emulaattori tai puhelin
./gradlew bundleRelease assembleRelease      # vaatii allekirjoitusavaimen
```

Latausavain on repon ulkopuolella: `~/Documents/keystores/vaalikone-upload.jks` ja `vaalikone-keystore.properties`.

Kehitysversion voi avata suoraan näkymään:
`adb shell am start -n fi.inetor.vaalikone/.PaaAktiviteetti --es avaa parit`. Valinnat: `valilehti`, `avaa`, `kysely`, `puolue`,
`aihe`, `vertaa SDP,KOK`, `sarja talous`, `vastaa 12`.

## Sama tulos kuin iOS:ssä

Vertailuajo kirjoittaa kaikki haut ja laskelmat tekstitiedostoon. Tiedostojen on oltava samat:

```bash
VAALIKONE_KANTA=$PWD/ios/Vaalikone/Vaalikone/vaalikone-app.db VAALIKONE_VERTAILU=/tmp/ios.txt \
  swift test --package-path ios/Vaalikone/VaalikoneData --filter Vertailuajo
(cd android && VAALIKONE_VERTAILU=/tmp/android.txt ./gradlew testDebugUnitTest)
cmp /tmp/ios.txt /tmp/android.txt
```

Aja vertailu myös laitteella (`LaiteTestit.vertailuajo`), koska Androidin säännölliset lausekkeet toimivat eri tavalla kuin JVM:n.
