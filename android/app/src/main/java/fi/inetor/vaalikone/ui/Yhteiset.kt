package fi.inetor.vaalikone.ui

import android.content.ActivityNotFoundException
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.core.net.toUri
import fi.inetor.vaalikone.data.*
import java.text.NumberFormat
import java.util.Locale
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

private val suomi = Locale.forLanguageTag("fi-FI")
const val HAKUVIIVE = 250L

val Int.ryhmitelty: String get() = NumberFormat.getIntegerInstance(suomi).format(this)

/** Kokonaisina prosentteina. */
val Double.prosentti: String get() = NumberFormat.getPercentInstance(suomi).format(this)

/** 0 % ja 100 % vain kun ne pitävät tarkasti paikkansa. */
val Osuus.prosentti: String
    get() = if (osumat in 1..<kaikki && (arvo < 0.005 || arvo >= 0.995)) {
        NumberFormat.getPercentInstance(suomi).apply { minimumFractionDigits = 1; maximumFractionDigits = 1 }.format(arvo.coerceIn(0.001, 0.999))
    } else arvo.prosentti
val Osuus.luvut: String get() = "${osumat.ryhmitelty} / ${kaikki.ryhmitelty}"

/** Suurella tekstillä rinnakkaiset asiat menevät allekkain. */
val suuriTeksti: Boolean @Composable get() = LocalDensity.current.fontScale >= 1.5f

/** Ahtaisiin nimiöihin, joiden tieto on muualla näkymässä täysikokoisena. */
@Composable
fun RajattuTekstikoko(sisalto: @Composable () -> Unit) {
    val tiheys = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(tiheys.density, tiheys.fontScale.coerceAtMost(1.15f)), content = sisalto)
}

// Lataus

private data class Ladattu(val avain: Any, val tulos: Result<Any?>)

/**
 * Lataa arvon aina, kun avain vaihtuu. Vanha tulos jää näkyviin, kunnes uusi on valmis. Kirjoitettaessa
 * `viive` odottaa hetken, ettei jokaisesta kirjaimesta tule omaa hakua.
 */
@Composable
fun <T> lataa(avain: Any, viive: Long = 0, nimi: String = "sisalto", hae: suspend (Kanta) -> T): Result<T>? {
    val kanta = LocalAineisto.current.kanta
    val muisti = LocalSivumuisti.current
    var tila by remember { mutableStateOf(muisti[nimi] as Ladattu?) }
    LaunchedEffect(avain) {
        if (tila?.avain == avain) return@LaunchedEffect
        if (tila != null) delay(viive)
        val tulos = try {
            Result.success(hae(kanta))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Result.failure(e)
        }
        tila = Ladattu(avain, tulos).also { muisti[nimi] = it }
    }
    @Suppress("UNCHECKED_CAST")
    return tila?.tulos as Result<T>?
}

fun <T> LazyListScope.ladattu(tulos: Result<T>?, sisalto: LazyListScope.(T) -> Unit) {
    if (tulos == null) {
        item { Box(Modifier.fillMaxWidth().padding(32.dp), Alignment.Center) { CircularProgressIndicator() } }
    } else {
        tulos.onSuccess { sisalto(it) }
            .onFailure { item { Tyhja("Aineiston lukeminen epäonnistui", it.localizedMessage ?: "") } }
    }
}

// Sivun runko

