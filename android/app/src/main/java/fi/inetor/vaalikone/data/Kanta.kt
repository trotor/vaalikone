package fi.inetor.vaalikone.data

import androidx.sqlite.SQLiteConnection
import androidx.sqlite.SQLiteStatement
import androidx.sqlite.driver.bundled.BundledSQLiteDriver
import androidx.sqlite.driver.bundled.SQLITE_OPEN_READONLY
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class KantaVirhe(viesti: String) : Exception(viesti)

/**
 * Sovelluskanta (`vaalikone export app`), sama tiedosto kuin iOS:ssä. SQLite tulee sovelluksen mukana, koska
 * Androidin omassa versiossa ei ole FTS5-hakua. Yhteyttä käyttää vain yksi säie kerrallaan.
 */
class Kanta(polku: String) {
    private val yhteys: SQLiteConnection = BundledSQLiteDriver().open(polku, SQLITE_OPEN_READONLY)
    private val jono = Dispatchers.IO.limitedParallelism(1)
    val tiedot: Aineistotiedot

    init {
        val meta = rivit("SELECT key, value FROM meta") { it.getText(0) to it.getText(1) }.toMap()
        val versio = meta["schema_version"] ?: "?"
        if (versio != RAKENNEVERSIO) {
            yhteys.close()
            throw KantaVirhe("Aineiston rakenne (versio $versio) ei sovi tähän sovellukseen.")
        }
        tiedot = Aineistotiedot(
            viimeisinAanestys = Paivays.suomeksi(meta["latest_voting"]) ?: "ei tiedossa",
            luotu = Paivays.suomeksi(meta["created_at"]) ?: "ei tiedossa",
            dokumentteja = luku("SELECT count(*) FROM documents"),
            aanestyksia = luku("SELECT count(*) FROM votings"),
        )
    }

    private suspend fun <T> jonossa(tyo: () -> T): T = withContext(jono) { tyo() }

    // Dokumentit

    suspend fun puolueet(): List<Puolue> = jonossa {
        rivit(
            """SELECT p.abbreviation, p.name, p.website, count(d.id)
            FROM parties p LEFT JOIN documents d ON d.party = p.abbreviation
            GROUP BY p.abbreviation ORDER BY p.name""",
        ) { Puolue(it.getText(0), it.getText(1), osoite(it.teksti(2)), it.getInt(3)) }
    }

    /** Kokeilee hakuportaat ja palauttaa parhaat osumat ensin. */
    suspend fun hae(kysely: String, rajaus: Hakurajaus = Hakurajaus(), raja: Int = 50): Dokumenttihaku = jonossa {
        val ehto = valitse(Hakusanat.portaat(kysely, myosJokin = true), listOf(rajaus))
        Dokumenttihaku(ehto, ehto?.let { etsi(it, rajaus, raja) } ?: Tulossivu(0, emptyList()))
    }

    /** Sama haku usealle puolueelle. Ehto on kaikille sama, jotta tulokset ovat vertailukelpoisia. */
    suspend fun vertaa(
        kysely: String, puolueet: List<String>, tyypit: Set<Dokumenttityyppi> = emptySet(), raja: Int = 5,
    ): Vertailu = jonossa {
        val rajaukset = puolueet.map { Hakurajaus(it, tyypit) }
        val ehto = valitse(Hakusanat.portaat(kysely, myosJokin = true), rajaukset)
        Vertailu(ehto, if (ehto == null) emptyList() else puolueet.zip(rajaukset) { p, r -> p to etsi(ehto, r, raja) })
    }

    /** Parhaat osumat ensin (bm25, otsikko painavampi). */
    suspend fun hae(ehto: Hakuehto, rajaus: Hakurajaus = Hakurajaus(), raja: Int = 50): Tulossivu<Hakutulos> =
        jonossa { etsi(ehto, rajaus, raja) }

