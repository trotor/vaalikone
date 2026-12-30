package fi.inetor.vaalikone.data

import java.io.File
import java.io.IOException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/**
 * Vastaukset kaikkiin kyselyihin. Sama väite käyttää samaa vastausta, mutta jokaisella kyselyllä on oma tieto
 * siitä, mitkä väitteet siinä on käyty läpi.
 */
@Serializable
data class Vastausmuisti(
    /** Väitteen id → vastaus. */
    val vastaukset: Map<String, Vastaus> = emptyMap(),
    /** Kyselyn id → läpikäytyjen väitteiden id:t. */
    private val kayty: Map<String, Set<String>> = emptyMap(),
) {
    val onTyhja: Boolean get() = vastaukset.isEmpty() && kayty.isEmpty()

    fun vastaa(vastaus: Vastaus, kohta: Kyselykohta, kysely: Puoluekysely) = Vastausmuisti(
        vastaukset + (kohta.id to vastaus), kayty + (kysely.id to (kayty[kysely.id] ?: emptySet()) + kohta.id),
    )

    fun kaytyja(kysely: Puoluekysely): Int = kysely.kohdat.count { onKayty(it, kysely) }

    /** Ensimmäinen väite, jota kyselyssä ei ole käyty läpi, tai väitteiden määrä, kun kaikki on käyty. */
    fun seuraava(kysely: Puoluekysely): Int =
        kysely.kohdat.indexOfFirst { !onKayty(it, kysely) }.let { if (it < 0) kysely.kohdat.size else it }

    /** Vastattiinko väitteeseen jo toisessa kyselyssä, ennen kuin se tuli vastaan tässä. */
    fun tuliMuualta(kohta: Kyselykohta, kysely: Puoluekysely): Boolean =
        (vastaukset[kohta.id] ?: Vastaus.ohitettu) != Vastaus.ohitettu && !onKayty(kohta, kysely)

    /** Kysely alkaa alusta. Vastaus säilyy, jos väite on käyty läpi myös toisessa kyselyssä. */
    fun aloitaAlusta(kysely: Puoluekysely): Vastausmuisti {
        val muut = kayty - kysely.id
        val poistuvat = (kayty[kysely.id] ?: emptySet()).filter { id -> muut.values.none { id in it } }
        return Vastausmuisti(vastaukset - poistuvat.toSet(), muut)
    }

    private fun onKayty(kohta: Kyselykohta, kysely: Puoluekysely) = kayty[kysely.id]?.contains(kohta.id) == true
}

/** Vastaukset puhelimessa. Ne ovat poliittisia mielipiteitä, joten kansio on noBackupFilesDir. */
class Vastausvarasto(private val kansio: File) {
    private val tiedosto = File(kansio, "vastaukset.json")

    /** Tyhjä, jos tiedostoa ei ole tai sitä ei voi tulkita. */
    fun lue(): Vastausmuisti =
        runCatching { Json.decodeFromString<Vastausmuisti>(tiedosto.readText()) }.getOrDefault(Vastausmuisti())

    @Throws(IOException::class)
    fun tallenna(muisti: Vastausmuisti) {
        if (muisti.onTyhja) {
            if (tiedosto.exists() && !tiedosto.delete()) throw IOException("poisto epäonnistui")
            return
        }
        kansio.mkdirs()
        tiedosto.korvaa(Json.encodeToString(muisti).toByteArray())
    }
}

/** Kirjoittaa ensin väliaikaiseen tiedostoon, joten keskeytys ei riko vanhaa. */
internal fun File.korvaa(data: ByteArray) {
    val uusi = File(parentFile, "$name.uusi")
    uusi.writeBytes(data)
    if (!uusi.renameTo(this)) throw IOException("tallennus epäonnistui")
}