class Hakukentta(val teksti: String, val vihje: String, val muuta: (String) -> Unit)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Sivu(
    otsikko: String, haku: Hakukentta? = null, toiminnot: @Composable RowScope.() -> Unit = {},
    alapalkki: @Composable () -> Unit = {}, sisalto: @Composable (PaddingValues) -> Unit,
) {
    val malli = LocalMalli.current
    val juuressa = malli.pino().isEmpty()
    Scaffold(
        topBar = {
            Column(Modifier.background(MaterialTheme.colorScheme.surface)) {
                TopAppBar(
                    title = { Text(otsikko, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.semantics { heading() }) },
                    navigationIcon = {
                        if (!juuressa) IconButton(onClick = malli::takaisin) { Icon(Icons.AutoMirrored.Outlined.ArrowBack, "Takaisin") }
                    },
                    actions = {
                        toiminnot()
                        if (juuressa) IconButton(onClick = { malli.avaa(Kohde.Tietoja) }) { Icon(Icons.Outlined.Info, "Tietoja") }
                    },
                )
                if (haku != null) Hakurivi(haku)
            }
        },
        bottomBar = alapalkki,
        contentWindowInsets = WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal),
        content = sisalto,
    )
}

/** Sivu, jonka sisältö on yksi laiska lista. Leveällä näytöllä rivit eivät veny luettavaa leveämmiksi. */
@Composable
fun Listasivu(
    otsikko: String, haku: Hakukentta? = null, sisalto: LazyListScope.() -> Unit,
) = Sivu(otsikko, haku) { reunat ->
    Box(Modifier.fillMaxSize().padding(reunat), Alignment.TopCenter) {
        LazyColumn(Modifier.widthIn(max = 720.dp).fillMaxHeight(), rememberLazyListState(), PaddingValues(bottom = 24.dp), content = sisalto)
    }
}

@Composable
private fun Hakurivi(haku: Hakukentta) {
    val kohdistus = LocalFocusManager.current
    Box(Modifier.fillMaxWidth().padding(start = 16.dp, end = 16.dp, bottom = 8.dp), Alignment.Center) {
        OutlinedTextField(
            haku.teksti, haku.muuta, Modifier.widthIn(max = 688.dp).fillMaxWidth(), singleLine = true, shape = CircleShape,
            placeholder = { Text(haku.vihje, maxLines = 1, overflow = TextOverflow.Ellipsis) }, leadingIcon = { Icon(Icons.Outlined.Search, null) },
            trailingIcon = { if (haku.teksti.isNotEmpty()) IconButton(onClick = { haku.muuta("") }) { Icon(Icons.Outlined.Close, "Tyhjennä") } },
            keyboardOptions = KeyboardOptions(KeyboardCapitalization.None, autoCorrectEnabled = false, imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { kohdistus.clearFocus() }),
        )
    }
}

@Composable
fun Tyhja(otsikko: String, kuvaus: String) = Column(
    Modifier.fillMaxWidth().padding(32.dp), Arrangement.spacedBy(8.dp), Alignment.CenterHorizontally,
) {
    Text(otsikko, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
    Toissijainen(kuvaus, keskita = true)
}

@Composable
fun Toissijainen(teksti: String, modifier: Modifier = Modifier, keskita: Boolean = false) = Text(
    teksti, modifier, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium,
    textAlign = if (keskita) TextAlign.Center else null,
)

@Composable
fun Pieni(teksti: String, modifier: Modifier = Modifier) =
    Text(teksti, modifier, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall)

fun LazyListScope.otsikko(teksti: String) = item { Osiootsikko(teksti) }

@Composable
fun Osiootsikko(teksti: String) = Text(
    teksti, Modifier.padding(start = 16.dp, end = 16.dp, top = 24.dp, bottom = 8.dp).semantics { heading() },
    style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.primary,
)

fun LazyListScope.selite(teksti: String) = item { Pieni(teksti, Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }

@Composable
fun AineistonPaiva() {
    val t = LocalAineisto.current.kanta.tiedot
    Pieni("Aineisto: äänestykset ${t.viimeisinAanestys} asti. Sovellus ei anna äänestyssuositusta.", Modifier.padding(16.dp))
}

/** Lyhyt selitys siitä, miten näkymän luvut on laskettu. */
@Composable
fun Laskutapa(teksti: String, otsikko: String = "Näin luku on laskettu") = Column(
    Modifier.padding(horizontal = 16.dp, vertical = 8.dp).fillMaxWidth()
        .background(MaterialTheme.colorScheme.surfaceContainer, RoundedCornerShape(12.dp)).padding(16.dp).semantics(mergeDescendants = true) {},
    Arrangement.spacedBy(4.dp),
) {
    Text(otsikko, style = MaterialTheme.typography.labelLarge)
    Pieni(teksti)
}

// Rivit

@Composable
fun Rivi(paina: (() -> Unit)? = null, kaytossa: Boolean = true, viiva: Boolean = true, sisalto: @Composable ColumnScope.() -> Unit) {
    val painettava = if (paina != null) Modifier.clickable(enabled = kaytossa, onClick = paina)
        else Modifier.semantics(mergeDescendants = true) {}
    Column(painettava) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), Arrangement.spacedBy(4.dp), content = sisalto)
            if (paina != null && kaytossa) Icon(
                Icons.AutoMirrored.Outlined.KeyboardArrowRight, null, Modifier.padding(start = 8.dp), MaterialTheme.colorScheme.outline,
            )
        }
        if (viiva) HorizontalDivider(Modifier.padding(start = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
    }
}