    /** Ensimmäinen porras, jolla on osumia jossakin rajauksessa; muuten tarkin. */
    private fun valitse(portaat: List<Hakuehto>, rajaukset: List<Hakurajaus>): Hakuehto? =
        portaat.firstOrNull { porras ->
            rajaukset.any { rajaus ->
                val (ehto, arvot) = ehto(rajaus)
                luku(
                    """SELECT EXISTS (SELECT 1 FROM documents_fts JOIN documents d ON d.id = documents_fts.rowid
                    WHERE documents_fts MATCH ?$ehto)""", listOf(porras.fts) + arvot,
                ) > 0
            }
        } ?: portaat.firstOrNull()

    private fun etsi(hakuehto: Hakuehto, rajaus: Hakurajaus, raja: Int): Tulossivu<Hakutulos> {
        val (ehto, arvot) = ehto(rajaus)
        val haku = listOf(hakuehto.fts) + arvot
        val mista = """FROM documents_fts JOIN documents d ON d.id = documents_fts.rowid
            WHERE documents_fts MATCH ?$ehto"""
        val yhteensa = luku("SELECT count(*) $mista", haku)
        val loydetyt = rivit(
            "SELECT $DOKUMENTTI $mista ORDER BY bm25(documents_fts, 5.0, 1.0), d.id LIMIT ?", haku + raja, ::dokumentti,
        )
        // Katkelma lasketaan vain näytettäville: ORDER BY:n kanssa se laskettaisiin joka osumalle
        val kohdat = rivit(
            """SELECT rowid, snippet(documents_fts, 1, char(2), char(3), '…', 32) FROM documents_fts
            WHERE documents_fts MATCH ? AND rowid IN (${loydetyt.joinToString(",") { "?" }})""",
            listOf(hakuehto.fts) + loydetyt.map { it.id },
        ) { it.getInt(0) to palat(it.teksti(1) ?: "") }.toMap()
        return Tulossivu(yhteensa, loydetyt.map { Hakutulos(it, kohdat[it.id] ?: emptyList()) })
    }

    suspend fun dokumentit(puolue: String): List<Dokumentti> = jonossa {
        rivit(
            """SELECT $DOKUMENTTI FROM documents d WHERE d.party = ?
            ORDER BY d.year IS NULL, d.year DESC, d.published_at DESC, d.title""", listOf(puolue), ::dokumentti,
        )
    }

    suspend fun teksti(dokumentti: Int): String = jonossa {
        nfc(rivit("SELECT body FROM documents WHERE id = ?", listOf(dokumentti)) { it.teksti(0) ?: "" }.firstOrNull() ?: "")
    }

    // Äänestykset

    /** Uusin ensin; tyhjä kysely listaa kaikki. Myös asiakirjan tunnus käy hauksi (HE 113/2025). */
    suspend fun aanestykset(rajaus: Aanestysrajaus, raja: Int = 50): Tulossivu<Aanestys> = jonossa {
        val (ehto, arvot) = aanestysehto(rajaus) ?: return@jonossa Tulossivu(0, emptyList())
        Tulossivu(
            luku("SELECT count(*) FROM votings v WHERE $ehto", arvot),
            rivit(
                "SELECT $AANESTYS FROM votings v WHERE $ehto ORDER BY v.voted_at DESC, v.id DESC LIMIT ?", arvot + raja, ::aanestys,
            ),
        )
    }

    suspend fun ryhmat(aanestys: Int): List<Ryhmatulos> = jonossa {
        rivit(
            """SELECT group_code, group_name, party, jaa, ei, tyhja, poissa FROM voting_groups
            WHERE voting = ? ORDER BY jaa + ei + tyhja + poissa DESC, group_code""", listOf(aanestys),
        ) { Ryhmatulos(it.getText(0), it.teksti(1) ?: it.getText(0), it.teksti(2), aanet(it, 3)) }
    }

    /** null, jos äänestys on uudempi kuin sovelluksen aineisto. */
    suspend fun aanestys(tunnus: String): Aanestys? = jonossa {
        rivit("SELECT $AANESTYS FROM votings v WHERE v.voting_id = ?", listOf(tunnus), ::aanestys).firstOrNull()
    }

    // Louhinta

    /** Valitaan kerran kaikista ryhmäpuheenvuoroista, jotta vuodet, puolueet ja lista käyttävät samaa ehtoa. */
    suspend fun aiheenEhto(kysely: String): Hakuehto? = jonossa {
        valitse(Hakusanat.portaat(kysely, myosJokin = false), listOf(Hakurajaus(tyypit = setOf(Dokumenttityyppi.puheenvuoro))))
    }

