package fi.inetor.vaalikone.data

import java.text.Normalizer
import kotlinx.serialization.Serializable

/** Yksi tapa hakea: sanojen alut ja se, vaaditaanko kaikki. */
@Serializable
data class Hakuehto(val termit: List<String>, val kaikki: Boolean) {
    /** Näytetään käyttäjälle, esim. "ydinvoim* ja verotu*". */
    val kuvaus: String get() = termit.joinToString(if (kaikki) " ja " else " tai ") { "$it*" }

    /** Jokainen sana on lainausmerkeissä, joten käyttäjän syöte ei voi olla FTS5:n syntaksia. */
    val fts: String get() = termit.joinToString(if (kaikki) " AND " else " OR ") { "\"${it.replace("\"", "\"\"")}\"*" }
}

/** Sama katkaisu kuin iOS:n Hakusanat.swift ja palvelimen `hybrid_search.py:search_terms`: muuta kaikki yhdessä. */
object Hakusanat {
    private val yleissanat = """
        mitä mikä mitkä miten millä missä mistä mihin milloin miksi kuka ketkä kenen kuinka
        onko ovatko oliko olisiko voiko pitäisikö onks ole ovat oli olla olisi on ei eivät
        ja tai sekä että kun jos niin kuin myös vain sen se ne nämä tämä tuo siitä siihen sitä
        mutta eli joka jotka jota jonka mitään kaikki eri esim noin paljon hyvin voi voisi
        pitäisi tulee tulisi sanoo sanovat sanotaan sanoneet kertoo kerro vertaa vertaile
        kanta kantaa kannat suhtautuu suhtautuvat ajattelee ajattelevat haluaa haluavat
        asiasta asiaan osalta liittyen mukaan koskien suhteen kohtaan
        puolue puolueet puolueen puolueiden puolueita puolueilla
    """.split(Regex("\\s+")).filter { it.isNotEmpty() }.toSet()

    private const val ENINTAAN = 8

    /**
     * Hakutavat tarkimmasta väljimpään; käytetään ensimmäistä, jolla on osumia. Pelkkä vartalo on usein
     * liian väljä ("perintövero" → "perintö"), joten ensin kokeillaan sanaa ilman viimeistä kirjainta.
     * `myosJokin` lisää haun, jolle riittää yksikin sana; laskelmissa sitä ei käytetä.
     */
    fun portaat(kysely: String, myosJokin: Boolean): List<Hakuehto> {
        val sanat = kokonaiset(kysely)
        if (sanat.isEmpty()) return emptyList()
        val tarkat = eriSanat(sanat.map { if (onLyhyt(it)) it else it.dropLast(1) })
        return buildList {
            add(Hakuehto(tarkat, true))
            add(Hakuehto(eriSanat(sanat.map(::katkaise)), true))
            if (myosJokin && tarkat.size > 1) add(Hakuehto(tarkat, false))
        }
    }

    fun vartalot(kysely: String): List<String> = eriSanat(kokonaiset(kysely).map(::katkaise))

    /** Pienaakkosin, ilman yleissanoja. Kaksikirjaimiset lyhenteet (EU, PS) pidetään vain isoilla kirjoitettuina. */
    private fun kokonaiset(kysely: String): List<String> = sanat(kysely).mapNotNull { alue ->
        val raaka = kysely.substring(alue)
        val pieni = nfc(raaka.lowercase())
        when {
            pieni.length < 3 && !(pieni.length == 2 && onIsoilla(raaka)) -> null
            pieni in yleissanat -> null
            else -> pieni
        }
    }

    private fun eriSanat(sanat: List<String>) = sanat.distinct().take(ENINTAAN)
    private fun onLyhyt(sana: String) = sana.length <= 5 || sana.all { onNumero(it.code) }
    private fun katkaise(sana: String) = if (onLyhyt(sana)) sana else sana.take(maxOf(5, sana.length - 4))
    private fun onIsoilla(sana: String) = sana == sana.uppercase() && sana != sana.lowercase()

    private fun onNumero(c: Int) = when (Character.getType(c).toByte()) {
        Character.DECIMAL_DIGIT_NUMBER, Character.LETTER_NUMBER, Character.OTHER_NUMBER -> true
        else -> false
    }

    private fun onLiite(c: Int) = when (Character.getType(c).toByte()) {
        Character.NON_SPACING_MARK, Character.COMBINING_SPACING_MARK, Character.ENCLOSING_MARK -> true
        else -> false
    }

    /** Sanojen paikat. Alaviiva erottaa sanat kuten FTS5:n unicode61. */
    fun sanat(teksti: String): List<IntRange> {
        val tulos = ArrayList<IntRange>()
        var alku = -1
        var i = 0
        while (i < teksti.length) {
            val c = teksti.codePointAt(i)
            if (Character.isLetter(c) || onNumero(c)) {
                if (alku < 0) alku = i
            } else if (alku >= 0 && !onLiite(c)) {
                tulos += alku until i
                alku = -1
            }
            i += Character.charCount(c)
        }
        if (alku >= 0) tulos += alku until teksti.length
        return tulos
    }

    /** Kohdat, joissa sana alkaa jollakin hakusanalla (sama ehto kuin FTS5:n etuliitehaussa). */
    fun osumat(teksti: String, termit: List<String>): List<IntRange> {
        // Usean sanan termi on fraasi: sanat peräkkäin, viimeisestä riittää alku
        val fraasit = termit.map { t -> t.split(" ").filter { it.isNotEmpty() } }.filter { it.isNotEmpty() }
        if (fraasit.isEmpty()) return emptyList()
        val alueet = sanat(teksti)
        val sanat = alueet.map { nfc(teksti.substring(it).lowercase()) }
        return alueet.indices.mapNotNull { i ->
            fraasit.filter { f ->
                i + f.size <= sanat.size && sanat[i + f.size - 1].startsWith(f.last())
                    && (0 until f.size - 1).all { sanat[i + it] == f[it] }
            }.maxOfOrNull { it.size }?.let { alueet[i].first..alueet[i + it - 1].last }
        }
    }
}

internal fun nfc(teksti: String): String = Normalizer.normalize(teksti, Normalizer.Form.NFC)
