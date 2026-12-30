package fi.inetor.vaalikone.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.data.*

@Composable
fun PuolueetNakyma() {
    val malli = LocalMalli.current
    val tulos = lataa(Unit) { it.puolueet() }
    Listasivu("Puolueet") {
        item {
            Rivi({ malli.avaa(Kohde.Vertailu) }) {
                Text("Vertaa puolueita aiheesta", style = MaterialTheme.typography.titleMedium)
                Toissijainen("Näet 2–3 puolueen tekstikohdat rinnakkain.")
            }
        }
        ladattu(tulos) { puolueet ->
            otsikko("Puolueet ja dokumenttien määrä")
            items(puolueet) { p ->
                Rivi({ malli.avaa(Kohde.PuolueenDokumentit(p)) }) {
                    Row(horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f)) { Text(p.nimi); Pieni(p.lyhenne) }
                        Toissijainen(p.dokumentteja.ryhmitelty)
                    }
                }
            }
            item { AineistonPaiva() }
        }
    }
}

@Composable
fun PuolueNakyma(puolue: Puolue) {
    val tulos = lataa(puolue.lyhenne) { it.dokumentit(puolue.lyhenne) }
    Listasivu(puolue.nimi) {
        puolue.sivusto?.let { item { Linkki(palvelin(it), it) } }
        ladattu(tulos) { dokumentit ->
            for (tyyppi in Dokumenttityyppi.entries) {
                val omat = dokumentit.filter { it.tyyppi == tyyppi.name }
                if (omat.isEmpty()) continue
                otsikko("${tyyppi.nimi} (${omat.size})")
                items(omat) { DokumenttiRivi(it) }
            }
        }
    }
}

private enum class Rajaus(val nimi: String, val tyypit: Set<Dokumenttityyppi>) {
    kaikki("Kaikki", emptySet()), ohjelmat("Ohjelmat", Dokumenttityyppi.ohjelmat), puheet("Puheet", setOf(Dokumenttityyppi.puheenvuoro)),
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun VertailuNakyma() {
    val malli = LocalMalli.current
    var kysely by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("kysely") ?: "") }
    var valitut by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("vertaa")?.split(",") ?: emptyList()) }
    var rajaus by rememberSaveable { mutableStateOf(Rajaus.kaikki) }
    val puolueet = lataa(Unit, nimi = "puolueet") { it.puolueet() }
    val valmis = valitut.size >= 2 && kysely.isNotBlank()
    val tulos = lataa(Triple(kysely, valitut, rajaus), HAKUVIIVE) { if (valmis) it.vertaa(kysely, valitut, rajaus.tyypit) else null }
    Listasivu("Vertailu", Hakukentta(kysely, "Aihe") { kysely = it }) {
        ladattu(puolueet) { kaikki ->
            item {
                FlowRow(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(8.dp)) {
                    for (p in kaikki) FilterChip(
                        p.lyhenne in valitut, { valitut = if (p.lyhenne in valitut) valitut - p.lyhenne else valitut + p.lyhenne },
                        { Text(p.lyhenne) }, enabled = p.lyhenne in valitut || valitut.size < 3,
                    )
                }
                Vaihtopainikkeet(Rajaus.entries.map { it to it.nimi }, rajaus) { rajaus = it }
            }
        }
        if (valitut.size < 2) item { Tyhja("Valitse 2–3 puoluetta", "") }
        else if (kysely.isBlank()) item { Tyhja("Kirjoita aihe hakukenttään", "Esimerkiksi ydinvoima") }
        else ladattu(tulos) { v ->
            if (v == null) return@ladattu
            if (v.ehto == null) item { Tyhja("Kirjoita vähintään yksi kolmen kirjaimen sana", "") } else item { VertailuTulokset(v, v.ehto) }
        }
    }
}

@Composable
private fun VertailuTulokset(vertailu: Vertailu, ehto: Hakuehto) = BoxWithConstraints {
    val leveys = maxWidth
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Pieni("Haku ${ehto.kuvaus}. Enintään viisi parasta osumaa puoluetta kohden. Osumien määrä ei kerro puolueen kannasta.",
            Modifier.padding(horizontal = 16.dp))
        if (suuriTeksti) {
            Column(Modifier.padding(horizontal = 16.dp), Arrangement.spacedBy(24.dp)) {
                for ((puolue, sivu) in vertailu.sivut) Sarake(puolue, sivu, ehto.termit, Modifier.fillMaxWidth())
            }
        } else {
            // Kolme saraketta ei mahdu puhelimeen luettavasti: vierekkäin, vieritys sivulle
            val kapea = vertailu.sivut.size == 3 && leveys < 600.dp
            Row((if (kapea) Modifier.horizontalScroll(rememberScrollState()) else Modifier).padding(horizontal = 16.dp), Arrangement.spacedBy(12.dp)) {
                for ((puolue, sivu) in vertailu.sivut) Sarake(puolue, sivu, ehto.termit, if (kapea) Modifier.width(leveys * 0.44f) else Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun Sarake(puolue: String, sivu: Tulossivu<Hakutulos>, termit: List<String>, modifier: Modifier) = Column(modifier, Arrangement.spacedBy(10.dp)) {
    val malli = LocalMalli.current
    Column {
        Text(puolue, Modifier.semantics { heading() }, style = MaterialTheme.typography.titleMedium)
        Pieni("${sivu.yhteensa.ryhmitelty} dokumenttia")
    }
    if (sivu.tulokset.isEmpty()) Pieni("Ei osumia tässä aineistossa.")
    for (t in sivu.tulokset) Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(MaterialTheme.colorScheme.surfaceContainer)
            .clickable { malli.avaa(Kohde.Lukeminen(t.dokumentti, termit)) }.padding(12.dp),
        Arrangement.spacedBy(4.dp),
    ) {
        Pieni(listOfNotNull(t.dokumentti.tyypinNimi, t.dokumentti.vuosi?.toString()).joinToString(" "))
        Text(korostettu(t.kohta), style = MaterialTheme.typography.bodySmall)
    }
}