    /** Aihetta käsitelleiden ryhmäpuheenvuorojen osuus vuoden kaikista ryhmäpuheenvuoroista. */
    suspend fun aiheVuosittain(ehto: Hakuehto): List<Vuosiosuus> = jonossa {
        rivit(
            """SELECT year, count(*), sum(id IN (SELECT rowid FROM documents_fts WHERE documents_fts MATCH ?))
            FROM documents WHERE type = 'puheenvuoro' AND year IS NOT NULL GROUP BY year ORDER BY year""", listOf(ehto.fts),
        ) { Vuosiosuus(it.getInt(0), Osuus(it.getInt(2), it.getInt(1))) }
    }

    /** Sama puolueittain: osuus puolueen omista ryhmäpuheenvuoroista (vuosi null = kaikki vuodet). */
    suspend fun aihePuolueittain(ehto: Hakuehto, vuosi: Int? = null): List<Puolueosuus> = jonossa {
        rivit(
            """SELECT party, count(*), sum(id IN (SELECT rowid FROM documents_fts WHERE documents_fts MATCH ?))
            FROM documents WHERE type = 'puheenvuoro' AND party IS NOT NULL
            ${if (vuosi == null) "" else "AND year = ?"} GROUP BY party ORDER BY party""", listOfNotNull(ehto.fts, vuosi),
        ) { Puolueosuus(it.getText(0), Osuus(it.getInt(2), it.getInt(1))) }
            .sortedWith(compareByDescending<Puolueosuus> { it.osuus.arvo }.thenBy { it.puolue })
    }

    /**
     * Kuinka usein kahden puolueen ryhmien enemmistö oli samalla kannalla. Mukana ovat äänestykset, joissa
     * kummallakin ryhmällä on enemmistö (jaa ≠ ei).
     */
    suspend fun puolueparit(rajaus: Aanestysrajaus): List<Puoluepari> = jonossa {
        val (ehto, arvot) = aanestysehto(rajaus) ?: return@jonossa emptyList()
        rivit(
            """SELECT a.party, b.party, sum((a.jaa > a.ei) = (b.jaa > b.ei)), count(*)
            FROM votings v
            JOIN voting_groups a ON a.voting = v.id AND a.party IS NOT NULL AND a.jaa != a.ei
            JOIN voting_groups b ON b.voting = v.id AND b.party > a.party AND b.jaa != b.ei
            WHERE $ehto GROUP BY a.party, b.party""", arvot,
        ) { Puoluepari(it.getText(0), it.getText(1), Osuus(it.getInt(2), it.getInt(3))) }
            .sortedWith(compareByDescending<Puoluepari> { it.samaa.arvo }.thenBy { it.id })
    }

    /** Äänestykset, joissa kahden puolueen enemmistöt olivat vastakkain, uusin ensin. */
    suspend fun erimielisyydet(a: String, b: String, rajaus: Aanestysrajaus, raja: Int = 50): Tulossivu<Erimielisyys> = jonossa {
        val (ehto, arvot) = aanestysehto(rajaus) ?: return@jonossa Tulossivu(0, emptyList())
        val mista = """FROM votings v
            JOIN voting_groups a ON a.voting = v.id AND a.party = ? AND a.jaa != a.ei
            JOIN voting_groups b ON b.voting = v.id AND b.party = ? AND b.jaa != b.ei
            WHERE (a.jaa > a.ei) != (b.jaa > b.ei) AND $ehto"""
        val kaikki = listOf(a, b) + arvot
        Tulossivu(
            luku("SELECT count(*) $mista", kaikki),
            rivit(
                """SELECT $AANESTYS, a.jaa, a.ei, a.tyhja, a.poissa, b.jaa, b.ei, b.tyhja, b.poissa
                $mista ORDER BY v.voted_at DESC, v.id DESC LIMIT ?""", kaikki + raja,
            ) { Erimielisyys(aanestys(it), aanet(it, 12), aanet(it, 16)) },
        )
    }

