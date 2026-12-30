package fi.inetor.vaalikone.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

/** Vaalikausi ja sitä edeltäneet eduskuntavaalit. */
@Serializable
enum class Vaalikausi(val vaalivuosi: Int, val nimi: String, val alku: String, val loppu: String) {
    nykyinen(2023, "2023–", "2023-04-05", "9999"),
    edellinen(2019, "2019–2023", "2019-04-17", "2023-04-05"),
}

/** Ohjelmissa ja äänestyksissä on eri hakusanat: ohjelma puhuu ydinvoimasta, laki on ydinenergialaki. */
data class Aihe(
    val id: String, val nimi: String,
    /** Kaudet, joilta otteiden osuvuus on mitattu riittäväksi. Muuta aihetta voi hakea vapaalla haulla. */
    val kaudet: Set<Vaalikausi>,
    val ohjelmahaku: Hakuehto, val aanestyshaku: Hakuehto,
)

object Aihelista {
    @Serializable
    private data class Lista(
        @SerialName("schema_version") val rakenne: Int, val version: Int, val topics: List<Kohta>,
    )

    @Serializable
    private data class Kohta(
        val id: String, val title: String, val periods: Set<Vaalikausi>,
        @SerialName("program_terms") val ohjelma: List<String>, @SerialName("voting_terms") val aanestys: List<String>,
    )

    private val json = Json { ignoreUnknownKeys = true }

    fun lue(teksti: String): List<Aihe> {
        val lista = json.decodeFromString<Lista>(teksti)
        require(lista.rakenne == 1) { "Tuntematon rakenne" }
        return lista.topics.map { Aihe(it.id, it.title, it.periods, Hakuehto(it.ohjelma, false), Hakuehto(it.aanestys, false)) }
    }
}

/** Otteet ovat sanatarkkoja: ensin ne, joissa osumavirke on muodoltaan tavoite, muuten ohjelman järjestys. */
data class Ohjelmakohdat(
    val ohjelma: Dokumentti, val otteet: List<List<Pala>>,
    /** Yhden aihealueen ohjelma, joka näytetään, koska aineistossa ei ole yleistä vaaliohjelmaa. */
    val teemaohjelma: Boolean,
)

data class Puolueaani(val aanestys: Aanestys, val aanet: Aanimaarat)

/**
 * Virkkeet, joissa hakuehto osuu, ja niiden naapurivirkkeet. Ympäristö on mukana, koska ohjelma voi referoida
 * myös vastustajan kantaa. Vain rivinvaihdot ja niiden tavuviivat poistetaan.
 *
 * Sananrajat ja välit on kirjoitettu auki: \b ja \s toimivat ä:n ja sitovan välin kohdalla eri tavoin
 * JDK:ssa ja Androidissa.
 */
object Otteet {
    private const val YMPARILLA = 260
    private const val W = "[\\s\\u0085\\p{Z}]"
    private const val ALKU = "(?<![\\p{L}\\p{M}\\p{N}_])"
    private const val LOPPU = "(?![\\p{L}\\p{M}\\p{N}_])"

    private val sisallys = Regex("$ALKU[0-9]+\\.[0-9]+\\.$W")
    private val tavoitteet = listOf(
        Regex("$ALKU(?:pitää|pitäisi|tulee|tulisi|täytyy|haluamme|haluaa|vaadimme|esitämme|kannatamme|tavoitteena|tavoitteenamme|tavoitteemme)$LOPPU"),
        Regex("$ALKU(?:on|ovat|olisi)$LOPPU.*(?:tava|tävä)$LOPPU"),
        Regex("^[^a-zåäö]*[a-zåäö]+(?:taan|tään|daan|dään|mme)$LOPPU"),
    )
    private val pehmea = Regex("\u00AD$W*")
    private val tavutus = Regex("([a-zåäö])-[ \\t]*\\n$W*(?!(?:ja|tai|sekä|eli)$W)([a-zåäö])")
    private val katko = Regex("\\n[ \\t]*\\n|\\n$W*(?=[*–—-]$W)|[•●▪■◦Ϥ]")
    private val virkeraja = Regex("([.!?])$W(?=[A-ZÅÄÖ”\"])")