@Composable
fun Tietorivi(nimi: String, arvo: String) = Rivi {
    if (suuriTeksti) { Text(nimi); Toissijainen(arvo) } else Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        Text(nimi, Modifier.weight(1f))
        Text(arvo, Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.End)
    }
}

@Composable
fun Painikerivi(teksti: String, vaarallinen: Boolean = false, paina: () -> Unit) = TextButton(
    paina, Modifier.padding(horizontal = 4.dp),
    colors = if (vaarallinen) ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error) else ButtonDefaults.textButtonColors(),
) { Text(teksti) }

/** Avaa osoitteen selaimeen. */
@Composable
fun rememberSelain(): (String) -> Unit {
    val konteksti = LocalContext.current
    return remember(konteksti) {
        { osoite ->
            try {
                konteksti.startActivity(Intent(Intent.ACTION_VIEW, osoite.toUri()))
            } catch (_: ActivityNotFoundException) {
                android.widget.Toast.makeText(konteksti, "Puhelimessa ei ole selainta", android.widget.Toast.LENGTH_SHORT).show()
            }
        }
    }
}

@Composable
fun Linkki(teksti: String, osoite: String, modifier: Modifier = Modifier.padding(horizontal = 4.dp)) {
    val avaa = rememberSelain()
    TextButton({ avaa(osoite) }, modifier) {
        Icon(Icons.AutoMirrored.Outlined.OpenInNew, null, Modifier.size(18.dp))
        Spacer(Modifier.width(8.dp))
        Text(teksti)
    }
}

/** Äänestyksen tulossivu eduskunnan sivustolla. Jos sivu avaisi väärän äänestyksen, vain numero. */
@Composable
fun Eduskuntalinkki(aanestys: Aanestys) {
    val lahde = aanestys.lahde
    if (lahde != null) Linkki("Avaa eduskunnan tulossivu", lahde) else Tietorivi("Eduskunnan äänestysnumero", aanestys.istuntonumero)
}

/** Osumat lihavoituna ja taustavärjättynä. */
@Composable
fun korostettu(palat: List<Pala>): AnnotatedString {
    val tyyli = SpanStyle(fontWeight = FontWeight.SemiBold, background = LocalAanivarit.current.osuma)
    return remember(palat, tyyli) { buildAnnotatedString { for (p in palat) if (p.osuma) withStyle(tyyli) { append(p.teksti) } else append(p.teksti) } }
}

@Composable
fun korostettu(teksti: String, termit: List<String>): AnnotatedString = korostettu(remember(teksti, termit) {
    buildList {
        var kohta = 0
        for (osuma in Hakusanat.osumat(teksti, termit)) {
            if (osuma.first < kohta) continue
            add(Pala(teksti.substring(kohta, osuma.first), false))
            add(Pala(teksti.substring(osuma), true))
            kohta = osuma.last + 1
        }
        add(Pala(teksti.substring(kohta), false))
    }
})