    /**
     * Äänestykset, joissa saman ryhmän sisällä oli sekä jaa- että ei-ääniä. Järjestys: ryhmän vähemmistön koko,
     * sitten vähemmistön osuus, sitten uusin.
     */
    suspend fun hajonnat(rajaus: Aanestysrajaus, puolue: String? = null, raja: Int = 50): Tulossivu<Hajonta> = jonossa {
        val (ehto, arvot) = aanestysehto(rajaus) ?: return@jonossa Tulossivu(0, emptyList())
        val mista = """FROM votings v JOIN voting_groups g ON g.voting = v.id
            WHERE g.party IS NOT NULL AND g.jaa > 0 AND g.ei > 0 AND $ehto ${if (puolue == null) "" else "AND g.party = ?"}"""
        val kaikki = arvot + listOfNotNull(puolue)
        Tulossivu(
            luku("SELECT count(*) $mista", kaikki),
            rivit(
                """SELECT $AANESTYS, g.jaa, g.ei, g.tyhja, g.poissa, g.party $mista
                ORDER BY min(g.jaa, g.ei) DESC, 1.0 * min(g.jaa, g.ei) / (g.jaa + g.ei) DESC,
                         v.voted_at DESC, v.id DESC LIMIT ?""", kaikki + raja,
            ) { Hajonta(aanestys(it), it.getText(16), aanet(it, 12)) },
        )
    }

    /**
     * Äänestykset, joissa hallituksen (tai opposition) ryhmistä ainakin yhden enemmistö oli jaa ja ainakin
     * yhden ei. Hallitus on äänestyspäivän hallitus. Uusin ensin.
     */
    suspend fun rintamat(rajaus: Aanestysrajaus, puoli: Puoli, raja: Int = 50): Tulossivu<Rintama> = jonossa {
        val (ehto, arvot) = aanestysehto(rajaus) ?: return@jonossa Tulossivu(0, emptyList())
        val omalla = "g.party IS NOT NULL AND h.party IS ${if (puoli == Puoli.hallitus) "NOT NULL" else "NULL"}"
        fun summat(h: String) = listOf("jaa", "ei", "tyhja", "poissa").joinToString { "sum(iif(h.party IS $h, g.$it, 0))" }
        val mista = """FROM votings v JOIN voting_groups g ON g.voting = v.id
            LEFT JOIN government_parties h
                ON h.party = g.party AND v.voted_at >= h.first_day AND v.voted_at < h.end_day
            WHERE $ehto AND EXISTS (SELECT 1 FROM government_parties k
                WHERE v.voted_at >= k.first_day AND v.voted_at < k.end_day)
            GROUP BY v.id
            HAVING sum($omalla AND g.jaa > g.ei) > 0 AND sum($omalla AND g.ei > g.jaa) > 0"""
        fun lista(teksti: String?) = (teksti ?: "").split(",").filter { it.isNotEmpty() }.sorted()
        Tulossivu(
            luku("SELECT count(*) FROM (SELECT v.id $mista)", arvot),
            rivit(
                """SELECT $AANESTYS, ${summat("NOT NULL")}, ${summat("NULL")},
                    group_concat(iif($omalla AND g.jaa > g.ei, g.party, NULL)),
                    group_concat(iif($omalla AND g.ei > g.jaa, g.party, NULL))
                $mista ORDER BY v.voted_at DESC, v.id DESC LIMIT ?""", arvot + raja,
            ) { Rintama(aanestys(it), aanet(it, 12), aanet(it, 16), lista(it.teksti(20)), lista(it.teksti(21))) },
        )
    }

    // Lupaus ja äänestys