    fun etsi(teksti: String, ehto: Hakuehto): List<List<Pala>> {
        val otteet = kappaleet(nfc(teksti)).flatMap { virkkeet ->
            val loydetyt = ArrayList<Pair<List<Pala>, Boolean>>()
            var i = 0
            while (i < virkkeet.size) {
                if (!osuu(virkkeet[i], ehto)) { i++; continue }
                // Peräkkäiset osumat samaan otteeseen
                var viimeinen = i
                while (viimeinen + 1 < virkkeet.size && osuu(virkkeet[viimeinen + 1], ehto)) viimeinen++
                val ote = virkkeet.subList(maxOf(0, i - 1), minOf(virkkeet.size, viimeinen + 2)).joinToString(" ")
                // Otsikot ja sisällysluettelon rivit eivät ole kannanottoja
                if (ote.split(" ").count { it.isNotEmpty() } >= 6 && !onSisallysluettelo(ote)) {
                    loydetyt += palat(ote, ehto.termit) to virkkeet.subList(i, viimeinen + 1).any(::onTavoite)
                }
                i = viimeinen + 1
            }
            loydetyt
        }
        return (otteet.filter { it.second } + otteet.filter { !it.second }).map { it.first }
    }

    /** "3.1. Otsikko 3.2. Otsikko" tai pisteviiva sivunumeroon. */
    fun onSisallysluettelo(ote: String): Boolean = "....." in ote || sisallys.findAll(ote).take(2).count() >= 2

    /** Onko virke muodoltaan tavoite? Katsoo vain kieliasua, ei sisältöä eikä puoluetta, ja vaikuttaa vain järjestykseen. */
    fun onTavoite(virke: String): Boolean = virke.lowercase().let { v -> tavoitteet.any { it.containsMatchIn(v) } }

    private fun osuu(virke: String, ehto: Hakuehto): Boolean {
        fun loytyy(termit: List<String>) = Hakusanat.osumat(virke, termit).isNotEmpty()
        return if (ehto.kaikki) ehto.termit.all { loytyy(listOf(it)) } else loytyy(ehto.termit)
    }

    /** Kappaleet virkkeinä. Tyhjä rivi ja luettelomerkki katkaisevat, muu rivinvaihto ei. */
    fun kappaleet(teksti: String): List<List<String>> = teksti
        .replace(pehmea, "").replace(tavutus, "$1$2").replace(katko, "\u0001")
        .split('\u0001').filter { it.isNotEmpty() }
        .map { kappale ->
            siisti(kappale).replace(virkeraja, "$1\u0001").split('\u0001').filter { it.isNotEmpty() }
        }

    private fun palat(ote: String, termit: List<String>): List<Pala> {
        val osumat = Hakusanat.osumat(ote, termit)
        if (osumat.isEmpty()) return emptyList()
        val eka = osumat.first().first
        val vika = osumat.last().last + 1
        // Pitkä luettelovirke katkaistaan sanarajasta
        var alku = 0
        var loppu = ote.length
        if (eka - YMPARILLA > 0) alku = ote.indexOf(' ', eka - YMPARILLA).let { if (it < 0) eka - YMPARILLA else it + 1 }
        val raja = (if (vika - eka > YMPARILLA) eka else vika) + YMPARILLA
        if (raja < loppu) loppu = ote.lastIndexOf(' ', raja - 1).let { if (it < 0) raja else it }
        return buildList {
            if (alku > 0) add(Pala("… ", false))
            var kohta = alku
            for (osuma in osumat) {
                if (osuma.first < kohta || osuma.last + 1 > loppu) continue
                if (osuma.first > kohta) add(Pala(ote.substring(kohta, osuma.first), false))
                add(Pala(ote.substring(osuma), true))
                kohta = osuma.last + 1
            }
            if (kohta < loppu) add(Pala(ote.substring(kohta, loppu), false))
            if (loppu < ote.length) add(Pala(" …", false))
        }
    }
}

/** Peräkkäiset välit ja rivinvaihdot yhdeksi väliksi, reunat pois. */
internal fun siisti(teksti: String): String = buildString(teksti.length) {
    for (c in teksti) {
        if (!c.isWhitespace()) append(c) else if (isNotEmpty() && last() != ' ') append(' ')
    }
    if (endsWith(' ')) setLength(length - 1)
}
