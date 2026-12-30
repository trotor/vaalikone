package fi.inetor.vaalikone

import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import androidx.sqlite.execSQL
import fi.inetor.vaalikone.data.*
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Assume.assumeTrue
import org.junit.Test

private val juuri = File(System.getProperty("vaalikone.juuri")!!)
private val resurssit = juuri.resolve("ios/Vaalikone/VaalikoneData/Sources/VaalikoneData/Resources")
internal val mukanaTulevat = resurssit.listFiles()!!.filter { "kysely" in it.name }.map { it.readText() }

/** Sama keksitty kanta kuin iOS:n Testikanta. Rakenne luetaan viejän lähdekoodista (export/app_db.py). */
private fun testikanta(versio: String = "2", lisaa: String = ""): String {
    val tiedosto = File.createTempFile("testi ä ", ".db").apply { deleteOnExit() }
    val db = BundledSQLiteDriver().open(tiedosto.path)
    fun aja(sql: String) = db.execSQL(sql)
    val skeema = juuri.resolve("src/vaalikone/export/app_db.py").readText().substringAfter("SCHEMA = \"\"\"").substringBefore("\"\"\"")
    skeema.lines().joinToString("\n") { it.substringBefore("--") }.split(";").filter { it.isNotBlank() }.forEach(::aja)
    aja("INSERT INTO meta VALUES ('schema_version', '$versio'), ('created_at', '2026-12-27T05:41:20+00:00'), ('latest_voting', '2026-12-04 13:16:40.227000')")
    aja("INSERT INTO parties VALUES ('AAA', 'A-puolue', 'https://example.org'), ('BBB', 'B-puolue', NULL), ('CCC', 'C-puolue', '')")
    aja("""INSERT INTO documents (title, party, type, year, language, url, body) VALUES
        ('Energiaohjelma', 'AAA', 'puolueohjelma', 2023, 'fi', 'https://example.org/PUH 1/2',
         'Alku.' || char(10) || 'Rakennetaan lisää ydinvoimaa' || char(10) || 'ja tuulivoimaa.'),
        ('Hallitusohjelma', NULL, 'hallitusohjelma', NULL, 'fi', NULL, 'Verotusta uudistetaan.')""")
    listOf(
        Triple("AAA", 2024, "Ydinvoimaa tarvitaan. Sää on kaunis."), Triple("AAA", 2024, "Verotus kevenee."),
        Triple("BBB", 2024, "Koulutus on tärkeää."), Triple("BBB", 2025, "Ydinvoimalan lupa ja verotus."),
        Triple(null, 2025, "Ydinvoima ilman puoluetta."), Triple("AAA", 2025, "Verotuksesta ja koulutuksesta."),
        Triple("AAA", 2025, "Eläkkeet."),
    ).forEach { (p, v, t) ->
        aja("INSERT INTO documents (title, party, type, year, language, body) VALUES ('Ryhmäpuheenvuoro', ${p?.let { "'$it'" } ?: "NULL"}, 'puheenvuoro', $v, 'fi', '$t')")
    }
    fun aanestys(id: Int, aika: String, vaihe: String, asia: String, vararg ryhmat: Pair<Int, Int>) {
        aja("INSERT INTO votings VALUES ($id, 't$id', '$aika', 'Mietintö JAA / Ehdotus EI', '$asia', '$vaihe', 'HE $id/2024 vp', " +
            "${ryhmat.sumOf { it.first }}, ${ryhmat.sumOf { it.second }}, 0, 0, 1)")
        listOf("AAA", "BBB", "CCC").zip(ryhmat) { p, (jaa, ei) ->
            aja("INSERT INTO voting_groups VALUES ($id, '${p.lowercase()}', NULL, '$p', $jaa, $ei, 1, 2)")
        }
    }
    aanestys(1, "2022-05-01 10:00:00", "Toinen käsittely", "Verolaki", 10 to 0, 0 to 10, 5 to 0)
    aanestys(2, "2023-06-20 00:00:01", "Toinen käsittely", "Verolaki", 10 to 0, 8 to 2, 0 to 5)
    aanestys(3, "2024-02-01 10:00:00", "Toinen käsittely", "Koululaki", 6 to 4, 0 to 10, 2 to 2)
    aanestys(4, "2024-03-01 10:00:00", "Budjetin alikohta", "Pääluokka 29", 10 to 0, 0 to 0, 0 to 5)
    aanestys(5, "2025-03-01 10:00:00", "Toinen käsittely", "Verolaki | Toinen verolaki", 1 to 9, 0 to 10, 4 to 1)
    aja("""INSERT INTO government_parties VALUES ('2019-06-07', '2023-06-20', 'AAA'), ('2019-06-07', '2023-06-20', 'BBB'),
        ('2023-06-20', '9999', 'AAA'), ('2023-06-20', '9999', 'CCC')""")
    aja("INSERT INTO voting_groups VALUES (5, 'zz', 'Ryhmä Z', NULL, 1, 1, 0, 0)")
    if (lisaa.isNotEmpty()) aja("INSERT INTO documents (title, party, type, year, language, url, body) VALUES $lisaa")
    aja("INSERT INTO documents_fts(documents_fts) VALUES ('rebuild')")
    aja("INSERT INTO votings_fts(votings_fts) VALUES ('rebuild')")
    db.close()
    return tiedosto.path
}

