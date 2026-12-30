package fi.inetor.vaalikone.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.CallSplit
import androidx.compose.material.icons.automirrored.outlined.CompareArrows
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.data.*

private class Louhinta(val kohde: Kohde, val nimi: String, val kuvaus: String, val kuva: ImageVector)

private val louhinnat = listOf(
    Louhinta(Kohde.Lupaus, "Lupaus ja äänestys", "Mitä puolue sanoi ohjelmassaan ja miten sen ryhmä äänesti samasta aiheesta", Icons.Outlined.FormatQuote),
    Louhinta(Kohde.AiheAjassa, "Aihe ajassa", "Kuinka usein aihe on esillä ryhmäpuheenvuoroissa, vuosittain ja puolueittain", Icons.Outlined.BarChart),
    Louhinta(Kohde.Parit, "Ketkä äänestävät samoin", "Kuinka usein kahden puolueen enemmistöt olivat samalla kannalla", Icons.AutoMirrored.Outlined.CompareArrows),
    Louhinta(Kohde.Hajonta, "Rivit hajosivat", "Äänestykset, joissa sama ryhmä äänesti sekä jaa että ei", Icons.AutoMirrored.Outlined.CallSplit),
    Louhinta(Kohde.Rintamat, "Hallitus ja oppositio", "Äänestykset, joissa hallituksen tai opposition ryhmät olivat eri kannoilla", Icons.Outlined.VerticalSplit),
)

@Composable
fun TutkiNakyma() {
    val malli = LocalMalli.current
    Listasivu("Tutki") {
        items(louhinnat) { l ->
            Rivi({ malli.avaa(l.kohde) }) {
                Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Icon(l.kuva, null, Modifier.padding(top = 2.dp), MaterialTheme.colorScheme.primary)
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(l.nimi, style = MaterialTheme.typography.titleMedium)
                        Toissijainen(l.kuvaus)
                    }
                }
            }
        }
        item { AineistonPaiva() }
    }
}

// Aihe ajassa

private class Aihetulos(val ehto: Hakuehto, val vuodet: List<Vuosiosuus>, val puolueet: List<Puolueosuus>, val vuosi: Int?)

@Composable
fun AiheNakyma() {
    val malli = LocalMalli.current
    var kysely by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("kysely") ?: "ydinvoima") }
    var vuosi by rememberSaveable { mutableStateOf<Int?>(null) }
    val tulos = lataa(kysely to vuosi, HAKUVIIVE) { kanta ->
        kanta.aiheenEhto(kysely)?.let { Aihetulos(it, kanta.aiheVuosittain(it), kanta.aihePuolueittain(it, vuosi), vuosi) }
    }
    Listasivu("Aihe ajassa", Hakukentta(kysely, "Aihe") { kysely = it; vuosi = null }) {
        ladattu(tulos) { t ->
            if (t == null || t.vuodet.all { it.osuus.osumat == 0 }) {
                item { Tyhja("Ei osumia ryhmäpuheenvuoroissa", t?.let { "Haku ${it.ehto.kuvaus}" } ?: "Kirjoita aihe, jossa on vähintään yksi kolmen kirjaimen sana.") }
                return@ladattu
            }
            otsikko("Osuus vuoden ryhmäpuheenvuoroista, haku ${t.ehto.kuvaus}")
            item { VuosiKaavio(t.vuodet, vuosi) { vuosi = it } }
            // Samat luvut taulukkona: pienikin vuosi näkyy, ja rivistä pääsee puheenvuoroihin
            items(t.vuodet.reversed()) { v ->
                Rivi({ malli.avaa(Kohde.Puheenvuorot(t.ehto, vuosi = v.vuosi)) }, v.osuus.osumat > 0) { Lukurivi(v.vuosi.toString(), v.osuus) }
            }
            item {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.weight(1f)) { Osiootsikko("Puolueittain, ${t.vuosi ?: "kaikki vuodet"}") }
                    if (vuosi != null) TextButton({ vuosi = null }, Modifier.padding(top = 12.dp)) { Text("Kaikki vuodet") }
                }
            }
            val suurin = t.puolueet.maxOfOrNull { it.osuus.arvo } ?: 0.0
            items(t.puolueet) { p ->
                Rivi({ malli.avaa(Kohde.Puheenvuorot(t.ehto, p.puolue, t.vuosi)) }, p.osuus.osumat > 0) {
                    Lukurivi(p.puolue, p.osuus)
                    Osuuspalkki(p.osuus.arvo, suurin)
                }
            }
            item {
                Laskutapa("Puheenvuorot, joissa jokin sana alkaa hakuehdolla ${t.ehto.kuvaus}, jaettuna kaikilla saman vuoden ryhmäpuheenvuoroilla. Puolueittain jakajana ovat puolueen omat ryhmäpuheenvuorot. Vuosien aineistot ovat erikokoisia, joten vertaa osuuksia ja katso myös lukumäärä. Maininta ei kerro, kannattaako puolue asiaa.")
            }
        }
    }
}

