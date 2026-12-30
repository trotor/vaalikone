package fi.inetor.vaalikone.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.data.*

private data class Lupausavain(val kysely: String, val aihe: String?, val puolue: String?, val kausi: Vaalikausi, val muut: Boolean)
private class Lupaustulos(
    val puolueet: List<String>, val puolue: String?, val kausi: Vaalikausi, val muut: Boolean, val aihe: Aihe?,
    val ohjelmat: List<Ohjelmakohdat> = emptyList(), val aanestykset: List<Puolueaani> = emptyList(),
)

/** Puolueen ohjelmakohdat ja saman aiheen äänestykset allekkain. Näkymä ei tulkitse, vastaavatko ne toisiaan. */
@Composable
fun LupausNakyma() {
    val malli = LocalMalli.current
    val aiheet = LocalAineisto.current.aiheet
    var kysely by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("kysely") ?: "") }
    var aiheId by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("aihe") ?: aiheet.firstOrNull()?.id) }
    var puolue by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("puolue")) }
    var kausi by rememberSaveable { mutableStateOf(Vaalikausi.nykyinen) }
    var muut by rememberSaveable { mutableStateOf(false) }
    val avain = Lupausavain(kysely.trim(), aiheId, puolue, kausi, muut)
    var raja by rememberSaveable(avain) { mutableIntStateOf(5) }

    val tulos = lataa(avain, HAKUVIIVE) { kanta ->
        val puolueet = kanta.ryhmapuolueet(avain.kausi)
        val aihe = if (avain.kysely.isEmpty()) aiheet.find { it.id == avain.aihe } else kanta.vapaaAihe(avain.kysely)
        val p = avain.puolue?.takeIf { it in puolueet }
        if (aihe == null || p == null) Lupaustulos(puolueet, p, avain.kausi, avain.muut, aihe)
        else Lupaustulos(puolueet, p, avain.kausi, avain.muut, aihe, kanta.lupaukset(p, aihe.ohjelmahaku, avain.kausi, avain.muut),
            kanta.aiheenAanestykset(p, aihe.aanestyshaku, avain.kausi))
    }
    Listasivu("Lupaus ja äänestys", Hakukentta(kysely, "Muu aihe") { kysely = it }) {
        ladattu(tulos) { t ->
            item {
                Valitsin("Puolue", listOf<Pair<String?, String>>(null to "Valitse") + t.puolueet.map { it to it }, puolue) { puolue = it }
                if (kysely.isEmpty()) Valitsin("Aihe", aiheet.filter { kausi in it.kaudet }.map { it.id to it.nimi }, aiheId) { aiheId = it }
                else Tietorivi("Aihe", kysely)
                Valitsin("Vaalikausi", Vaalikausi.entries.map { it to it.nimi }, kausi) { uusi ->
                    kausi = uusi
                    // Kaikkia aiheita ei ole mitattu molemmilta kausilta
                    if (aiheet.find { it.id == aiheId }?.kaudet?.contains(uusi) != true) aiheId = aiheet.firstOrNull { uusi in it.kaudet }?.id
                }
                Kytkin("Myös vanhemmat puolueohjelmat", muut) { muut = it }
            }
            val aihe = t.aihe
            if (aihe == null) item { Tyhja("Kirjoita aihe", "Haussa on oltava vähintään yksi kolmen kirjaimen sana.") }
            else if (t.puolue == null) item { Tyhja("Valitse puolue", "Näet ohjelman kohdat ja ryhmän äänet samasta aiheesta.") }
            else {
                ohjelmat(t, aihe, t.puolue)
                aanestykset(t, t.puolue, raja) { raja += 20 }
                item {
                    Laskutapa("Ohjelman kohdat ja äänestykset löytyivät hakusanoilla, samoilla kaikille puolueille. Osuma ei välttämättä koske samaa asiaa, ja haku voi jättää kohtia löytymättä. Otteet ovat sanatarkkoja, mutta rivinvaihdot ja tavuviivat on poistettu. Mukana on viereinen virke, koska ohjelma voi kuvata myös muiden kantoja.\n\nOhjelmista haettiin: ${aihe.ohjelmahaku.termit.joinToString()}.\n\nÄänestysten otsikoista haettiin: ${aihe.aanestyshaku.termit.joinToString()}.", "Näin kohdat löytyivät")
                    Laskutapa("Sovellus ei arvioi, pitikö lupaus. Äänestys voi koskea koko lakipakettia, josta puolue kannatti vain osaa, ja hallituspuolueet äänestävät yleensä yhdessä. Ohjelmat ovat äänestyksiä vanhempia: vaaliohjelma kautta edeltäneistä vaaleista, muut ohjelmat vaalivuotta aiemmilta vuosilta. Talousarvion yksittäisiä kohtia koskevat äänestykset eivät ole mukana.", "Mitä näkymä ei kerro")
                }
            }
        }
    }
}