    /**
     * Puolueen ohjelmat, jotka on varmasti julkaistu ennen kauden äänestyksiä. Tyhjä lista: aineistossa ei ole
     * ohjelmaa. Ohjelma ilman otteita: haku ei löytänyt kohtaa. Jos yleistä vaaliohjelmaa ei ole, mukaan tulevat
     * vaalien alla julkaistut teemaohjelmat. Sääntö on kaikille puolueille sama; perustelut: iOS:n Kanta.swift.
     */
    suspend fun lupaukset(
        puolue: String, ehto: Hakuehto, kausi: Vaalikausi, muutOhjelmat: Boolean = false,
    ): List<Ohjelmakohdat> = jonossa {
        val vuosi = kausi.vaalivuosi
        val nahdyt = HashSet<String>()
        val rivit = rivit(
            """SELECT $DOKUMENTTI, d.body FROM documents d
            WHERE d.party = ? AND ((d.type = 'vaaliohjelma' AND d.year = ?)
                ${if (muutOhjelmat) "OR (d.type = 'puolueohjelma' AND d.year < ? AND d.year >= ? - 4)" else ""}
                OR (d.type = 'puolueohjelma' AND d.year IN (? - 1, ?)))
            ORDER BY d.type DESC, d.year DESC, d.language != 'fi', length(d.body) DESC, d.id""",
            listOf<Any>(puolue, vuosi) + (if (muutOhjelmat) listOf(vuosi, vuosi) else emptyList()) + listOf(vuosi, vuosi),
        ) { dokumentti(it) to (it.teksti(7) ?: "") }.filter { (d, teksti) ->
            !d.onMuidenVaalienOhjelma && (d.onVaaliohjelma || d.vuosi != vuosi || d.onAlkuvuodelta(teksti))
        }
        val onYleinen = rivit.any { (d, _) -> d.onVaaliohjelma && !d.onTeemaohjelma }
        val kaikki = rivit.filter { (d, _) ->
            d.onVaaliohjelma || !onYleinen || (muutOhjelmat && (d.vuosi ?: Int.MAX_VALUE) < vuosi)
        }.map { (d, teksti) ->
            // Sama virke voi olla ohjelman kahdessa versiossa
            val otteet = Otteet.etsi(teksti, ehto).filter { ote -> nahdyt.add(ote.joinToString("") { it.teksti }) }
            Ohjelmakohdat(d, otteet, !onYleinen && (d.onVaaliohjelma || (d.vuosi ?: 0) >= vuosi - 1))
        }
        if (!onYleinen) {
            // Näytetään kaksi teemaohjelmaa, joissa aihe esiintyy useimmin; jos kohtaa ei löytynyt, yksi riittää
            val teemat = kaikki.filter { it.teemaohjelma }
            val osuneet = teemat.filter { it.otteet.isNotEmpty() }.sortedByDescending { it.otteet.size }
            (if (osuneet.isEmpty()) teemat.take(1) else osuneet.take(2)) +
                kaikki.filter { !it.teemaohjelma && it.otteet.isNotEmpty() }
        } else {
            // Samasta ohjelmasta voi olla kaksi versiota: tyhjä näytetään vain, jos kohtaa ei löytynyt mistään
            val vaali = kaikki.filter { it.ohjelma.onVaaliohjelma }
            vaali.filter { it.otteet.isNotEmpty() }.ifEmpty { vaali.take(1) } +
                kaikki.filter { !it.ohjelma.onVaaliohjelma && it.otteet.isNotEmpty() }
        }
    }

    /** Aiheen äänestykset ja puolueen ryhmän äänet, uusin ensin. Talousarvion kohdat jäävät pois. */
    suspend fun aiheenAanestykset(puolue: String, ehto: Hakuehto, kausi: Vaalikausi): List<Puolueaani> = jonossa {
        rivit(
            """SELECT $AANESTYS, g.jaa, g.ei, g.tyhja, g.poissa
            FROM votings v JOIN voting_groups g ON g.voting = v.id AND g.party = ?
            WHERE v.voted_at >= ? AND v.voted_at < ? AND coalesce(v.stage, '') != 'Budjetin alikohta'
                AND v.id IN (SELECT rowid FROM votings_fts WHERE votings_fts MATCH ?)
            ORDER BY v.voted_at DESC, v.id DESC""", listOf(puolue, kausi.alku, kausi.loppu, ehto.fts),
        ) { Puolueaani(aanestys(it), aanet(it, 12)) }
    }

    /** Puolueet, joilla oli kaudella oma eduskuntaryhmä. */
    suspend fun ryhmapuolueet(kausi: Vaalikausi): List<String> = jonossa {
        rivit(
            """SELECT DISTINCT g.party FROM votings v JOIN voting_groups g ON g.voting = v.id
            WHERE v.voted_at >= ? AND v.voted_at < ? AND g.party IS NOT NULL ORDER BY g.party""",
            listOf(kausi.alku, kausi.loppu),
        ) { it.getText(0) }
    }

