package fi.inetor.vaalikone.data

import java.net.URI
import kotlin.math.max
import kotlin.math.roundToInt
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
enum class Vastaus { samaa, eri, ohitettu }

/**
 * Kyselyn väite ja äänestys, johon sitä verrataan. Äänet tulevat kyselyn mukana, jotta uusi kysely toimii,
 * vaikka sovelluksen oma aineisto olisi vanhempi.
 */
@Serializable
data class Kyselykohta(
    @SerialName("number") val numero: Int,
    @SerialName("topic") val aihe: String,
    @SerialName("statement") val teksti: String,
    @SerialName("voting_id") val aanestystunnus: String,
    /** Kumpi ääni tarkoitti samaa mieltä väitteen kanssa. */
    @SerialName("agree_side") val samaaMielta: Aani,
    @SerialName("explanation") val selitys: String,
    @SerialName("voted_on") val paiva: String? = null,
    @SerialName("document_ref") val asiakirja: String? = null,
    @SerialName("url") val osoite: String? = null,
    /** Puolueen ryhmien äänet yhteensä. */
    @SerialName("votes") val aanet: Map<String, Aanimaarat>,
) {
    enum class Aani { jaa, ei }

    /** Sama väite eri kyselyissä on sama kohta. Jos sanamuoto tai puoli muuttuu, vanha vastaus ei enää päde. */
    val id: String get() = "$aanestystunnus|${samaaMielta.name}|$teksti"

    /** Osoite tulee verkosta: vain eduskunnan sivut kelpaavat linkiksi. */
    val lahde: String?
        get() = osoite?.takeIf {
            val uri = runCatching { URI(it) }.getOrNull()
            uri?.scheme == "https" && uri.host == "www.eduskunta.fi" && uri.userInfo == null
        }

    /** Osuus puolueen jaa- ja ei-äänistä, jotka olivat vastauksen kannalla; null: ohitettu tai ei ääniä. */
    fun yhteensopivuus(puolue: String, vastaus: Vastaus): Double? {
        val a = aanet[puolue]
        if (vastaus == Vastaus.ohitettu || a == null || a.jaa + a.ei <= 0) return null
        val jaa = a.jaa.toDouble() / (a.jaa + a.ei)
        return if ((samaaMielta == Aani.jaa) == (vastaus == Vastaus.samaa)) jaa else 1 - jaa
    }
}

@Serializable
data class Puoluekysely(
    @SerialName("schema_version") val rakenne: Int,
    val id: String,
    @SerialName("version") val versio: Int,
    @SerialName("title") val nimi: String,
    @SerialName("description") val kuvaus: String? = null,
    @SerialName("status") val tila: String,
    @SerialName("updated_at") val paivitetty: String,
    @SerialName("questions") val kohdat: List<Kyselykohta>,
) {
    init {
        require(rakenne == 1) { "tuntematon rakenne" }
        require(kohdat.size >= Kysely.VAHINTAAN && kohdat.distinctBy { it.numero }.size == kohdat.size &&
            kohdat.distinctBy { it.id }.size == kohdat.size &&
            kohdat.all { k -> k.aanet.values.all { minOf(it.jaa, it.ei, minOf(it.tyhja, it.poissa)) >= 0 } }) { "virheelliset väitteet" }
    }

    val luonnos: Boolean get() = tila != "published"

    /** Arvio vastausajasta: noin 12 sekuntia väitettä kohti. */
    val minuutteja: Int get() = max(1, (kohdat.size / 5.0).roundToInt())

    /** Vuodet, joilta kyselyn äänestykset ovat, esim. "vuosilta 2020–2025". */
    val vuosilta: String?
        get() {
            val vuodet = kohdat.mapNotNull { it.paiva?.take(4) }
            val alku = vuodet.minOrNull() ?: return null
            val loppu = vuodet.max()
            return if (alku == loppu) "vuodelta $alku" else "vuosilta $alku–$loppu"
        }
}

/** Osuus on keskiarvo välillä 0–1, vaitteita ne väitteet, joissa puolueella oli ääniä. */
data class Kyselytulos(val puolue: String, val osuus: Double, val vaitteita: Int)

object Kysely {
    val puolueet = listOf("KOK", "PS", "RKP", "KD", "SDP", "KESK", "VIHR", "VAS", "LIIK")
    const val VAHINTAAN = 8
    /** Tätä pienempi ero ei erota puolueita toisistaan. */
    const val PIENI_ERO = 0.05

    /** Lähin puolue ensin; null, jos vastauksia on alle kahdeksan. */
    fun tulokset(kohdat: List<Kyselykohta>, vastaukset: Map<String, Vastaus>): List<Kyselytulos>? {
        if (vastattuja(kohdat, vastaukset) < VAHINTAAN) return null
        return puolueet.mapNotNull { puolue ->
            val arvot = kohdat.mapNotNull { it.yhteensopivuus(puolue, vastaukset[it.id] ?: Vastaus.ohitettu) }
            if (arvot.isEmpty()) null else Kyselytulos(puolue, arvot.sum() / arvot.size, arvot.size)
        }.sortedWith(compareByDescending<Kyselytulos> { it.osuus }.thenBy { it.puolue })
    }

    /** Vastaukset tämän kyselyn väitteisiin. Vastauksissa voi olla muidenkin kyselyjen väitteitä. */
    fun vastattuja(kohdat: List<Kyselykohta>, vastaukset: Map<String, Vastaus>): Int =
        kohdat.count { (vastaukset[it.id] ?: Vastaus.ohitettu) != Vastaus.ohitettu }

    /** Puolueet, joiden ero lähimpään on alle viisi prosenttiyksikköä (lähin itse mukana). */
    fun lahimmat(tulokset: List<Kyselytulos>): List<Kyselytulos> {
        val paras = tulokset.firstOrNull() ?: return emptyList()
        return tulokset.filter { paras.osuus - it.osuus < PIENI_ERO }
    }
}