class KantaTestit {
    private val kanta = Kanta(testikanta())
    private val ydinvoima = Hakuehto(listOf("ydinvoim"), false)
    private val kaikki = Aanestysrajaus(Kausi.kaikki)

    @Test fun tiedotJaVaaraVersio() {
        assertEquals(Aineistotiedot("4.12.2026", "27.12.2026", 9, 5), kanta.tiedot)
        assertThrows(KantaVirhe::class.java) { Kanta(testikanta(versio = "1")) }
    }

    @Test fun haku() = runBlocking {
        val haku = kanta.hae("ydinvoima")
        assertEquals("ydinvoim*" to 4, haku.ehto?.kuvaus to haku.sivu.yhteensa)
        val ohjelma = haku.sivu.tulokset.first { it.dokumentti.otsikko == "Energiaohjelma" }
        assertEquals("Alku. Rakennetaan lisää ydinvoimaa ja tuulivoimaa.", ohjelma.kohta.joinToString("") { it.teksti })
        assertEquals(listOf("ydinvoimaa"), ohjelma.kohta.filter { it.osuma }.map { it.teksti })
        assertEquals("https://example.org/PUH%201/2", ohjelma.dokumentti.lahde)
        assertEquals(1, kanta.hae("ydinvoima", Hakurajaus("BBB")).sivu.yhteensa)
        assertEquals(1, kanta.hae("ydinvoima", Hakurajaus(tyypit = setOf(Dokumenttityyppi.puheenvuoro), vuosi = 2024)).sivu.yhteensa)
        assertEquals(1 to 0, kanta.hae("sää").sivu.yhteensa to kanta.hae("saa").sivu.yhteensa)
        // Portaat: mikään ei osu, vartalo osuu, yksikin sana riittää (ei laskelmissa)
        assertEquals("ydinvoimastrategi*", kanta.hae("ydinvoimastrategia").ehto?.kuvaus)
        assertEquals("tuulivoim*", kanta.hae("tuulivoimalle").ehto?.kuvaus)
        assertEquals("eläkkee* tai kauni*", kanta.hae("eläkkeet kaunis").ehto?.kuvaus)
        assertTrue(kanta.aiheVuosittain(kanta.aiheenEhto("eläkkeet kaunis")!!).all { it.osuus.osumat == 0 })
        val vertailu = kanta.vertaa("verotuksesta", listOf("BBB", "AAA"), setOf(Dokumenttityyppi.puheenvuoro))
        assertEquals(listOf("BBB" to 0, "AAA" to 1), vertailu.sivut.map { it.first to it.second.yhteensa })
    }

    @Test fun erikoismerkitEivatKaadaHakua() = runBlocking {
        for (k in listOf("", "   ", "\"", "*", "(", ")", "ydin\"voima", "ydin* AND", "NEAR(ydin verotus)", "title:ydin", "^ydin",
            "-ydin +vero", "'; DROP TABLE documents;--", "🙂", "%_", "a\u0000b", "{x y}: z")) {
            kanta.hae(k)
            kanta.aanestykset(kaikki.copy(kysely = k))
            kanta.aiheenEhto(k)?.let { kanta.aiheVuosittain(it) }
            kanta.vertaa(k, listOf("AAA", "BBB"))
            kanta.puolueparit(Aanestysrajaus(kysely = k))
            kanta.hajonnat(Aanestysrajaus(kysely = k))
            kanta.rintamat(Aanestysrajaus(kysely = k), Puoli.oppositio)
        }
        assertEquals(4, kanta.hae("ydinvoima").sivu.yhteensa)
    }

