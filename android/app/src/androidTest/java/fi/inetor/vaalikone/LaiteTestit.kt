package fi.inetor.vaalikone

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import fi.inetor.vaalikone.data.*
import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

/** Paketin oma kanta avautuu laitteella ja antaa samat tulokset kuin JVM ja iOS. */
@RunWith(AndroidJUnit4::class)
class LaiteTestit {
    private val sovellus = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as VaalikoneSovellus
    private fun lue(nimi: String) = sovellus.assets.open(nimi).use { it.readBytes().decodeToString() }

    /** Tiedosto haetaan komennolla adb pull, ja sitä verrataan iOS:n tiedostoon. Ohje: android/README.md. */
    @Test fun vertailuajo() {
        val kyselyt = sovellus.assets.list("")!!.filter { it.endsWith(".json") && it != "aiheet.json" }.map(::lue)
        assertEquals(8, kyselyt.size)
        val lahde = Kyselylahde(kyselyt, File(sovellus.cacheDir, "testi")) { error("ei verkkoa") }
        val rivit = Vertailuajo.rivit(sovellus.avaaKanta(), Aihelista.lue(lue("aiheet.json")), lahde.paikalliset().map { it.kysely })
        assertTrue(rivit.size > 1000)
        File(sovellus.getExternalFilesDir(null), "vertailu.txt").writeText(rivit.joinToString("\n") + "\n")
    }

    @Test fun vastauksetEivatMeneVarmuuskopioon() {
        val tiedot = sovellus.packageManager.getApplicationInfo(sovellus.packageName, 0)
        assertEquals(0, tiedot.flags and android.content.pm.ApplicationInfo.FLAG_ALLOW_BACKUP)
    }
}
