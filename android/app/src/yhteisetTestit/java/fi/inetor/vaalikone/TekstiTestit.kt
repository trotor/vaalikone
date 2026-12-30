package fi.inetor.vaalikone

import fi.inetor.vaalikone.data.*
import org.junit.Assert.*
import org.junit.Test

/** Samat tapaukset kuin iOS:n HakusanatTests, LukutekstiTests ja OtteetTests. Ajetaan JVM:ssä ja laitteella. */
class TekstiTestit {
    @Test fun samatSanatKuinPalvelimella() {
        // Odotusarvot on ajettu Pythonin search_terms-funktiolla
        mapOf(
            "ydinvoima" to listOf("ydinv"), "Mitä mieltä SDP on ydinvoimasta?" to listOf("mielt", "sdp", "ydinvoim"),
            "EU ja eu" to listOf("eu"), "PS KD verotus" to listOf("ps", "kd", "verot"),
            "vaihtoehtobudjetissa suojaosasta" to listOf("vaihtoehtobudjet", "suojaos"),
            "\"ydin* AND (NEAR OR" to listOf("ydin", "and", "near", "or"), "2027 budjetti" to listOf("2027", "budje"),
            "a b c" to emptyList(), "sää SÄÄ" to listOf("sää"),
            "maahanmuutto työ perhe koulu terveys vero ilmasto velka eläke" to
                listOf("maahanmu", "työ", "perhe", "koulu", "terve", "vero", "ilmas", "velka"),
            "sosiaali- ja terveyspalvelut" to listOf("sosia", "terveyspalv"), "🙂 ☢️" to emptyList(),
            "½ talous" to listOf("talou"), "HE 113/2025 vp" to listOf("he", "113", "2025"),
            "___ foo_bar" to listOf("foo", "bar"), "sa\u0308a\u0308" to listOf("sää"),
        ).forEach { (kysely, odotus) -> assertEquals(kysely, odotus, Hakusanat.vartalot(kysely)) }
    }

    @Test fun portaatTarkimmastaValjimpaan() {
        val portaat = Hakusanat.portaat("Perintövero ja sää", true)
        assertEquals(listOf("perintöver* ja sää*", "perintö* ja sää*", "perintöver* tai sää*"), portaat.map { it.kuvaus })
        assertEquals("\"perintöver\"* AND \"sää\"*", portaat[0].fts)
        assertEquals(2, Hakusanat.portaat("Perintövero ja sää", false).size)
    }

    @Test fun osumatSananAlusta() {
        val t = "Ydinvoima, pienydinvoima ja YDINVOIMALA"
        assertEquals(listOf("Ydinvoima", "YDINVOIMALA"), Hakusanat.osumat(t, listOf("ydinv")).map { t.substring(it) })
    }

    @Test fun lukuteksti() {
        val luku = Lukuteksti("Otsikko\nEnsimmäinen rivi\n  jatkuu tavu-\nviivalla.\n\nToinen.", listOf("jatku"))
        assertEquals(listOf("Otsikko", "Ensimmäinen rivi jatkuu tavu- viivalla.", "Toinen."), luku.kappaleet.map { it.teksti })
        assertEquals(listOf(1), luku.osumat)
        val pitka = List(200) { "Tämä on virke numero yksi." }.joinToString(" ")
        val osat = Lukuteksti(pitka, emptyList()).kappaleet
        assertTrue(osat.size > 5 && osat.joinToString(" ") { it.teksti } == pitka)
        val alku = Lukuteksti("Vero.\nMuuta.\nVero ja työ.\nTyö.", listOf("vero", "työ"))
        assertEquals(listOf(0, 2, 3) to 1, alku.osumat to alku.alku)
        assertTrue(Lukuteksti("", listOf("a")).kappaleet.isEmpty())
    }

    private fun otteet(teksti: String, vararg termit: String, kaikki: Boolean = false) =
        Otteet.etsi(teksti, Hakuehto(termit.toList(), kaikki)).map { ote -> ote.joinToString("") { it.teksti } }

    @Test fun ymparoivatVirkkeetMukana() = assertEquals(
        listOf("Oikeisto väittää muuta. Työttömyysturvaa tulisi heikentää. Emme hyväksy sitä."),
        otteet("Alku on tässä. Oikeisto väittää muuta. Työttömyysturvaa tulisi heikentää. Emme hyväksy sitä. Loppu.", "työttömyysturva"),
    )

    @Test fun rivinvaihdotJaTavutusPoistetaan() = assertEquals(
        listOf("Sitoudumme antamaan turvallisuusehdot täyttäville ydinvoimahankkeille luvan maa- ja metsätalouden rinnalla."),
        otteet("Sitoudumme antamaan turvalli\u00AD\nsuusehdot täyttä-\nville ydinvoima-\nhankkeille luvan maa-\nja metsätalouden rinnalla.", "ydinvoim"),
    )

    @Test fun luettelomerkkiJaTyhjaRiviKatkaisevat() {
        assertEquals(listOf("Lisäämme ydinvoimaa Suomeen jo ensi vuonna"),
            otteet("Aivan toinen asia on tässä näin.\n\n• Lisäämme ydinvoimaa Suomeen jo ensi vuonna • Kolmas asia", "ydinvoim"))
        assertTrue(otteet("Ydinvoima 12", "ydinvoim").isEmpty())
    }

    @Test fun fraasiJaKaikkiSanat() {
        val t = "Vahvistamme ammatillista koulutusta koko maassa nyt."
        assertEquals(1, otteet(t, "ammatillista koulutus").size)
        assertTrue(otteet(t, "ammatillista maa").isEmpty())
        assertEquals(1, otteet(t, "ammatillis", "maassa", kaikki = true).size)
        assertTrue(otteet(t, "ammatillis", "puuttuu", kaikki = true).isEmpty())
    }

    @Test fun tavoitteetEnsinJaSisallysluetteloPois() = assertEquals(
        listOf("Ydinvoimaa on lisättävä Suomessa heti ensi vuonna.", "Ydinvoima on osa Suomen sähköntuotantoa jo nyt."),
        otteet("Ydinvoima on osa Suomen sähköntuotantoa jo nyt.\n\nYdinvoimaa on lisättävä Suomessa heti ensi vuonna.\n\n" +
            "1.1. Ydinvoima ja muu energia 1.2. Vero ja raha", "ydinvoim"),
    )

    @Test fun pitkaOteKatkaistaanSanarajasta() {
        val ote = otteet("sana ".repeat(200) + "ydinvoima " + "loppu ".repeat(200), "ydinvoim").first()
        assertTrue(ote, ote.startsWith("… sana") && ote.endsWith("loppu …") && ote.length < 560)
    }
}