    @Test fun puolueetJaAanestykset() = runBlocking {
        assertEquals(listOf(5, 2, 0), kanta.puolueet().map { it.dokumentteja })
        assertNull(kanta.puolueet()[2].sivusto)
        assertEquals(listOf(2025, 2025, 2024, 2024, 2023), kanta.dokumentit("AAA").map { it.vuosi })
        val sivu = kanta.aanestykset(kaikki)
        assertEquals(listOf(5, 4, 3, 2, 1), sivu.tulokset.map { it.id })
        assertEquals("Verolaki\nToinen verolaki", sivu.tulokset[0].asia)
        assertEquals("Mietintö" to "Ehdotus", sivu.tulokset[0].vaihtoehdot)
        assertEquals(listOf(5, 2, 1), kanta.aanestykset(kaikki.copy(kysely = "verolaki")).tulokset.map { it.id })
        assertEquals(listOf(3), kanta.aanestykset(kaikki.copy(kysely = "he 3/2024")).tulokset.map { it.id })
        assertEquals(0, kanta.aanestykset(kaikki.copy(kysely = "🙂")).yhteensa)
        assertEquals("Ryhmä Z", kanta.ryhmat(5).last().nimi)
        assertEquals("https://www.eduskunta.fi/aanestystulos/3/84/2022", Aanestys.lahde("2022-84-3"))
    }

    @Test fun louhinta() = runBlocking {
        val ehto = kanta.aiheenEhto("ydinvoima")!!
        assertEquals(listOf(Vuosiosuus(2024, Osuus(1, 3)), Vuosiosuus(2025, Osuus(2, 4))), kanta.aiheVuosittain(ehto))
        assertEquals(listOf(Puolueosuus("BBB", Osuus(1, 2)), Puolueosuus("AAA", Osuus(1, 4))), kanta.aihePuolueittain(ehto))
        val parit = kanta.puolueparit(Aanestysrajaus())
        assertEquals(listOf(Puoluepari("AAA", "BBB", Osuus(2, 3)), Puoluepari("AAA", "CCC", Osuus(0, 3)), Puoluepari("BBB", "CCC", Osuus(0, 2))), parit)
        for (p in parit) assertEquals(p.eri, kanta.erimielisyydet(p.a, p.b, Aanestysrajaus()).yhteensa)
        assertEquals(listOf("3-AAA", "3-CCC", "2-BBB", "5-CCC", "5-AAA"),
            kanta.hajonnat(Aanestysrajaus()).tulokset.map { "${it.aanestys.id}-${it.puolue}" })
        val hallitus = kanta.rintamat(kaikki, Puoli.hallitus)
        assertEquals(listOf(5, 4, 2, 1), hallitus.tulokset.map { it.aanestys.id })
        assertEquals(Aanimaarat(5, 10, 2, 4) to Aanimaarat(1, 11, 1, 2), hallitus.tulokset[0].let { it.hallitus to it.oppositio })
        assertEquals(listOf("AAA") to listOf("BBB"), hallitus.tulokset[3].let { it.jaa to it.ei })
        assertEquals(0, kanta.rintamat(kaikki, Puoli.oppositio).yhteensa)
    }

    private fun rivi(nimi: String, puolue: String, tyyppi: String, vuosi: Int, url: String = "https://x.fi/a", kohtia: Int = 1) =
        "('$nimi', '$puolue', '$tyyppi', $vuosi, 'fi', '$url', '${(1..kohtia).joinToString("\n\n") { "Haluamme lisää ydinvoimaa Suomeen ($nimi $it) heti." }}')"

