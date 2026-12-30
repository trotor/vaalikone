package fi.inetor.vaalikone.data

import kotlinx.serialization.Serializable

// Mallit ja laskenta vastaavat iOS-sovelluksen VaalikoneData-pakettia. Muuta molempia yhdessä.

data class Aineistotiedot(val viimeisinAanestys: String, val luotu: String, val dokumentteja: Int, val aanestyksia: Int)

@Serializable
data class Puolue(val lyhenne: String, val nimi: String, val sivusto: String?, val dokumentteja: Int)

enum class Dokumenttityyppi(val nimi: String) {
    vaaliohjelma("Eduskuntavaaliohjelma"), puolueohjelma("Puolueohjelma"), varjobudjetti("Vaihtoehtobudjetti"),
    hallitusohjelma("Hallitusohjelma"), kuntavaaliohjelma("Kuntavaaliohjelma"), eurovaaliohjelma("Eurovaaliohjelma"),
    puheenvuoro("Ryhmäpuheenvuoro");

    companion object {
        val ohjelmat = entries.toSet() - puheenvuoro
    }
}

@Serializable
data class Dokumentti(
    val id: Int, val otsikko: String,
    /** null: dokumentti ei ole yhden puolueen (hallitusohjelmat, muutama puheenvuoro). */
    val puolue: String?,
    /** Kannan tyyppi sellaisenaan, jotta uusi tyyppi ei pudota dokumenttia pois. */
    val tyyppi: String,
    val vuosi: Int?, val julkaistu: String?, val lahde: String?,
) {
    val tyypinNimi: String get() = Dokumenttityyppi.entries.find { it.name == tyyppi }?.nimi ?: tyyppi

    val onVaaliohjelma: Boolean get() = tyyppi == Dokumenttityyppi.vaaliohjelma.name

    /** Seurakunta- ja presidentinvaalien ohjelmat eivät ole lupauksia eduskuntatyöstä. */
    val onMuidenVaalienOhjelma: Boolean get() = muutVaalit.containsMatchIn(otsikko.lowercase())

    /** Nimi kertoo yhden aihealueen, esim. "Talouspoliittinen ohjelma". "Poliittinen ohjelma" on yleinen. */
    val onTeemaohjelma: Boolean get() = teema.containsMatchIn(otsikko.lowercase())

    /** Julkaistu ennen kevään vaaleja: osoitteessa on ".../2023/02/..." tai teksti päättyy "Helmikuu 2023". */
    fun onAlkuvuodelta(teksti: String): Boolean {
        if (vuosi == null) return false
        if (lahde != null && listOf("01", "02", "03").any { "/$vuosi/$it/" in lahde }) return true
        val loppu = teksti.takeLast(60).lowercase().trim()
        return listOf("tammikuu", "helmikuu", "maaliskuu").any { loppu.endsWith("$it $vuosi") }
    }

    private companion object {
        val muutVaalit = Regex("seurakuntavaal|församlingsval|presidentinvaal|presidentval")
        val teema = Regex("[a-zåäö]poliittinen ohjelma")
    }
}

/** Tekstin osa; osuma = hakusanaan osunut sana. */
@Serializable
data class Pala(val teksti: String, val osuma: Boolean)

data class Hakutulos(val dokumentti: Dokumentti, val kohta: List<Pala>)
data class Tulossivu<T>(val yhteensa: Int, val tulokset: List<T>)

/** Dokumenttihaun tulos ja se ehto, jolla osumat löytyivät (null = haettavia sanoja ei ollut). */
data class Dokumenttihaku(val ehto: Hakuehto?, val sivu: Tulossivu<Hakutulos>)

/** Sivut ovat samassa järjestyksessä kuin pyydetyt puolueet. */
data class Vertailu(val ehto: Hakuehto?, val sivut: List<Pair<String, Tulossivu<Hakutulos>>>)

/** Tyhjä `tyypit` = kaikki tyypit. */
data class Hakurajaus(val puolue: String? = null, val tyypit: Set<Dokumenttityyppi> = emptySet(), val vuosi: Int? = null)

@Serializable
data class Aanimaarat(val jaa: Int, val ei: Int, val tyhja: Int, val poissa: Int)