@Composable
private fun VuosiKaavio(vuodet: List<Vuosiosuus>, valittu: Int?, valitse: (Int?) -> Unit) = Column(
    Modifier.padding(horizontal = 16.dp, vertical = 8.dp), Arrangement.spacedBy(8.dp),
) {
    val v = vuodet.find { it.vuosi == valittu }
    Pieni(if (v == null) "Kosketa pylvästä, niin näet vuoden puolueittain." else "${v.vuosi}: ${v.osuus.prosentti}, ${v.osuus.luvut} puheenvuoroa")
    val suurin = vuodet.maxOf { it.osuus.arvo }
    Row(Modifier.fillMaxWidth().height(200.dp), Arrangement.spacedBy(6.dp)) {
        for (o in vuodet) {
            val vaihda = { valitse(if (valittu == o.vuosi) null else o.vuosi) }
            Column(
                Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(4.dp)).clickable(onClick = vaihda).clearAndSetSemantics {
                    contentDescription = "${o.vuosi}: ${o.osuus.prosentti}, ${o.osuus.luvut}"
                    selected = valittu == o.vuosi
                    onClick { vaihda(); true }
                },
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Box(Modifier.weight(1f).fillMaxWidth(), Alignment.BottomCenter) {
                    val korkeus = if (suurin > 0) (o.osuus.arvo / suurin).toFloat() else 0f
                    Box(
                        Modifier.fillMaxWidth(0.7f).fillMaxHeight(korkeus.coerceAtLeast(0.005f))
                            .background(
                                LocalAanivarit.current.jaa.copy(alpha = if (valittu == null || valittu == o.vuosi) 1f else 0.35f),
                                RoundedCornerShape(topStart = 4.dp, topEnd = 4.dp),
                            ),
                    )
                }
                // Samat luvut ovat kaavion alla taulukkona täysikokoisina
                RajattuTekstikoko {
                    Text(o.osuus.prosentti, style = MaterialTheme.typography.labelSmall, maxLines = 1, softWrap = false)
                    Text(o.vuosi.toString(), style = MaterialTheme.typography.labelSmall, maxLines = 1, softWrap = false,
                        color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
fun PuheenvuorotNakyma(kohde: Kohde.Puheenvuorot) {
    var raja by rememberSaveable { mutableIntStateOf(50) }
    val tulos = lataa(raja) { it.hae(kohde.ehto, Hakurajaus(kohde.puolue, setOf(Dokumenttityyppi.puheenvuoro), kohde.vuosi), raja) }
    Listasivu(listOfNotNull(kohde.puolue, kohde.vuosi?.toString()).joinToString(" ").ifEmpty { "Ryhmäpuheenvuorot" }) {
        ladattu(tulos) { sivu ->
            otsikko("${sivu.yhteensa.ryhmitelty} ryhmäpuheenvuoroa, haku ${kohde.ehto.kuvaus}")
            items(sivu.tulokset) { DokumenttiRivi(it.dokumentti, it.kohta, kohde.ehto.termit) }
            lisaa(sivu.tulokset.size, sivu.yhteensa) { raja += 50 }
        }
    }
}

// Äänestysrajaus

private val rajausTallennin = androidx.compose.runtime.saveable.listSaver<Aanestysrajaus, Any>(
    save = { listOf(it.kausi.name, it.kysely, it.budjetti) },
    restore = { Aanestysrajaus(Kausi.valueOf(it[0] as String), it[1] as String, it[2] as Boolean) },
)

/** Kauden ja talousarvioäänestysten rajaus; aihe kirjoitetaan hakukenttään. */
private fun LazyListScope.rajausosio(rajaus: Aanestysrajaus, muuta: (Aanestysrajaus) -> Unit) = item {
    Valitsin("Aika", Kausi.entries.map { it to it.nimi }, rajaus.kausi) { muuta(rajaus.copy(kausi = it)) }
    Kytkin("Talousarvion kohdat mukana", rajaus.budjetti) { muuta(rajaus.copy(budjetti = it)) }
}

private fun haku(ehto: String?) = if (ehto == null) "" else ", haku $ehto"

// Ketkä äänestävät samoin

private class Paritulos(val parit: List<Puoluepari>, val aanestyksia: Int, val ehto: String?, val rajaus: Aanestysrajaus)

@Composable
fun ParitNakyma() {
    val malli = LocalMalli.current
    var rajaus by rememberSaveable(stateSaver = rajausTallennin) { mutableStateOf(Aanestysrajaus(kysely = malli.kaynnistys.arvo("kysely") ?: "")) }
    var puolue by rememberSaveable { mutableStateOf<String?>(null) }
    val tulos = lataa(rajaus, HAKUVIIVE) { kanta ->
        val r = rajaus
        Paritulos(kanta.puolueparit(r), kanta.aanestykset(r, 0).yhteensa, kanta.aanestyshaunKuvaus(r.kysely), r)
    }
    Listasivu("Ketkä äänestävät samoin", Hakukentta(rajaus.kysely, "Rajaa aiheeseen") { rajaus = rajaus.copy(kysely = it) }) {
        rajausosio(rajaus) { rajaus = it }
        ladattu(tulos) { t ->
            if (t.parit.isEmpty()) {
                item { Tyhja("Ei äänestyksiä", t.ehto?.let { "Haku $it" } ?: "Muuta rajausta.") }
                return@ladattu
            }
            val puolueet = t.parit.flatMap { listOf(it.a, it.b) }.distinct().sorted()
            val valittu = puolue?.takeIf { it in puolueet }
            otsikko("${t.aanestyksia.ryhmitelty} äänestystä${haku(t.ehto)}")
            item { Valitsin("Näytä parit", listOf<Pair<String?, String>>(null to "Kaikki") + puolueet.map { it to it }, valittu) { puolue = it } }
            items(t.parit.filter { valittu == null || it.a == valittu || it.b == valittu }) { pari ->
                Rivi({ malli.avaa(Kohde.Erimielisyydet(pari, t.rajaus)) }, pari.eri > 0) {
                    Lukurivi("${pari.a} – ${pari.b}", pari.samaa, korosta = true)
                    Osuuspalkki(pari.samaa.arvo)
                }
            }
            selite("Avaa pari, niin näet äänestykset, joissa kannat erosivat.")
            item {
                Laskutapa("Ryhmän kanta on se, kumpaa se äänesti enemmän, jaa vai ei. Osuus kertoo, kuinka monessa äänestyksessä kahden ryhmän kanta oli sama. Mukana ovat vain äänestykset, joissa kummallakin ryhmällä oli kanta: tasatilanteet ja pelkät tyhjät tai poissaolot jäävät pois. Siksi äänestysten määrä vaihtelee pareittain. Valtaosa äänestyksistä koskee talousarvion kohtia, ja ne voi rajata pois. Luku ei kerro, miksi ryhmät äänestivät samoin.")
            }
        }
    }
}

@Composable
fun ErimielisyydetNakyma(kohde: Kohde.Erimielisyydet) {
    var raja by rememberSaveable { mutableIntStateOf(50) }
    val (a, b) = kohde.pari
    val tulos = lataa(raja) { it.erimielisyydet(a, b, kohde.rajaus, raja) }
    Listasivu("$a – $b") {
        ladattu(tulos) { sivu ->
            otsikko("Kannat erosivat ${sivu.yhteensa.ryhmitelty} äänestyksessä, uusin ensin")
            items(sivu.tulokset) { e -> AanestysRivi(e.aanestys) { Aanipalkki(e.a, a); Aanipalkki(e.b, b) } }
            lisaa(sivu.tulokset.size, sivu.yhteensa) { raja += 50 }
            selite("Katso otsikosta, mitä jaa ja ei tarkoittavat. Jaa ei aina tarkoita esityksen kannattamista.")
        }
    }
}

// Rivit hajosivat

@Composable
fun HajontaNakyma() {
    val malli = LocalMalli.current
    var rajaus by rememberSaveable(stateSaver = rajausTallennin) { mutableStateOf(Aanestysrajaus(kysely = malli.kaynnistys.arvo("kysely") ?: "")) }
    var puolue by rememberSaveable { mutableStateOf<String?>(null) }
    var raja by rememberSaveable { mutableIntStateOf(50) }
    val tulos = lataa(Triple(rajaus, puolue, raja), HAKUVIIVE) { it.hajonnat(rajaus, puolue, raja) to it.aanestyshaunKuvaus(rajaus.kysely) }
    Listasivu("Rivit hajosivat", Hakukentta(rajaus.kysely, "Rajaa aiheeseen") { rajaus = rajaus.copy(kysely = it); raja = 50 }) {
        rajausosio(rajaus) { rajaus = it; raja = 50 }
        item { PuolueValitsin("Ryhmä", "Kaikki ryhmät", puolue) { puolue = it; raja = 50 } }
        ladattu(tulos) { (sivu, ehto) ->
            if (sivu.tulokset.isEmpty()) {
                item { Tyhja("Ei hajontaa", "Näillä rajauksilla yksikään ryhmä ei äänestänyt sekä jaa että ei.") }
                return@ladattu
            }
            otsikko("${sivu.yhteensa.ryhmitelty} tapausta, suurin hajonta ensin${haku(ehto)}")
            items(sivu.tulokset) { h -> AanestysRivi(h.aanestys) { Aanipalkki(h.aanet, h.puolue) } }
            lisaa(sivu.tulokset.size, sivu.yhteensa) { raja += 50 }
            item {
                Laskutapa("Mukana ovat äänestykset, joissa saman ryhmän sisällä annettiin sekä jaa- että ei-ääniä. Järjestys on ryhmän vähemmistöön jääneiden äänten määrä, sitten niiden osuus. Suurissa ryhmissä määrä voi olla suurempi jo ryhmän koon takia. Sama äänestys voi näkyä usean ryhmän kohdalla. Luku ei kerro hajonnan syytä.")
            }
        }
    }
}

// Hallitus ja oppositio

private class Rintamatulos(val sivu: Tulossivu<Rintama>, val kaikki: Int, val ehto: String?, val puoli: Puoli)

@Composable
fun RintamatNakyma() {
    val malli = LocalMalli.current
    var rajaus by rememberSaveable(stateSaver = rajausTallennin) {
        mutableStateOf(Aanestysrajaus(kysely = malli.kaynnistys.arvo("kysely") ?: "", budjetti = false))
    }
    var puoli by rememberSaveable { mutableStateOf(Puoli.hallitus) }
    var raja by rememberSaveable { mutableIntStateOf(50) }
    val tulos = lataa(Triple(rajaus, puoli, raja), HAKUVIIVE) {
        Rintamatulos(it.rintamat(rajaus, puoli, raja), it.aanestykset(rajaus, 0).yhteensa, it.aanestyshaunKuvaus(rajaus.kysely), puoli)
    }
    Listasivu("Hallitus ja oppositio", Hakukentta(rajaus.kysely, "Rajaa aiheeseen") { rajaus = rajaus.copy(kysely = it); raja = 50 }) {
        item { Vaihtopainikkeet(Puoli.entries.map { it to it.nimi }, puoli) { puoli = it; raja = 50 } }
        rajausosio(rajaus) { rajaus = it; raja = 50 }
        ladattu(tulos) { t ->
            val sivu = t.sivu
            if (sivu.tulokset.isEmpty()) {
                item { Tyhja("Ei äänestyksiä", "Näillä rajauksilla ryhmät eivät olleet eri kannoilla.") }
                return@ladattu
            }
            otsikko("${sivu.yhteensa.ryhmitelty} / ${t.kaikki.ryhmitelty} äänestystä, uusin ensin${haku(t.ehto)}")
            items(sivu.tulokset) { r ->
                AanestysRivi(r.aanestys) {
                    Text("${t.puoli.nimi}: jaa ${r.jaa.joinToString()}, ei ${r.ei.joinToString()}", style = MaterialTheme.typography.bodySmall)
                    Aanipalkki(r.hallitus, "Hallitus")
                    Aanipalkki(r.oppositio, "Oppositio")
                }
            }
            lisaa(sivu.tulokset.size, sivu.yhteensa) { raja += 50 }
            item {
                Laskutapa("Rintama rikkoutui, kun saman puolen ryhmistä ainakin yksi äänesti enemmän jaa ja ainakin yksi enemmän ei. Ryhmän sisäiset yksittäiset poikkeamat eivät riitä: ne näkyvät kohdassa Rivit hajosivat. Hallituspuolueet ovat äänestyspäivän hallituksen puolueet: 20.6.2023 alkaen KOK, PS, RKP ja KD, sitä ennen 7.6.2019 alkaen SDP, KESK, VIHR, VAS ja RKP. Mukana eivät ole tätä vanhemmat äänestykset eivätkä 4.–10.12.2019 äänestykset, joihin eduskunta ei ole merkinnyt hallitusryhmiä, koska hallitus oli vaihtumassa. Oppositiopuolueilla ei ole yhteistä ohjelmaa, joten niiden eri kannat ovat tavallisia. Luku ei kerro, miksi ryhmät äänestivät eri tavoin.")
            }
        }
    }
}