    @Test fun lupauksissaVainOhjelmatEnnenAanestyksia() = runBlocking {
        val k = Kanta(testikanta(lisaa = listOf(rivi("V19", "AAA", "vaaliohjelma", 2019), rivi("V21", "AAA", "vaaliohjelma", 2021),
            rivi("V23", "AAA", "vaaliohjelma", 2023), rivi("P22", "AAA", "puolueohjelma", 2022), rivi("P26", "AAA", "puolueohjelma", 2026)).joinToString()))
        suspend fun nimet(kausi: Vaalikausi, muut: Boolean = false) = k.lupaukset("AAA", ydinvoima, kausi, muut).map { it.ohjelma.otsikko }
        assertEquals(listOf("V23"), nimet(Vaalikausi.nykyinen))
        assertEquals(listOf("V19"), nimet(Vaalikausi.edellinen))
        assertEquals(listOf("V23", "P22"), nimet(Vaalikausi.nykyinen, true))
        assertTrue(k.lupaukset("BBB", ydinvoima, Vaalikausi.nykyinen).isEmpty())
        assertTrue(k.lupaukset("AAA", Hakuehto(listOf("alkohol"), false), Vaalikausi.nykyinen).single().otteet.isEmpty())
        val laki = Hakuehto(listOf("verolaki", "pääluokka"), false)
        assertEquals(listOf(5, 2), k.aiheenAanestykset("CCC", laki, Vaalikausi.nykyinen).map { it.aanestys.id })
        assertEquals(listOf("AAA", "BBB", "CCC"), k.ryhmapuolueet(Vaalikausi.nykyinen))
        assertNull(k.vapaaAihe("🙂 ja"))
    }

    @Test fun teemaohjelmatVainIlmanYleistaOhjelmaa() = runBlocking {
        val teemat = listOf("AAA", "BBB").flatMap { p -> listOf(
            rivi("Talouspoliittinen ohjelma", p, "vaaliohjelma", 2023), rivi("Energia", p, "puolueohjelma", 2023, "https://x.fi/uploads/2023/02/e.pdf", 3),
            rivi("Myöhempi", p, "puolueohjelma", 2023, "https://x.fi/uploads/2023/09/m.pdf"), rivi("Koulu", p, "puolueohjelma", 2022, kohtia = 2),
            rivi("Vanha", p, "puolueohjelma", 2020), rivi("Seurakuntavaaliohjelma", p, "puolueohjelma", 2022, kohtia = 9)) }
        val k = Kanta(testikanta(lisaa = (teemat + rivi("Vaaliohjelma", "BBB", "vaaliohjelma", 2023)).joinToString()))
        val a = k.lupaukset("AAA", ydinvoima, Vaalikausi.nykyinen)
        assertEquals(listOf("Energia", "Koulu"), a.map { it.ohjelma.otsikko })
        assertTrue(a.all { it.teemaohjelma })
        assertEquals(listOf("Vanha"), k.lupaukset("AAA", ydinvoima, Vaalikausi.nykyinen, true).filter { !it.teemaohjelma }.map { it.ohjelma.otsikko })
        val b = k.lupaukset("BBB", ydinvoima, Vaalikausi.nykyinen)
        assertEquals(setOf("Talouspoliittinen ohjelma", "Vaaliohjelma"), b.map { it.ohjelma.otsikko }.toSet())
        assertTrue(b.none { it.teemaohjelma })
    }

    @Test fun mukanaTulevatAiheet() {
        val aiheet = Aihelista.lue(resurssit.resolve("aiheet.json").readText())
        assertEquals(10, aiheet.map { it.id }.toSet().size)
        assertTrue(aiheet.all { it.kaudet.isNotEmpty() })
    }

    /** VAALIKONE_VERTAILU=/polku/android.txt ./gradlew testDebugUnitTest --tests '*vertailuajo' */
    @Test fun vertailuajo() {
        val kohde = System.getenv("VAALIKONE_VERTAILU")
        assumeTrue(kohde != null)
        val rivit = Vertailuajo.rivit(Kanta(juuri.resolve("ios/Vaalikone/Vaalikone/vaalikone-app.db").path),
            Aihelista.lue(resurssit.resolve("aiheet.json").readText()),
            Kyselylahde(mukanaTulevat, File("/ei/ole")) { error("ei verkkoa") }.paikalliset().map { it.kysely })
        File(kohde!!).writeText(rivit.joinToString("\n") + "\n")
    }
}
