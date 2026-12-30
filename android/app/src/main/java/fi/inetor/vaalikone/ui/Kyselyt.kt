package fi.inetor.vaalikone.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowLeft
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.data.*

private fun vastausseloste(virhe: Boolean) =
    if (virhe) "Vastauksia ei voitu tallentaa. Ne katoavat, kun sovellus suljetaan. Niitä ei lähetetä mihinkään."
    else "Vastaukset tallennetaan vain tähän puhelimeen. Niitä ei lähetetä mihinkään eikä varmuuskopioida."

/** Kyselyn valinta. */
@Composable
fun KyselytNakyma() {
    val malli = LocalMalli.current
    var poistetaanko by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(Unit) { malli.paivitaKyselyt() }
    Listasivu("Kyselyt") {
        item { Toissijainen("Vastaa väitteisiin ja vertaa kantojasi siihen, miten puolueet äänestivät eduskunnassa.", Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
        items(malli.sarjat) { sarja ->
            val kysely = sarja.kysely
            val kaytyja = malli.muisti.kaytyja(kysely)
            Rivi({ malli.avaaKysely(sarja) }) {
                Text(kysely.nimi, style = MaterialTheme.typography.titleMedium)
                Text(kysely.kuvaus ?: "Väitteitä eri aiheista.", style = MaterialTheme.typography.bodyMedium)
                Pieni("${kysely.kohdat.size} väitettä, noin ${kysely.minuutteja} min${if (kysely.luonnos) ", luonnos" else ""}")
                if (kaytyja > 0) Text(
                    if (kaytyja >= kysely.kohdat.size) "Valmis, avaa tulos" else "Kesken, $kaytyja / ${kysely.kohdat.size} käyty läpi",
                    style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary,
                )
            }
        }
        selite("Sama väite voi olla useassa kyselyssä. Se käyttää samaa vastausta, ja voit vaihtaa sen.")
        if (!malli.muisti.onTyhja) {
            item { Painikerivi("Poista kaikki vastaukset", vaarallinen = true) { poistetaanko = true } }
            selite(vastausseloste(malli.tallennusvirhe))
        }
    }
    if (poistetaanko) AlertDialog(
        onDismissRequest = { poistetaanko = false }, title = { Text("Poistetaanko vastaukset kaikista kyselyistä?") },
        confirmButton = { TextButton({ malli.poistaVastaukset(); poistetaanko = false }) { Text("Poista vastaukset", color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton({ poistetaanko = false }) { Text("Peruuta") } },
    )
}

/** Yhden kyselyn väitteet yksi kerrallaan ja lopuksi tulos. */
@Composable
fun KyselySivu(id: String) {
    val malli = LocalMalli.current
    val sarja = malli.avattu(id) ?: return Listasivu("Kysely") { item { Tyhja("Kyselyä ei voi avata", "Palaa ja valitse kysely uudelleen.") } }
    val kohdat = sarja.kysely.kohdat
    var nyt by rememberSaveable { mutableIntStateOf(malli.muisti.seuraava(sarja.kysely)) }
    if (nyt < kohdat.size) key(nyt) {
        VaiteNakyma(sarja, nyt, vastaa = { malli.vastaa(it, kohdat[nyt], sarja.kysely); nyt++ }, edellinen = { nyt-- })
    } else TulosNakyma(sarja, siirry = { nyt = it }, alusta = { malli.aloitaAlusta(sarja.kysely); nyt = 0 })
}

/** Luonnosmerkintä, päivitysaika ja se, voiko palvelimella olla uudempi versio. */
@Composable
private fun KyselynTiedot(sarja: Kyselysarja, modifier: Modifier = Modifier) = Column(modifier, Arrangement.spacedBy(4.dp)) {
    if (sarja.kysely.luonnos) Kuvallinen(Icons.Outlined.EditNote, "Luonnos: väitteiden sanamuotoja ei ole vielä tarkistettu.")
    Pieni("Päivitetty ${Paivays.suomeksi(sarja.kysely.paivitetty) ?: sarja.kysely.paivitetty}")
    if (!sarja.tarkistettu) Kuvallinen(Icons.Outlined.CloudOff,
        "Uusinta versiota ei ole vielä saatu tarkistettua. Tämä on ${if (sarja.alkupera == Kyselysarja.Alkupera.valimuisti) "viimeksi haettu" else "sovelluksen mukana tullut"} versio.")
}

@Composable
private fun VaiteNakyma(sarja: Kyselysarja, nyt: Int, vastaa: (Vastaus) -> Unit, edellinen: () -> Unit) = BoxWithConstraints {
    val muisti = LocalMalli.current.muisti
    val kysely = sarja.kysely
    val kohta = kysely.kohdat[nyt]
    val aiempi = muisti.vastaukset[kohta.id]
    // Suurella tekstillä ja vaaka-asennossa painikkeet peittäisivät väitteen, joten ne tulevat sen perään
    val perassa = suuriTeksti || maxHeight < 480.dp
    val painikkeet = @Composable { Painikkeet(aiempi, nyt > 0, vastaa, edellinen) }
    Sivu(kysely.nimi, alapalkki = {
        if (!perassa) Surface(tonalElevation = 3.dp) {
            Box(Modifier.fillMaxWidth(), Alignment.Center) { Box(Modifier.widthIn(max = 720.dp).padding(16.dp)) { painikkeet() } }
        }
    }) { reunat ->
        Box(Modifier.fillMaxSize().padding(reunat), Alignment.TopCenter) {
            Column(Modifier.widthIn(max = 720.dp).fillMaxHeight().verticalScroll(rememberScrollState()).padding(16.dp), Arrangement.spacedBy(20.dp)) {
                KyselynTiedot(sarja)
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Toissijainen("Väite ${nyt + 1} / ${kysely.kohdat.size}")
                    LinearProgressIndicator({ nyt.toFloat() / kysely.kohdat.size }, Modifier.fillMaxWidth().clearAndSetSemantics {}, drawStopIndicator = {})
                }
                Column(Modifier.semantics(mergeDescendants = true) { heading() }, Arrangement.spacedBy(8.dp)) {
                    Text(kohta.aihe, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(kohta.teksti, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
                }
                if (muisti.tuliMuualta(kohta, kysely))
                    Kuvallinen(Icons.Outlined.Sync, "Vastasit tähän jo toisessa kyselyssä. Jatka samalla vastauksella tai vaihda se.")
                if (perassa) painikkeet()
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Painikkeet(aiempi: Vastaus?, voiPalata: Boolean, vastaa: (Vastaus) -> Unit, edellinen: () -> Unit) = Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
    for ((nimi, arvo) in listOf("Samaa mieltä" to Vastaus.samaa, "Eri mieltä" to Vastaus.eri)) FilledTonalButton(
        { vastaa(arvo) }, Modifier.fillMaxWidth().heightIn(min = 52.dp).semantics { if (aiempi == arvo) selected = true },
    ) {
        Text(nimi, style = MaterialTheme.typography.titleMedium)
        if (aiempi == arvo) Icon(Icons.Outlined.Check, null, Modifier.padding(start = 8.dp))
    }
    FlowRow(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
        TextButton(edellinen, enabled = voiPalata) { Icon(Icons.AutoMirrored.Outlined.KeyboardArrowLeft, null); Text("Edellinen") }
        Row {
            TextButton({ vastaa(Vastaus.ohitettu) }) { Text("Ohita") }
            if (aiempi != null && aiempi != Vastaus.ohitettu) TextButton({ vastaa(aiempi) }) { Text("Jatka") }
        }
    }
}

@Composable
private fun TulosNakyma(sarja: Kyselysarja, siirry: (Int) -> Unit, alusta: () -> Unit) {
    val malli = LocalMalli.current
    val vastaukset = malli.muisti.vastaukset
    val kysely = sarja.kysely
    val kohdat = kysely.kohdat
    val vastattuja = Kysely.vastattuja(kohdat, vastaukset)
    val tulokset = Kysely.tulokset(kohdat, vastaukset)
    fun LazyListScope.rivit(rivit: List<Kyselytulos>) = items(rivit) { t ->
        Rivi({ malli.avaa(Kohde.Perustelut(kysely.id, t.puolue)) }) {
            Row {
                Text(t.puolue, Modifier.weight(1f))
                Text(t.osuus.prosentti, fontWeight = FontWeight.SemiBold)
            }
            Osuuspalkki(t.osuus)
        }
    }
    Listasivu(kysely.nimi) {
        item { KyselynTiedot(sarja, Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
        if (tulokset == null) item {
            Text("Vastasit $vastattuja väitteeseen. Tulos näytetään, kun vastauksia on vähintään ${Kysely.VAHINTAAN}.", Modifier.padding(16.dp))
            Painikerivi("Palaa ensimmäiseen ohitettuun") {
                siirry(kohdat.indexOfFirst { (vastaukset[it.id] ?: Vastaus.ohitettu) == Vastaus.ohitettu }.coerceAtLeast(0))
            }
        } else {
            // Tasatuloksessa järjestys ei kerro mitään, joten puolueet ovat aakkosjärjestyksessä
            val lahimmat = Kysely.lahimmat(tulokset).sortedBy { it.puolue }
            val muut = tulokset - lahimmat.toSet()
            otsikko(if (lahimmat.size > 1) "Tasatulos: yhtä lähellä sinua" else "Lähimpänä sinua")
            rivit(lahimmat)
            if (lahimmat.size > 1) selite("Näiden ero on alle viisi prosenttiyksikköä, joten kysely ei erota niitä toisistaan.")
            if (muut.isNotEmpty()) {
                otsikko("Muut puolueet")
                rivit(muut)
                selite("Vastasit $vastattuja väitteeseen, väitteitä on ${kohdat.size}. Alle viiden prosenttiyksikön ero on tasatulos. Avaa puolue, niin näet perustelut.")
            }
            item {
                Column(Modifier.padding(16.dp), Arrangement.spacedBy(12.dp)) {
                    val tyyli = MaterialTheme.typography.bodyMedium
                    Text("Vertailu perustuu eduskunnan äänestyksiin${kysely.vuosilta?.let { " $it" } ?: ""}, ei puolueiden ohjelmiin. Hallitus ja oppositio äänestävät usein ryhmänä, joten äänestys ei aina kerro puolueen omaa kantaa. Tulos ei ole äänestyssuositus.", style = tyyli)
                    if (tulokset.any { it.puolue == "LIIK" }) Text("Liike Nytillä on ollut vain yksi edustaja.", style = tyyli)
                    Text("Puolueet, joilla ei ole edustajia, puuttuvat vertailusta.", style = tyyli)
                }
                Laskutapa("Jokaisesta väitteestä lasketaan, kuinka suuri osa puolueen jaa- ja ei-äänistä oli sinun kannallasi. Tulos on näiden keskiarvo. Tyhjät, poissaolot ja ohittamasi väitteet eivät ole mukana.")
            }
        }
        item {
            Painikerivi("Palaa väitteisiin") { siirry(kohdat.size - 1) }
            Painikerivi("Aloita alusta", vaarallinen = true, paina = alusta)
        }
        selite(vastausseloste(malli.tallennusvirhe))
    }
}

@Composable
fun PerusteluNakyma(kohde: Kohde.Perustelut) {
    val malli = LocalMalli.current
    val kohdat = malli.avattu(kohde.kysely)?.kysely?.kohdat ?: emptyList()
    val vastaukset = malli.muisti.vastaukset
    val tulos = Kysely.tulokset(kohdat, vastaukset)?.find { it.puolue == kohde.puolue }
    val aanestykset = lataa(kohde) { kanta -> kohdat.mapNotNull { kanta.aanestys(it.aanestystunnus) }.associateBy { it.tunnus } }?.getOrNull()
    Listasivu(kohde.puolue) {
        if (tulos != null) item {
            Text("${tulos.osuus.prosentti}, mukana ${tulos.vaitteita} väitettä", Modifier.padding(horizontal = 16.dp, vertical = 8.dp), fontWeight = FontWeight.SemiBold)
        }
        items(kohdat) { k ->
            Osiootsikko(k.aihe)
            Rivi(viiva = false) {
                Text(k.teksti, fontWeight = FontWeight.SemiBold)
                val jaa = k.samaaMielta == Kyselykohta.Aani.jaa
                Text(when (vastaukset[k.id] ?: Vastaus.ohitettu) {
                    Vastaus.samaa -> "Vastasit: samaa mieltä (${if (jaa) "jaa" else "ei"})"
                    Vastaus.eri -> "Vastasit: eri mieltä (${if (jaa) "ei" else "jaa"})"
                    Vastaus.ohitettu -> "Ohitit tämän, ei mukana tuloksessa"
                })
                val a = k.aanet[kohde.puolue]
                if (a != null && a.jaa + a.ei > 0) Aanipalkki(a, kohde.puolue)
                else Text("${kohde.puolue}: ei jaa- eikä ei-ääniä", style = MaterialTheme.typography.bodySmall)
                Pieni(k.selitys)
            }
            // Äänestyksen oma näkymä, tai eduskunnan sivu, jos sovelluksen aineisto on kyselyä vanhempi
            val nimi = listOfNotNull(Paivays.suomeksi(k.paiva), k.asiakirja).joinToString(" · ")
            val aanestys = aanestykset?.get(k.aanestystunnus)
            val lahde = k.lahde
            if (aanestys != null) {
                Rivi({ malli.avaa(Kohde.Aanestystulos(aanestys)) }) { Text(nimi, style = MaterialTheme.typography.bodyMedium) }
                Eduskuntalinkki(aanestys)
            } else if (aanestykset != null && lahde != null) Linkki(nimi, lahde)
            else Rivi { Text(nimi, style = MaterialTheme.typography.bodyMedium) }
        }
    }
}
