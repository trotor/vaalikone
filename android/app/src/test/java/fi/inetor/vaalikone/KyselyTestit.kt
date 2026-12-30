package fi.inetor.vaalikone

import fi.inetor.vaalikone.data.*
import java.io.File
import java.nio.file.Files
import kotlin.math.roundToInt
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test

class KyselyTestit {
    private val kansio: File = Files.createTempDirectory("kysely").toFile().apply { deleteOnExit() }
    private val eiVerkkoa: (String) -> String = { error("ei verkkoa") }

    private fun vastaus(rakenne: Int = 1, maara: Int = 8, versio: Int = 1, url: String = "https://www.eduskunta.fi/x", jaa: Int = 3,
        tila: String = "published", id: String = "puoluekysely", teksti: String = "V", tarjolla: List<String> = emptyList()): String {
        val kohdat = (0 until maara).joinToString(",") {
            """{"number":${it + 1},"topic":"A","statement":"$teksti","voting_id":"x$it","agree_side":"jaa","explanation":"S","voted_on":"2024-01-02","document_ref":"HE 1/2024 vp","url":"$url","uusi_kentta":1,"votes":{"SDP":{"jaa":$jaa,"ei":1,"tyhja":0,"poissa":0}}}"""
        }
        val lista = tarjolla.joinToString(",") { """{"id":"$it","version":1}""" }
        return """{"jsonrpc":"2.0","id":1,"result":{"structuredContent":{"schema_version":$rakenne,"id":"$id","version":$versio,"title":"T","status":"$tila","updated_at":"2026-12-27","questions":[$kohdat],"available":[$lista]}}}"""
    }

    @Test fun yhteensopivuusKaantyyVastauksenJaPuolenMukaan() {
        fun kohta(puoli: Kyselykohta.Aani) = Kyselykohta(1, "A", "V", "x", puoli, "S",
            aanet = mapOf("SDP" to Aanimaarat(3, 1, 7, 9), "KD" to Aanimaarat(0, 0, 7, 9)))
        val jaa = kohta(Kyselykohta.Aani.jaa)
        assertEquals(0.75, jaa.yhteensopivuus("SDP", Vastaus.samaa)!!, 0.0)
        assertEquals(0.25, jaa.yhteensopivuus("SDP", Vastaus.eri)!!, 0.0)
        assertEquals(0.25, kohta(Kyselykohta.Aani.ei).yhteensopivuus("SDP", Vastaus.samaa)!!, 0.0)
        assertNull(jaa.yhteensopivuus("SDP", Vastaus.ohitettu))
        assertNull(jaa.yhteensopivuus("KD", Vastaus.samaa))
        assertNull(jaa.yhteensopivuus("VAS", Vastaus.samaa))
    }

    /** Samat tarkistusluvut kuin iOS:ssä. */
    @Test fun mukanaTulevaKyselyAntaaTarkistusluvut() {
        val kyselyt = Kyselylahde(mukanaTulevat, kansio, eiVerkkoa).paikalliset().map { it.kysely }
        assertEquals(listOf("pikakysely", "puoluekysely", "talous", "tyo", "sote", "ymparisto", "turvallisuus", "tuoreet"), kyselyt.map { it.id })
        val kysely = kyselyt[1]
        assertEquals("vuosilta 2020–2025", kysely.vuosilta)
        val tulos = Kysely.tulokset(kysely.kohdat, kysely.kohdat.associate { it.id to Vastaus.samaa })!!
        assertEquals(mapOf("KOK" to 70, "RKP" to 65, "VIHR" to 59, "PS" to 51, "VAS" to 50, "SDP" to 50, "KESK" to 47, "KD" to 45, "LIIK" to 40),
            tulos.associate { it.puolue to (it.osuus * 100).roundToInt() })
        assertTrue(kyselyt.flatMap { it.kohdat }.all { it.lahde != null })
    }

    @Test fun puolueLoytyyOmillaVastauksillaan() {
        for (kysely in Kyselylahde(mukanaTulevat, kansio, eiVerkkoa).paikalliset().map { it.kysely }) for (puolue in Kysely.puolueet) {
            val omat = kysely.kohdat.mapNotNull { k ->
                val samaa = k.yhteensopivuus(puolue, Vastaus.samaa)
                if (samaa == null || samaa == 0.5) null else k.id to if (samaa > 0.5) Vastaus.samaa else Vastaus.eri
            }.toMap()
            assertTrue("${kysely.id} $puolue", Kysely.lahimmat(Kysely.tulokset(kysely.kohdat, omat)!!).any { it.puolue == puolue })
        }
    }