@Serializable
data class Aanestys(
    val id: Int, val tunnus: String, val aika: String?, val otsikko: String, val asia: String, val vaihe: String?,
    val asiakirja: String?, val tulos: Aanimaarat,
    /** false: eduskunnan tulossivu avaisi saman asian toisen äänestyksen. */
    val onTulossivu: Boolean,
) {
    val paiva: String get() = Paivays.suomeksi(aika) ?: "Päivä puuttuu"

    /** Tämän äänestyksen tulossivu eduskunnan sivustolla. */
    val lahde: String? get() = if (onTulossivu) lahde(tunnus) else null

    /** Numero, jolla äänestys löytyy eduskunnan sivuilta: numero/istunto/vuosi. */
    val istuntonumero: String get() = tunnus.split("-").reversed().joinToString("/")

    /** Äänestettiin koko esityksen hyväksymisestä tai hylkäämisestä. */
    val onLopullinen: Boolean
        get() = otsikko.lowercase().let { "hylkäämi" in it && "lausumaehdotu" !in it }

    /** Mitä jaa ja ei tarkoittavat, jos otsikko kertoo sen muodossa "X JAA / Y EI". */
    val vaihtoehdot: Pair<String, String>?
        get() {
            if (!otsikko.endsWith(" EI")) return null
            val vali = jaaVali.find(otsikko) ?: return null
            val jaa = otsikko.substring(0, vali.range.first)
            val ei = otsikko.substring(vali.range.last + 1).dropLast(3)
            return if (jaa.isEmpty() || ei.isEmpty()) null else jaa to ei
        }

    companion object {
        private val jaaVali = Regex("\\s+JAA\\s*/\\s*")
        private val tunnusmuoto = Regex("([0-9]{4})-([0-9]+)-([0-9]+)")

        /** Tunnus on vuosi-istunto-numero, osoite /aanestystulos/numero/istunto/vuosi. */
        fun lahde(tunnus: String): String? = tunnusmuoto.matchEntire(tunnus)?.destructured?.let { (vuosi, istunto, numero) ->
            "https://www.eduskunta.fi/aanestystulos/$numero/$istunto/$vuosi"
        }
    }
}

data class Ryhmatulos(val koodi: String, val nimi: String, val puolue: String?, val aanet: Aanimaarat)

/** Aikaväli on puoliavoin: alku mukana, loppu ei. */
enum class Kausi(val nimi: String, val alku: String, val loppu: String) {
    nykyinen("20.6.2023 alkaen", "2023-06-20", "9999"),
    edellinen("Vaalikausi 2019–2023", "0000", "2023-04-05"),
    kaikki("Koko aineisto", "0000", "9999"),
}

@Serializable
data class Aanestysrajaus(val kausi: Kausi = Kausi.nykyinen, val kysely: String = "", val budjetti: Boolean = true)

/** Osuus kokonaisuudesta; molemmat luvut kulkevat mukana, jotta ne voidaan näyttää. */
@Serializable
data class Osuus(val osumat: Int, val kaikki: Int) {
    val arvo: Double get() = if (kaikki == 0) 0.0 else osumat.toDouble() / kaikki
}

data class Vuosiosuus(val vuosi: Int, val osuus: Osuus)
data class Puolueosuus(val puolue: String, val osuus: Osuus)

/** osumat = samaa mieltä, kaikki = vertailukelpoiset äänestykset. */
@Serializable
data class Puoluepari(val a: String, val b: String, val samaa: Osuus) {
    val id: String get() = "$a–$b"
    val eri: Int get() = samaa.kaikki - samaa.osumat
}

data class Erimielisyys(val aanestys: Aanestys, val a: Aanimaarat, val b: Aanimaarat)
data class Hajonta(val aanestys: Aanestys, val puolue: String, val aanet: Aanimaarat)

enum class Puoli(val nimi: String) { hallitus("Hallitus"), oppositio("Oppositio") }

/** Äänestys, jossa saman puolen ryhmien enemmistöt olivat vastakkain; jaa ja ei ovat valitun puolen puolueet. */
data class Rintama(
    val aanestys: Aanestys, val hallitus: Aanimaarat, val oppositio: Aanimaarat, val jaa: List<String>, val ei: List<String>,
)

object Paivays {
    /** "2026-12-04 13:16:40.227000" → "4.12.2026". Ei aikavyöhykemuunnosta: kannan aika on Suomen aikaa. */
    fun suomeksi(iso: String?): String? {
        val osat = iso?.take(10)?.split("-")?.map { it.toIntOrNull() ?: return null } ?: return null
        return if (osat.size == 3) "${osat[2]}.${osat[1]}.${osat[0]}" else null
    }
}
