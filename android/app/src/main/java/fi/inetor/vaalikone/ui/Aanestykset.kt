package fi.inetor.vaalikone.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.data.*

@Composable
fun AanestyksetNakyma() {
    val malli = LocalMalli.current
    var kysely by rememberSaveable { mutableStateOf(malli.kaynnistys.arvo("kysely") ?: "") }
    var raja by rememberSaveable { mutableIntStateOf(50) }
    val tulos = lataa(kysely to raja, HAKUVIIVE) { it.aanestykset(Aanestysrajaus(Kausi.kaikki, kysely), raja) to it.aanestyshaunKuvaus(kysely) }
    Listasivu("Äänestykset", Hakukentta(kysely, "Hae asiasta tai tunnuksella") { kysely = it; raja = 50 }) {
        ladattu(tulos) { (sivu, ehto) ->
            if (sivu.tulokset.isEmpty()) {
                item { Tyhja("Ei äänestyksiä", "Haku etsii asian ja äänestyksen otsikoista. Kokeile toista sanaa tai asiakirjan tunnusta, esimerkiksi HE 113/2025.") }
                return@ladattu
            }
            otsikko("${sivu.yhteensa.ryhmitelty} äänestystä, uusin ensin${if (ehto == null) "" else ", haku $ehto"}")
            items(sivu.tulokset) { a -> AanestysRivi(a) { Aanipalkki(a.tulos) } }
            lisaa(sivu.tulokset.size, sivu.yhteensa) { raja += 50 }
            item { AineistonPaiva() }
        }
    }
}

@Composable
fun AanestysNakyma(aanestys: Aanestys) {
    val ryhmat = lataa(aanestys.id) { it.ryhmat(aanestys.id) }
    val varit = LocalAanivarit.current
    Listasivu("Äänestys") {
        otsikko("Asia")
        item {
            Rivi { Text(aanestys.asia) }
            aanestys.asiakirja?.let { Tietorivi("Asiakirja", it) }
            aanestys.vaihe?.let { Tietorivi("Käsittelyvaihe", it) }
            Tietorivi("Päivä", aanestys.paiva)
            Eduskuntalinkki(aanestys)
        }
        otsikko("Mistä äänestettiin")
        item {
            val v = aanestys.vaihtoehdot
            if (v == null) Rivi { Text(aanestys.otsikko, fontWeight = FontWeight.SemiBold) } else {
                Vaihtoehto("Jaa", v.first, varit.jaa)
                Vaihtoehto("Ei", v.second, varit.ei)
            }
        }
        selite("Jaa ei aina tarkoita asian kannattamista: vastakkain voi olla kaksi muutosehdotusta tai lausumaa.")
        otsikko("Tulos")
        item {
            val t = aanestys.tulos
            Rivi { Aanipalkki(t, if (t.jaa == t.ei) "Äänet menivät tasan" else if (t.jaa > t.ei) "Jaa voitti" else "Ei voitti") }
            Tietorivi("Tyhjää", t.tyhja.toString())
            Tietorivi("Poissa", t.poissa.toString())
        }
        otsikko("Ryhmien äänet")
        ladattu(ryhmat) { r ->
            items(r) {
                Rivi {
                    Aanipalkki(it.aanet, it.puolue ?: it.nimi)
                    Pieni("Tyhjää ${it.aanet.tyhja}, poissa ${it.aanet.poissa}")
                }
            }
        }
    }
}

@Composable
private fun Vaihtoehto(nimi: String, teksti: String, vari: Color) = Rivi {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.padding(top = 5.dp).size(14.dp).background(vari, RoundedCornerShape(3.dp)))
        Text(buildAnnotatedString { withStyle(SpanStyle(fontWeight = FontWeight.Bold)) { append("$nimi: ") }; append(teksti) })
    }
}