    @Test fun kelvotonVastausHylataan() {
        assertFalse(Kyselylahde.vastauksesta(vastaus()).luonnos)
        assertTrue(Kyselylahde.vastauksesta(vastaus(tila = "draft")).luonnos)
        for (data in listOf(vastaus(rakenne = 2), vastaus(maara = 7), vastaus(jaa = -1), "{", """{"result":{"isError":true,"content":[]}}"""))
            assertThrows(Exception::class.java) { Kyselylahde.vastauksesta(data) }
        for (url in listOf("http://www.eduskunta.fi/x", "https://eduskunta.fi.example.org/x", "tel:123", "https://www.eduskunta.fi@example.org/", "ei osoite"))
            assertNull(url, Kyselylahde.vastauksesta(vastaus(url = url)).kohdat[0].lahde)
        assertEquals(listOf("puoluekysely", "talous"),
            Kyselylahde.tarjolla(vastaus(tarjolla = listOf("puoluekysely", "talous", "../x", "Iso", "talous", "", "a".repeat(41)))))
    }

    @Test fun palvelimenKyselytJaRikkinaisetVastaukset() = runBlocking {
        suspend fun hae(vastaukset: Map<String, String>) =
            Kyselylahde(mukanaTulevat, kansio) { vastaukset[it] ?: error("500") }.hae().associateBy { it.id }
        val eka = hae(mapOf("puoluekysely" to vastaus(versio = 5, tarjolla = listOf("puoluekysely", "uusi", "talous", "tyo", "sote")),
            "uusi" to vastaus(id = "uusi"), "talous" to "{", "tyo" to vastaus(versio = 0, id = "tyo"), "sote" to vastaus(versio = 9, id = "tyo")))
        assertEquals(9, eka.size)
        assertEquals(Kyselysarja.Alkupera.palvelin, eka.getValue("uusi").alkupera)
        assertEquals(5, eka.getValue("puoluekysely").kysely.versio)
        for (id in listOf("talous", "tyo", "sote")) assertEquals(id, Kyselysarja.Alkupera.mukana, eka.getValue(id).alkupera)
        assertFalse(eka.getValue("talous").tarkistettu)
        assertTrue(eka.getValue("ymparisto").tarkistettu)
        // Rikkinäinen pääasiallinen vastaus: aiemmin haetut jäävät
        val rikki = hae(mapOf("puoluekysely" to """{"result":{"isError":true}}"""))
        assertEquals(Kyselysarja.Alkupera.valimuisti, rikki.getValue("uusi").alkupera)
        assertEquals(5, rikki.getValue("puoluekysely").kysely.versio)
        // Vanhempi palvelin ei tunne muita: vain palvelimelta tullut kysely poistuu
        val vanha = hae(mapOf("puoluekysely" to vastaus(versio = 5, tarjolla = listOf("puoluekysely"))))
        assertTrue(vanha.size == 8 && "uusi" !in vanha && vanha.values.all { it.tarkistettu })
    }

    @Test fun samaVaiteKayttaaSamaaVastaustaMuttaKyselytEtenevatErikseen() {
        val a = Kyselylahde.vastauksesta(vastaus(id = "a"))
        val b = Kyselylahde.vastauksesta(vastaus(maara = 9, id = "b"))
        var muisti = a.kohdat.fold(Vastausmuisti()) { m, k -> m.vastaa(Vastaus.samaa, k, a) }
        assertEquals(8 to 0, muisti.seuraava(a) to muisti.seuraava(b))
        assertTrue(muisti.tuliMuualta(b.kohdat[0], b) && !muisti.tuliMuualta(b.kohdat[8], b) && !muisti.tuliMuualta(a.kohdat[0], a))
        muisti = muisti.vastaa(Vastaus.eri, b.kohdat[0], b)
        // Vain b:ssä läpikäyty vastaus säilyy, muut a:n vastaukset poistuvat
        muisti = muisti.aloitaAlusta(a)
        assertEquals(mapOf(b.kohdat[0].id to Vastaus.eri), muisti.vastaukset)
        assertTrue(muisti.aloitaAlusta(b).onTyhja)
    }

    @Test fun vastauksetSailyvatTiedostossa() {
        val varasto = Vastausvarasto(File(kansio, "Vastaukset"))
        assertTrue(varasto.lue().onTyhja)
        val kysely = Kyselylahde.vastauksesta(vastaus())
        val muisti = Vastausmuisti().vastaa(Vastaus.samaa, kysely.kohdat[0], kysely).vastaa(Vastaus.ohitettu, kysely.kohdat[1], kysely)
        varasto.tallenna(muisti)
        assertEquals(muisti, varasto.lue())
        val tiedosto = File(kansio, "Vastaukset/vastaukset.json")
        tiedosto.writeText("rikki")
        assertTrue(varasto.lue().onTyhja)
        varasto.tallenna(Vastausmuisti())
        assertFalse(tiedosto.exists())
    }
}
