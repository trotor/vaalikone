package fi.inetor.vaalikone.ui

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.KeyboardArrowDown
import androidx.compose.material.icons.outlined.KeyboardArrowUp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.data.*
import java.net.URI
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
fun HakuNakyma() {
    val malli = LocalMalli.current
    var kysely by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("kysely") ?: "") }
    var puolue by rememberSaveable { mutableStateOf<String?>(null) }
    var tyyppi by rememberSaveable { mutableStateOf<Dokumenttityyppi?>(null) }
    var raja by rememberSaveable { mutableIntStateOf(50) }
    val tyhja = kysely.isBlank()
    val rajaus = Hakurajaus(puolue, setOfNotNull(tyyppi))
    val tulos = lataa(Triple(kysely, rajaus, raja), HAKUVIIVE) { if (tyhja) null else it.hae(kysely, rajaus, raja) }
    Listasivu("Haku", Hakukentta(kysely, "Hae ohjelmista ja puheista") { kysely = it; raja = 50 }) {
        item {
            PuolueValitsin("Puolue", "Kaikki puolueet", puolue) { puolue = it; raja = 50 }
            Valitsin("Tyyppi", listOf<Pair<Dokumenttityyppi?, String>>(null to "Kaikki tyypit") + Dokumenttityyppi.entries.map { it to it.nimi }, tyyppi) {
                tyyppi = it
                raja = 50
            }
        }
        if (tyhja) {
            otsikko("Kokeile esimerkiksi")
            items(listOf("ydinvoima", "perintövero", "ilmastolaki", "lapsilisä")) { sana -> Painikerivi(sana) { kysely = sana } }
            item { AineistonPaiva() }
        } else ladattu(tulos) { haku ->
            if (haku == null) return@ladattu
            if (haku.sivu.tulokset.isEmpty()) {
                item { Tyhja("Ei osumia", if (haku.ehto == null) "Kirjoita vähintään yksi kolmen kirjaimen sana." else "Kokeile lyhyempää sanaa tai poista rajaus.") }
                return@ladattu
            }
            otsikko("${haku.sivu.yhteensa.ryhmitelty} dokumenttia, haku ${haku.ehto?.kuvaus ?: ""}")
            items(haku.sivu.tulokset) { DokumenttiRivi(it.dokumentti, it.kohta, haku.ehto?.termit ?: emptyList()) }
            lisaa(haku.sivu.tulokset.size, haku.sivu.yhteensa) { raja += 50 }
        }
    }
}

@Composable
fun LukuNakyma(kohde: Kohde.Lukeminen) {
    val d = kohde.dokumentti
    val selain = rememberSelain()
    val lista = rememberLazyListState()
    val tehtavat = rememberCoroutineScope()
    var osuma by rememberSaveable { mutableIntStateOf(-1) }
    val tulos = lataa(kohde) { kanta ->
        val teksti = kanta.teksti(d.id)
        withContext(Dispatchers.Default) { Lukuteksti(teksti, kohde.termit) }
    }
    val teksti = tulos?.getOrNull()
    // Kappaleen edellä listassa on otsake; osuma jää ruudun yläosaan niin, että edellinen kappale näkyy
    suspend fun nayta(n: Int, animoi: Boolean) {
        val paikka = (teksti ?: return).osumat[n] + 1
        val siirto = -lista.layoutInfo.viewportSize.height / 3
        if (animoi) lista.animateScrollToItem(paikka, siirto) else lista.scrollToItem(paikka, siirto)
    }
    LaunchedEffect(teksti) {
        if (teksti != null && osuma < 0 && teksti.osumat.isNotEmpty()) { osuma = teksti.alku; nayta(osuma, false) }
    }
    Sivu(
        d.tyypinNimi,
        toiminnot = { d.lahde?.let { IconButton({ selain(it) }) { Icon(Icons.AutoMirrored.Outlined.OpenInNew, "Avaa lähde") } } },
        alapalkki = {
            if (teksti != null && teksti.osumat.isNotEmpty() && osuma >= 0) Surface(tonalElevation = 3.dp) {
                Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text("Osuma ${osuma + 1} / ${teksti.osumat.size}", Modifier.weight(1f).semantics { liveRegion = LiveRegionMode.Polite })
                    fun siirry(n: Int) {
                        osuma = Math.floorMod(osuma + n, teksti.osumat.size)
                        tehtavat.launch { nayta(osuma, true) }
                    }
                    IconButton({ siirry(-1) }) { Icon(Icons.Outlined.KeyboardArrowUp, "Edellinen osuma") }
                    IconButton({ siirry(1) }) { Icon(Icons.Outlined.KeyboardArrowDown, "Seuraava osuma") }
                }
            }
        },
    ) { reunat ->
        Box(Modifier.fillMaxSize().padding(reunat), Alignment.TopCenter) {
            LazyColumn(Modifier.widthIn(max = 720.dp).fillMaxHeight(), lista, PaddingValues(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(d.otsikko, Modifier.semantics { heading() }, style = MaterialTheme.typography.headlineSmall)
                        Toissijainen(listOfNotNull(d.puolue ?: "Ei puoluetta", d.vuosi?.toString(), d.julkaistu?.let { "julkaistu $it" }).joinToString(" · "))
                        d.lahde?.let { Linkki("Lähde: ${palvelin(it)}", it, Modifier) }
                        HorizontalDivider()
                    }
                }
                ladattu(tulos) { t ->
                    items(t.kappaleet) { k ->
                        SelectionContainer { Text(if (k.osuu) korostettu(k.teksti, kohde.termit) else AnnotatedString(k.teksti)) }
                    }
                }
            }
        }
    }
}

fun palvelin(osoite: String): String = runCatching { URI(osoite).host }.getOrNull() ?: osoite
