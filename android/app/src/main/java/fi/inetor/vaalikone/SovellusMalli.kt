package fi.inetor.vaalikone

import android.app.Application
import android.os.Bundle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateList
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import fi.inetor.vaalikone.data.*
import fi.inetor.vaalikone.ui.Kohde
import fi.inetor.vaalikone.ui.Valilehti
import java.io.File
import java.io.IOException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Avattu näkymä. Tunnus erottaa saman kohteen kaksi avausta. */
@Serializable
data class Merkinta(val id: Int, val kohde: Kohde)

data class Aineisto(val kanta: Kanta, val aiheet: List<Aihe>)

class SovellusMalli(sovellus: Application, tila: SavedStateHandle) : AndroidViewModel(sovellus) {
    var aineisto by mutableStateOf<Result<Aineisto>?>(null)
        private set
    var kaynnistys = Kaynnistys(null)
        private set

    // Navigointi: jokaisella välilehdellä on oma pino

    @Serializable
    private data class Navigointi(val valilehti: Valilehti, val pinot: Map<Valilehti, List<Merkinta>>)

    var valilehti by mutableStateOf(Valilehti.tutki)
    private val pinot = Valilehti.entries.associateWith { mutableStateListOf<Merkinta>() }
    private var seuraavaId = 0

    /** Näkymän viimeksi lataama tulos, jotta takaisin palatessa lista on heti samassa kohdassa. */
    private val sivumuistit = HashMap<String, MutableMap<String, Any>>()
    var poistuneet: (String) -> Unit = {}

    fun pino(valilehti: Valilehti = this.valilehti): SnapshotStateList<Merkinta> = pinot.getValue(valilehti)
    fun sivumuisti(avain: String) = sivumuistit.getOrPut(avain) { HashMap() }

    fun avaa(kohde: Kohde) { pino().add(Merkinta(seuraavaId++, kohde)) }

    fun takaisin() {
        val poistettu = pino().removeAt(pino().lastIndex)
        unohda(poistettu)
    }

    fun valitse(uusi: Valilehti) {
        if (uusi == valilehti) while (pino().isNotEmpty()) takaisin() else valilehti = uusi
    }

    private fun unohda(merkinta: Merkinta) {
        sivumuistit.remove(merkinta.id.toString())
        poistuneet(merkinta.id.toString())
    }

    // Kyselyt. Vastaukset tallennetaan vain puhelimeen.

    private lateinit var lahde: Kyselylahde
    private val varasto = Vastausvarasto(File(sovellus.noBackupFilesDir, "vastaukset"))
    var sarjat by mutableStateOf<List<Kyselysarja>>(emptyList())
        private set
    var muisti by mutableStateOf(Vastausmuisti())
        private set
    var tallennusvirhe by mutableStateOf(false)
        private set
    /** Avattu kysely ei vaihdu kesken vastaamisen, vaikka palvelimelta tulisi uusi versio. */
    private var avattu: Kyselysarja? = null

    init {
        tila.get<Bundle>(NAVIGOINTI)?.getString(NAVIGOINTI)?.let { teksti ->
            runCatching { Json.decodeFromString<Navigointi>(teksti) }.onSuccess { n ->
                valilehti = n.valilehti
                n.pinot.forEach { (v, pino) -> pino(v).addAll(pino) }
                seuraavaId = (n.pinot.values.flatten().maxOfOrNull { it.id } ?: -1) + 1
            }
        }
        tila.setSavedStateProvider(NAVIGOINTI) {
            Bundle().apply { putString(NAVIGOINTI, Json.encodeToString(Navigointi(valilehti, pinot.mapValues { it.value.toList() }))) }
        }
        viewModelScope.launch {
            val ladattu = withContext(Dispatchers.IO) {
                runCatching {
                    val assets = sovellus.assets
                    fun lue(nimi: String) = assets.open(nimi).use { it.readBytes().decodeToString() }
                    val kyselyt = assets.list("")!!.filter { it.endsWith(".json") && it != "aiheet.json" }.map(::lue)
                    lahde = Kyselylahde(kyselyt, File(sovellus.cacheDir, "kyselyt"))
                    val aineisto = Aineisto((sovellus as VaalikoneSovellus).avaaKanta(), Aihelista.lue(lue("aiheet.json")))
                    Triple(aineisto, lahde.paikalliset(), varasto.lue())
                }
            }
            ladattu.onSuccess { (_, paikalliset, vastaukset) ->
                sarjat = paikalliset
                muisti = vastaukset
                kokeile()
            }
            aineisto = ladattu.map { it.first }
        }
    }

    fun kaynnista(kaynnistys: Kaynnistys) {
        this.kaynnistys = kaynnistys
        kaynnistys.arvo("valilehti")?.let { nimi -> Valilehti.entries.find { it.name == nimi }?.let { valilehti = it } }
        kaynnistys.arvo("avaa")?.let { nimi -> Kohde.kokeiluun(nimi)?.let(::avaa) }
    }

    /** `--es sarja talous --es vastaa 12` vastaa 12 ensimmäiseen väitteeseen "samaa mieltä" tallentamatta. */
    private fun kokeile() {
        val sarja = sarjat.find { it.id == kaynnistys.arvo("sarja") } ?: return
        val maara = kaynnistys.arvo("vastaa")?.toIntOrNull() ?: 0
        for (kohta in sarja.kysely.kohdat.take(maara)) muisti = muisti.vastaa(Vastaus.samaa, kohta, sarja.kysely)
        valilehti = Valilehti.kysely
        avaa(Kohde.Kyselysivu(sarja.id))
    }

    suspend fun paivitaKyselyt() { if (aineisto?.isSuccess == true) sarjat = lahde.hae() }

    fun avaaKysely(sarja: Kyselysarja) {
        avattu = sarja
        avaa(Kohde.Kyselysivu(sarja.id))
    }

    fun avattu(id: String): Kyselysarja? = avattu?.takeIf { it.id == id } ?: sarjat.find { it.id == id }?.also { avattu = it }

    fun vastaa(vastaus: Vastaus, kohta: Kyselykohta, kysely: Puoluekysely) = tallenna(muisti.vastaa(vastaus, kohta, kysely))
    fun aloitaAlusta(kysely: Puoluekysely) = tallenna(muisti.aloitaAlusta(kysely))
    fun poistaVastaukset() = tallenna(Vastausmuisti())

    private fun tallenna(uusi: Vastausmuisti) {
        muisti = uusi
        tallennusvirhe = try {
            varasto.tallenna(uusi)
            false
        } catch (_: IOException) {
            true
        }
    }

    private companion object {
        const val NAVIGOINTI = "navigointi"
    }
}