@Composable
fun DokumenttiRivi(dokumentti: Dokumentti, kohta: List<Pala> = emptyList(), termit: List<String> = emptyList()) {
    val malli = LocalMalli.current
    Rivi({ malli.avaa(Kohde.Lukeminen(dokumentti, termit)) }) {
        Pieni(listOfNotNull(dokumentti.puolue, dokumentti.tyypinNimi, dokumentti.vuosi?.toString()).joinToString(" · "))
        Text(dokumentti.otsikko, style = MaterialTheme.typography.titleSmall, maxLines = 4, overflow = TextOverflow.Ellipsis)
        if (kohta.isNotEmpty()) Text(korostettu(kohta), style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
fun AanestysRivi(aanestys: Aanestys, lisa: @Composable ColumnScope.() -> Unit) {
    val malli = LocalMalli.current
    Rivi({ malli.avaa(Kohde.Aanestystulos(aanestys)) }) {
        Pieni(listOfNotNull(aanestys.paiva, aanestys.asiakirja).joinToString(" · "))
        Text(aanestys.otsikko, style = MaterialTheme.typography.titleSmall, maxLines = 5, overflow = TextOverflow.Ellipsis)
        Text(aanestys.asia, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodySmall,
            maxLines = 3, overflow = TextOverflow.Ellipsis)
        lisa()
    }
}

/** Nimi, lukumäärät ja prosentti: rinnakkain, suurella tekstillä allekkain. */
@Composable
fun Lukurivi(nimi: String, osuus: Osuus, korosta: Boolean = false) {
    val paino = if (korosta) FontWeight.SemiBold else null
    if (suuriTeksti) {
        Text(nimi, fontWeight = paino)
        Pieni(osuus.luvut)
        Text(osuus.prosentti, fontWeight = FontWeight.SemiBold)
    } else Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(nimi, Modifier.weight(1f), fontWeight = paino)
        Pieni(osuus.luvut)
        Text(osuus.prosentti, fontWeight = FontWeight.SemiBold)
    }
}

/** Jaa- ja ei-äänet palkkina ja aina myös lukuina. */
@Composable
fun Aanipalkki(aanet: Aanimaarat, nimi: String? = null) = Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
    val tyyli = MaterialTheme.typography.bodySmall
    val suuri = suuriTeksti
    if (suuri && nimi != null) Text(nimi, style = tyyli, fontWeight = FontWeight.SemiBold)
    Row(Modifier.fillMaxWidth(), Arrangement.spacedBy(8.dp)) {
        if (!suuri) Text(nimi ?: "", Modifier.weight(1f), style = tyyli, fontWeight = FontWeight.SemiBold)
        Text("Jaa ${aanet.jaa}", style = tyyli)
        Text("Ei ${aanet.ei}", style = tyyli)
    }
    Row(Modifier.fillMaxWidth().height(8.dp).clip(RoundedCornerShape(3.dp)), Arrangement.spacedBy(2.dp)) {
        val varit = LocalAanivarit.current
        if (aanet.jaa > 0) Box(Modifier.weight(aanet.jaa.toFloat()).fillMaxHeight().background(varit.jaa))
        if (aanet.ei > 0) Box(Modifier.weight(aanet.ei.toFloat()).fillMaxHeight().background(varit.ei))
        if (aanet.jaa + aanet.ei == 0) Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceVariant))
    }
}

/** Palkin täysi pituus vastaa osuutta `enintaan`. */
@Composable
fun Osuuspalkki(osuus: Double, enintaan: Double = 1.0) = Box(
    Modifier.fillMaxWidth().height(8.dp).clip(CircleShape).background(MaterialTheme.colorScheme.surfaceVariant),
) {
    val osa = if (enintaan > 0) (osuus / enintaan).coerceIn(0.0, 1.0).toFloat() else 0f
    Box(Modifier.fillMaxWidth(osa).fillMaxHeight().clip(CircleShape).background(LocalAanivarit.current.jaa))
}