    /** Vapaan haun ehdot: sama kaikille puolueille, joten porras valitaan koko aineistosta. */
    suspend fun vapaaAihe(kysely: String): Aihe? = jonossa {
        val portaat = Hakusanat.portaat(kysely, myosJokin = false)
        val ohjelmat = valitse(
            portaat, listOf(Hakurajaus(tyypit = setOf(Dokumenttityyppi.vaaliohjelma, Dokumenttityyppi.puolueohjelma))),
        ) ?: return@jonossa null
        val aanestykset = portaat.firstOrNull(::osuuAanestyksiin) ?: portaat.first()
        Aihe("vapaa", kysely, Vaalikausi.entries.toSet(), ohjelmat, aanestykset)
    }

    /** Äänestysten hakuehto näytettäväksi, esim. "ydinvoim*" tai "HE 113/2025 vp". */
    suspend fun aanestyshaunKuvaus(kysely: String): String? = jonossa {
        when (val haku = aanestyshaku(kysely)) {
            is Aanestyshaku.Asiakirja -> haku.tunnus
            is Aanestyshaku.Sanat -> haku.ehto.kuvaus
            else -> null
        }
    }

    // Apurit

    private sealed interface Aanestyshaku {
        data object Kaikki : Aanestyshaku
        data object EiHaettavaa : Aanestyshaku
        data class Asiakirja(val tunnus: String) : Aanestyshaku
        data class Sanat(val ehto: Hakuehto) : Aanestyshaku
    }

    private fun osuuAanestyksiin(ehto: Hakuehto) =
        luku("SELECT EXISTS (SELECT 1 FROM votings_fts WHERE votings_fts MATCH ?)", listOf(ehto.fts)) > 0

    /** Porras valitaan koko aineistosta, joten sama kysely tarkoittaa samaa kaikilla kausilla. */
    private fun aanestyshaku(kysely: String): Aanestyshaku {
        val siisti = kysely.trim()
        if (siisti.isEmpty()) return Aanestyshaku.Kaikki
        asiakirjatunnus.matchEntire(siisti)?.let {
            return Aanestyshaku.Asiakirja("${it.groupValues[1].uppercase()} ${it.groupValues[2]} vp")
        }
        val portaat = Hakusanat.portaat(siisti, myosJokin = false)
        val valittu = portaat.firstOrNull(::osuuAanestyksiin) ?: portaat.firstOrNull()
        return valittu?.let(Aanestyshaku::Sanat) ?: Aanestyshaku.EiHaettavaa
    }

    /** null = kyselyssä on tekstiä mutta ei yhtään hakusanaa, joten osumia ei ole. */
    private fun aanestysehto(rajaus: Aanestysrajaus): Pair<String, List<Any>>? {
        val ehdot = mutableListOf("v.voted_at >= ?", "v.voted_at < ?")
        val arvot = mutableListOf<Any>(rajaus.kausi.alku, rajaus.kausi.loppu)
        if (!rajaus.budjetti) ehdot += "coalesce(v.stage, '') != 'Budjetin alikohta'"
        when (val haku = aanestyshaku(rajaus.kysely)) {
            Aanestyshaku.Kaikki -> {}
            Aanestyshaku.EiHaettavaa -> return null
            is Aanestyshaku.Asiakirja -> { ehdot += "v.document_ref = ?"; arvot += haku.tunnus }
            is Aanestyshaku.Sanat -> {
                ehdot += "v.id IN (SELECT rowid FROM votings_fts WHERE votings_fts MATCH ?)"
                arvot += haku.ehto.fts
            }
        }
        return ehdot.joinToString(" AND ") to arvot
    }

