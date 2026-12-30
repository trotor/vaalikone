package fi.inetor.vaalikone.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.Aineisto
import fi.inetor.vaalikone.SovellusMalli
import fi.inetor.vaalikone.data.*
import kotlinx.serialization.Serializable

enum class Valilehti(val nimi: String, val kuva: ImageVector) {
    tutki("Tutki", Icons.Outlined.BarChart), haku("Haku", Icons.Outlined.Search), puolueet("Puolueet", Icons.Outlined.Groups),
    aanestykset("Äänestykset", Icons.Outlined.HowToVote), kysely("Kysely", Icons.Outlined.Checklist),
}

@Serializable
sealed interface Kohde {
    @Serializable data object Lupaus : Kohde
    @Serializable data object AiheAjassa : Kohde
    @Serializable data object Parit : Kohde
    @Serializable data object Hajonta : Kohde
    @Serializable data object Rintamat : Kohde
    @Serializable data object Vertailu : Kohde
    @Serializable data object Tietoja : Kohde
    @Serializable data class Puheenvuorot(val ehto: Hakuehto, val puolue: String? = null, val vuosi: Int? = null) : Kohde
    @Serializable data class Erimielisyydet(val pari: Puoluepari, val rajaus: Aanestysrajaus) : Kohde
    @Serializable data class Lukeminen(val dokumentti: Dokumentti, val termit: List<String> = emptyList()) : Kohde
    @Serializable data class Aanestystulos(val aanestys: Aanestys) : Kohde
    @Serializable data class PuolueenDokumentit(val puolue: Puolue) : Kohde
    @Serializable data class Kyselysivu(val id: String) : Kohde
    @Serializable data class Perustelut(val kysely: String, val puolue: String) : Kohde

    companion object {
        fun kokeiluun(nimi: String): Kohde? = mapOf(
            "lupaus" to Lupaus, "aihe" to AiheAjassa, "parit" to Parit, "hajonta" to Hajonta, "rintamat" to Rintamat,
            "vertailu" to Vertailu, "tietoja" to Tietoja,
        )[nimi]
    }
}

val LocalMalli = staticCompositionLocalOf<SovellusMalli> { error("malli puuttuu") }
val LocalAineisto = staticCompositionLocalOf<Aineisto> { error("aineisto puuttuu") }
val LocalSivumuisti = staticCompositionLocalOf<MutableMap<String, Any>> { error("sivumuisti puuttuu") }

@Composable
fun Juuri(malli: SovellusMalli) = Teema {
    Surface(Modifier.fillMaxSize()) {
        val aineisto = malli.aineisto
        when {
            aineisto == null -> Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
            aineisto.isFailure -> Box(Modifier.fillMaxSize().safeDrawingPadding(), Alignment.Center) {
                Tyhja("Aineisto puuttuu", aineisto.exceptionOrNull()?.localizedMessage ?: "Aineistoa ei voitu avata.")
            }
            else -> CompositionLocalProvider(LocalMalli provides malli, LocalAineisto provides aineisto.getOrThrow()) { Runko(malli) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Runko(malli: SovellusMalli) = BoxWithConstraints {
    val nappaimisto = WindowInsets.isImeVisible
    if (maxWidth >= 600.dp) {
        Row {
            NavigationRail(Modifier.fillMaxHeight()) {
                Spacer(Modifier.weight(1f))
                for (v in Valilehti.entries) NavigationRailItem(
                    selected = v == malli.valilehti, onClick = { malli.valitse(v) },
                    icon = { Icon(v.kuva, null) }, label = { Valilehtinimi(v.nimi) },
                )
                Spacer(Modifier.weight(1f))
            }
            Box(Modifier.weight(1f).windowInsetsPadding(WindowInsets.navigationBars.only(WindowInsetsSides.Bottom)).imePadding()) { Sivut(malli) }
        }
    } else {
        Column {
            Box(Modifier.weight(1f).then(if (nappaimisto) Modifier.imePadding() else Modifier)) { Sivut(malli) }
            if (!nappaimisto) NavigationBar {
                for (v in Valilehti.entries) NavigationBarItem(
                    selected = v == malli.valilehti, onClick = { malli.valitse(v) },
                    icon = { Icon(v.kuva, null) }, label = { Valilehtinimi(v.nimi) },
                )
            }
        }
    }
}

/** Viisi nimeä mahtuu vierekkäin vain rajatulla tekstikoolla. Kuvake ja sivun otsikko kertovat saman. */
@Composable
private fun Valilehtinimi(nimi: String) = RajattuTekstikoko { Text(nimi, maxLines = 1, softWrap = false, overflow = TextOverflow.Visible) }

@Composable
private fun Sivut(malli: SovellusMalli) {
    val tilat = rememberSaveableStateHolder()
    DisposableEffect(malli) {
        malli.poistuneet = tilat::removeState
        onDispose { malli.poistuneet = {} }
    }
    val pino = malli.pino()
    BackHandler(pino.isNotEmpty() || malli.valilehti != Valilehti.tutki) {
        if (pino.isNotEmpty()) malli.takaisin() else malli.valitse(Valilehti.tutki)
    }
    val merkinta = pino.lastOrNull()
    val avain = merkinta?.id?.toString() ?: malli.valilehti.name
    tilat.SaveableStateProvider(avain) {
        CompositionLocalProvider(LocalSivumuisti provides malli.sivumuisti(avain)) {
            if (merkinta == null) Etusivu(malli.valilehti) else Avattu(merkinta.kohde)
        }
    }
}

@Composable
private fun Etusivu(valilehti: Valilehti) = when (valilehti) {
    Valilehti.tutki -> TutkiNakyma()
    Valilehti.haku -> HakuNakyma()
    Valilehti.puolueet -> PuolueetNakyma()
    Valilehti.aanestykset -> AanestyksetNakyma()
    Valilehti.kysely -> KyselytNakyma()
}

@Composable
private fun Avattu(kohde: Kohde) = when (kohde) {
    Kohde.Lupaus -> LupausNakyma()
    Kohde.AiheAjassa -> AiheNakyma()
    Kohde.Parit -> ParitNakyma()
    Kohde.Hajonta -> HajontaNakyma()
    Kohde.Rintamat -> RintamatNakyma()
    Kohde.Vertailu -> VertailuNakyma()
    Kohde.Tietoja -> TietojaNakyma()
    is Kohde.Puheenvuorot -> PuheenvuorotNakyma(kohde)
    is Kohde.Erimielisyydet -> ErimielisyydetNakyma(kohde)
    is Kohde.Lukeminen -> LukuNakyma(kohde)
    is Kohde.Aanestystulos -> AanestysNakyma(kohde.aanestys)
    is Kohde.PuolueenDokumentit -> PuolueNakyma(kohde.puolue)
    is Kohde.Kyselysivu -> KyselySivu(kohde.id)
    is Kohde.Perustelut -> PerusteluNakyma(kohde)
}
