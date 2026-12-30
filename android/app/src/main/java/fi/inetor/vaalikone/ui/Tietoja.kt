package fi.inetor.vaalikone.ui

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import fi.inetor.vaalikone.BuildConfig

/** Inetorin yhteinen palautelomake, sama kuin muissa Inetorin sovelluksissa. */
private const val PALAUTE = "https://inetor.fi/feedback/?app=vaalikone&v=${BuildConfig.VERSION_NAME}&p=android&lang=fi"
private const val TIETOSUOJA = "https://inetor.fi/vaalikone/privacy.html"

private fun LazyListScope.teksti(teksti: String, korosta: Boolean = false) = item {
    Text(teksti, Modifier.padding(horizontal = 16.dp, vertical = 6.dp), fontWeight = if (korosta) FontWeight.SemiBold else null)
}

/** Samat tekstit kuin iOS:n TietojaNakyma. */
@Composable
fun TietojaNakyma() {
    val t = LocalAineisto.current.kanta.tiedot
    Listasivu("Tietoja") {
        otsikko("Mikä tämä on")
        teksti("Louhi Vaalikoneella voit louhia suomalaista poliittista aineistoa: puolueiden ohjelmia, vaihtoehtobudjetteja, ryhmäpuheenvuoroja ja eduskunnan äänestyksiä.")
        teksti("Sovellus ei anna äänestyssuositusta eikä arvioi puolueita. Se näyttää lähteet ja laskelmia niistä. Tulkinta jää sinulle.", korosta = true)
        teksti("Tämä ei ole eduskunnan, minkään viranomaisen eikä puolueen sovellus. Äänestystiedot ovat eduskunnan avoimesta datasta ja ohjelmat puolueiden julkaisemista asiakirjoista.")
        item { Linkki("Eduskunnan avoin data", "https://avoindata.eduskunta.fi/") }
        otsikko("Aineisto")
        item {
            Tietorivi("Äänestykset asti", t.viimeisinAanestys)
            Tietorivi("Aineisto koottu", t.luotu)
            Tietorivi("Dokumentteja", t.dokumentteja.ryhmitelty)
            Tietorivi("Äänestyksiä", t.aanestyksia.ryhmitelty)
        }
        otsikko("Tarkistettavuus")
        teksti("Dokumenteista on linkki alkuperäiseen lähteeseen ja äänestyksistä eduskunnan tulossivulle, joten voit tarkistaa itse, mihin tieto perustuu. Noin joka kymmenennestä äänestyksestä näkyy vain asiakirjan tunnus ja äänestysnumero, koska eduskunnan sivu avaisi niistä väärän äänestyksen.")
        otsikko("Rajoitukset")
        teksti("Aineisto ei ole täydellinen. Kun puolueelta ei löydy osumaa, se ei tarkoita, ettei puolueella ole kantaa.")
        teksti("Haku etsii sanojen alkuja, joten yhdyssanan jälkiosa ei osu: ”voima” ei löydä sanaa ”ydinvoima”. PDF-tiedostoista luetuissa teksteissä tavutetut sanat voivat jäädä löytymättä.")
        otsikko("Tietosuoja")
        teksti("Haut ja laskelmat tehdään puhelimessa. Sovellus hakee kyselyjen väitteet Inetorin palvelimelta, mutta vastauksesi ja tuloksesi eivät lähde puhelimesta. Vastaukset tallennetaan puhelimeen, eivätkä ne tule varmuuskopioon. Lähdelinkit avautuvat selaimeen.")
        item { Linkki("Tietosuojaseloste", TIETOSUOJA) }
        otsikko("Palaute")
        item { Linkki("Anna palautetta", PALAUTE) }
        selite("Avaa Inetorin palautelomakkeen selaimeen. Osoitteessa on vain sovelluksen nimi ja versio, alusta ja kieli.")
        item {
            Tietorivi("Versio", "${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
            Tietorivi("Tekijä", "Tero Rönkkö")
            Tietorivi("Julkaisija", "Inetor Oy")
        }
    }
}
