package fi.inetor.vaalikone

import android.app.Application
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import fi.inetor.vaalikone.data.Kanta
import fi.inetor.vaalikone.ui.Juuri
import java.io.File
import java.io.IOException

class VaalikoneSovellus : Application() {
    private var kanta: Kanta? = null

    /**
     * SQLite ei voi lukea kantaa suoraan asennuspaketista, joten se kopioidaan kerran jokaisen asennuksen ja
     * päivityksen jälkeen. Kutsutaan taustasäikeestä.
     */
    @Synchronized
    fun avaaKanta(): Kanta = kanta ?: run {
        val tiedot = packageManager.getPackageInfo(packageName, 0)
        val kansio = File(noBackupFilesDir, "aineisto").apply { mkdirs() }
        val kohde = File(kansio, "${tiedot.lastUpdateTime}.db")
        if (!kohde.exists()) {
            kansio.listFiles()?.forEach { it.delete() }
            val uusi = File(kansio, "uusi")
            assets.open("vaalikone-app.db").use { lahde -> uusi.outputStream().use { lahde.copyTo(it, 1 shl 16) } }
            if (!uusi.renameTo(kohde)) throw IOException("Aineiston kopiointi epäonnistui.")
        }
        Kanta(kohde.path).also { kanta = it }
    }
}

class PaaAktiviteetti : ComponentActivity() {
    private val malli: SovellusMalli by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null) malli.kaynnista(Kaynnistys(intent))
        setContent { Juuri(malli) }
    }
}