private fun LazyListScope.huomautus(teksti: String) = item { Toissijainen(teksti, Modifier.padding(horizontal = 16.dp, vertical = 4.dp)) }

private fun LazyListScope.ohjelmat(t: Lupaustulos, aihe: Aihe, puolue: String) {
    if (t.ohjelmat.isEmpty()) {
        otsikko("Ohjelmassa")
        huomautus("Aineistossa ei ole puolueen $puolue eduskuntavaaliohjelmaa vuodelta ${t.kausi.vaalivuosi}. Se ei tarkoita, ettei ohjelmaa ole.")
    }
    if (t.ohjelmat.any { it.teemaohjelma }) {
        otsikko("Ohjelmassa")
        huomautus("Aineistossa ei ole puolueen $puolue yleistä eduskuntavaaliohjelmaa vuodelta ${t.kausi.vaalivuosi}. Siksi tässä on kohtia sen vaalien alla julkaisemista teemaohjelmista, enintään kahdesta, joissa aihe esiintyy useimmin.")
    }
    items(t.ohjelmat) { OhjelmaKohdat(it, aihe.ohjelmahaku.termit) }
    if (t.muut && t.ohjelmat.none { !it.teemaohjelma && !it.ohjelma.onVaaliohjelma }) {
        otsikko("Vanhemmat puolueohjelmat")
        huomautus("Haku ei löytänyt kohtaa, tai ohjelmia ei ole aineistossa.")
    }
}

@Composable
private fun OhjelmaKohdat(kohdat: Ohjelmakohdat, termit: List<String>) {
    val malli = LocalMalli.current
    val ohjelma = kohdat.ohjelma
    var kaikki by rememberSaveable(ohjelma.id, termit) { mutableStateOf(false) }
    Osiootsikko("Ohjelmassa ${ohjelma.vuosi ?: ""}")
    Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
        Column {
            Text(ohjelma.otsikko, style = MaterialTheme.typography.titleSmall)
            // Aineistossa vaaliohjelmaksi on merkitty myös vaaleihin tehty muu ohjelma, joten nimi riittää
            if (kohdat.teemaohjelma || !ohjelma.onVaaliohjelma) Pieni(if (kohdat.teemaohjelma) "Teemaohjelma" else ohjelma.tyypinNimi)
        }
        if (kohdat.otteet.isEmpty()) Toissijainen(
            "Haku ei löytänyt ${if (kohdat.teemaohjelma) "teemaohjelmista" else "ohjelmasta"} kohtaa tästä aiheesta. Se ei tarkoita, ettei puolueella ole kantaa.",
        )
        for (ote in if (kaikki) kohdat.otteet else kohdat.otteet.take(3)) {
            Text(korostettu(ote), style = MaterialTheme.typography.bodyMedium)
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
        }
    }
    if (!kaikki && kohdat.otteet.size > 3) Painikerivi("Näytä kaikki ${kohdat.otteet.size} kohtaa") { kaikki = true }
    Rivi({ malli.avaa(Kohde.Lukeminen(ohjelma, termit)) }) { Text("Lue ohjelma") }
    ohjelma.lahde?.let { Linkki("Avaa lähde", it) }
}

private fun LazyListScope.aanestykset(t: Lupaustulos, puolue: String, raja: Int, lisaa: () -> Unit) {
    val (lopulliset, muut) = t.aanestykset.partition { it.aanestys.onLopullinen }
    otsikko("Lopulliset äänestykset (${lopulliset.size})")
    if (lopulliset.isEmpty()) huomautus(
        if (muut.isEmpty()) "Haku ei löytänyt äänestyksiä. Ne haetaan lain tai asian nimestä, joten kokeile sanaa, joka esiintyy lain nimessä, esimerkiksi ydinenergia."
        else "Haku ei löytänyt lopullista äänestystä. Eduskunta hyväksyy esityksen ilman äänestystä, jos kukaan ei ehdota sen hylkäämistä.",
    )
    items(lopulliset) { Aanirivi(it, puolue) }
    selite("Hyväksytäänkö koko esitys vai hylätäänkö se.")
    if (muut.isEmpty()) return
    otsikko("Lausumat, vastalauseet ja muutokset (${muut.size})")
    items(muut.take(raja)) { Aanirivi(it, puolue) }
    lisaa(minOf(raja, muut.size), muut.size, lisaa)
    selite("Katso otsikosta, mitä jaa ja ei tarkoittavat. Jaa ei aina tarkoita asian kannattamista.")
}

@Composable
private fun Aanirivi(a: Puolueaani, puolue: String) {
    AanestysRivi(a.aanestys) {
        Aanipalkki(a.aanet, puolue)
        Pieni("Tyhjää ${a.aanet.tyhja}, poissa ${a.aanet.poissa}. Koko eduskunta: jaa ${a.aanestys.tulos.jaa}, ei ${a.aanestys.tulos.ei}.")
    }
    Eduskuntalinkki(a.aanestys)
}