    private fun ehto(rajaus: Hakurajaus): Pair<String, List<Any>> {
        val arvot = ArrayList<Any>()
        val ehto = buildString {
            rajaus.puolue?.let { append(" AND d.party = ?"); arvot += it }
            if (rajaus.tyypit.isNotEmpty()) {
                append(" AND d.type IN (${rajaus.tyypit.joinToString(",") { "?" }})")
                rajaus.tyypit.forEach { tyyppi -> arvot += tyyppi.name }
            }
            rajaus.vuosi?.let { append(" AND d.year = ?"); arvot += it }
        }
        return ehto to arvot
    }

    private fun <T> rivit(sql: String, arvot: List<Any> = emptyList(), lue: (SQLiteStatement) -> T): List<T> {
        val lause = yhteys.prepare(sql)
        try {
            arvot.forEachIndexed { i, arvo -> if (arvo is Int) lause.bindLong(i + 1, arvo.toLong()) else lause.bindText(i + 1, arvo as String) }
            return buildList { while (lause.step()) add(lue(lause)) }
        } finally {
            lause.close()
        }
    }

    private fun luku(sql: String, arvot: List<Any> = emptyList()): Int = rivit(sql, arvot) { it.getInt(0) }.first()

    companion object {
        const val RAKENNEVERSIO = "2"
        private const val DOKUMENTTI = "d.id, d.title, d.party, d.type, d.year, d.published_at, d.url"
        private const val AANESTYS = "v.id, v.voting_id, v.voted_at, v.title, v.item_title, v.stage, v.document_ref, " +
            "v.jaa, v.ei, v.tyhja, v.poissa, v.has_result_page"
        private val asiakirjatunnus = Regex("([A-Za-zÅÄÖåäö]{1,5})\\s+([0-9]+/[0-9]{4})(\\s+vp)?")

        private fun SQLiteStatement.teksti(i: Int): String? = if (isNull(i)) null else getText(i)

        private fun dokumentti(r: SQLiteStatement) = Dokumentti(
            id = r.getInt(0), otsikko = r.teksti(1) ?: "Nimetön", puolue = r.teksti(2), tyyppi = r.teksti(3) ?: "",
            vuosi = if (r.isNull(4)) null else r.getInt(4), julkaistu = Paivays.suomeksi(r.teksti(5)), lahde = osoite(r.teksti(6)),
        )

        private fun aanestys(r: SQLiteStatement) = Aanestys(
            id = r.getInt(0), tunnus = r.teksti(1) ?: "", aika = r.teksti(2), otsikko = r.teksti(3) ?: "",
            // Yhdistetyissä asioissa nimikkeet on erotettu pystyviivalla
            asia = (r.teksti(4) ?: "").split("|").filter { it.isNotEmpty() }.joinToString("\n") { it.trim() },
            vaihe = r.teksti(5), asiakirja = r.teksti(6), tulos = aanet(r, 7), onTulossivu = r.getInt(11) == 1,
        )

        private fun aanet(r: SQLiteStatement, i: Int) = Aanimaarat(r.getInt(i), r.getInt(i + 1), r.getInt(i + 2), r.getInt(i + 3))

        /** Vain http(s); puheenvuorojen osoitteissa on välilyöntejä, jotka koodataan. */
        fun osoite(teksti: String?): String? {
            if (teksti == null || !(teksti.startsWith("https://") || teksti.startsWith("http://"))) return null
            return buildString {
                for (tavu in teksti.toByteArray()) {
                    val c = tavu.toInt() and 0xFF
                    if (c <= 0x20 || c >= 0x7F || c.toChar() in "\"<>\\^`{|}") append("%%%02X".format(c)) else append(c.toChar())
                }
            }
        }

        /** FTS5:n katkelma paloiksi; rivinvaihdot ja peräkkäiset välit yhdeksi väliksi. */
        fun palat(katkelma: String): List<Pala> = buildList {
            katkelma.replace(Regex("[\\s\\u0085\\p{Z}]+"), " ").split('\u0002').forEachIndexed { i, osa ->
                val loppu = if (i > 0) osa.indexOf('\u0003') else -1
                if (loppu < 0) {
                    if (osa.isNotEmpty()) add(Pala(osa, false))
                } else {
                    add(Pala(osa.substring(0, loppu), true))
                    if (loppu + 1 < osa.length) add(Pala(osa.substring(loppu + 1), false))
                }
            }
        }
    }
}
