package fi.inetor.vaalikone

import android.content.Intent

/**
 * Käynnistysvalinnat emulaattorikokeiluun, samat kuin iOS:ssä. Vain kehitysversiossa:
 * adb shell am start -n fi.inetor.vaalikone/.PaaAktiviteetti --es valilehti haku --es kysely ydinvoima
 */
class Kaynnistys(private val intent: Intent?) {
    fun arvo(nimi: String): String? = if (BuildConfig.DEBUG) intent?.getStringExtra(nimi) else null
}