/** "Näytä lisää", kun osumia on enemmän kuin ladattu. */
fun LazyListScope.lisaa(naytetty: Int, yhteensa: Int, nayta: () -> Unit) {
    if (naytetty < yhteensa) item { Painikerivi("Näytä lisää (${(yhteensa - naytetty).ryhmitelty} jäljellä)", paina = nayta) }
}

// Valinnat

/** Rivi, josta aukeaa valintalista. */
@Composable
fun <T> Valitsin(otsikko: String, vaihtoehdot: List<Pair<T, String>>, valittu: T, valitse: (T) -> Unit) {
    var auki by rememberSaveable { mutableStateOf(false) }
    val nimi = vaihtoehdot.find { it.first == valittu }?.second ?: ""
    Column(Modifier.clickable(role = Role.DropdownList) { auki = true }) {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Pieni(otsikko)
                Text(nimi)
            }
            Icon(Icons.Outlined.ArrowDropDown, null)
        }
        HorizontalDivider(Modifier.padding(start = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
    }
    if (auki) AlertDialog(
        onDismissRequest = { auki = false }, title = { Text(otsikko) },
        confirmButton = { TextButton({ auki = false }) { Text("Sulje") } },
        text = {
            LazyColumn(Modifier.selectableGroup()) {
                items(vaihtoehdot) { (arvo, teksti) ->
                    Valintarivi(teksti, arvo == valittu) { valitse(arvo); auki = false }
                }
            }
        },
    )
}

@Composable
fun PuolueValitsin(otsikko: String, kaikki: String, valittu: String?, valitse: (String?) -> Unit) {
    val puolueet = lataa(Unit, nimi = "puolueet") { it.puolueet() }?.getOrNull() ?: emptyList()
    Valitsin(otsikko, listOf<Pair<String?, String>>(null to kaikki) + puolueet.map { it.lyhenne to "${it.nimi} (${it.lyhenne})" }, valittu, valitse)
}

@Composable
fun Kytkin(teksti: String, paalla: Boolean, muuta: (Boolean) -> Unit) = Row(
    Modifier.fillMaxWidth().toggleable(paalla, role = Role.Switch, onValueChange = muuta).padding(horizontal = 16.dp, vertical = 8.dp),
    Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
) {
    Text(teksti, Modifier.weight(1f))
    Switch(paalla, null)
}

/** Yksi valinta muutamasta: vierekkäin, suurella tekstillä allekkain. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T> Vaihtopainikkeet(vaihtoehdot: List<Pair<T, String>>, valittu: T, valitse: (T) -> Unit) {
    if (suuriTeksti) Column(Modifier.selectableGroup()) {
        for ((arvo, nimi) in vaihtoehdot) Valintarivi(nimi, arvo == valittu, Modifier.padding(horizontal = 16.dp)) { valitse(arvo) }
    } else SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        vaihtoehdot.forEachIndexed { i, (arvo, nimi) ->
            SegmentedButton(arvo == valittu, { valitse(arvo) }, SegmentedButtonDefaults.itemShape(i, vaihtoehdot.size)) { Text(nimi) }
        }
    }
}

@Composable
private fun Valintarivi(teksti: String, valittu: Boolean, modifier: Modifier = Modifier, valitse: () -> Unit) = Row(
    Modifier.fillMaxWidth().selectable(valittu, role = Role.RadioButton, onClick = valitse).then(modifier).heightIn(min = 48.dp).padding(vertical = 8.dp),
    Arrangement.spacedBy(12.dp), Alignment.CenterVertically,
) {
    RadioButton(valittu, null)
    Text(teksti)
}

@Composable
fun Kuvallinen(kuva: ImageVector, teksti: String) = Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    Icon(kuva, null, Modifier.size(20.dp), MaterialTheme.colorScheme.onSurfaceVariant)
    Pieni(teksti)
}
