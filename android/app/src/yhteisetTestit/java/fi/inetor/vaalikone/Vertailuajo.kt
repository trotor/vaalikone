package fi.inetor.vaalikone

import fi.inetor.vaalikone.data.*
import java.security.MessageDigest
import kotlinx.coroutines.runBlocking

/**
 * Sovelluksen laskelmat oikealla kannalla riveinä. iOS:n VertailuajoTests kirjoittaa samat rivit, ja tiedostojen
 * pitää olla samat: näin molemmat sovellukset näyttävät samat tulokset. Ohje: android/README.md.
 */
object Vertailuajo {
    private val puolueet = listOf("KD", "KESK", "KOK", "LIIK", "PS", "RKP", "SDP", "VAS", "VIHR")
    private val kyselyt = listOf(
        "ydinvoima", "perintövero", "ilmastolaki", "lapsilisä", "mitä mieltä ollaan koulutuksesta ja työllisyydestä",
        "tuulivoimalle", "EU", "HE 113/2025", "sosiaali- ja terveyspalvelut", "🙂", "",
    )

    fun rivit(kanta: Kanta, aiheet: List<Aihe>, kyselysarjat: List<Puoluekysely>): List<String> = runBlocking {
        buildList {
            for (aihe in aiheet) for (kausi in Vaalikausi.entries) for (puolue in puolueet) {
                for (muut in listOf(false, true)) for (o in kanta.lupaukset(puolue, aihe.ohjelmahaku, kausi, muut)) {
                    add("L|${aihe.id}|${kausi.name}|$puolue|$muut|${o.ohjelma.id}|${o.teemaohjelma}|${o.otteet.size}")
                    o.otteet.forEach { add("O|${palat(it)}") }
                }
                for (a in kanta.aiheenAanestykset(puolue, aihe.aanestyshaku, kausi))
                    add("A|${aihe.id}|${kausi.name}|$puolue|${a.aanestys.id}|${a.aanet.jaa}|${a.aanet.ei}|${a.aanestys.onLopullinen}")
            }
            for (k in kyselyt) {
                val haku = kanta.hae(k)
                add("H|$k|${haku.ehto?.kuvaus ?: "-"}|${haku.sivu.yhteensa}")
                for (t in haku.sivu.tulokset) {
                    add("HT|${t.dokumentti.id}|${t.dokumentti.lahde ?: "-"}|${palat(t.kohta)}")
                    val luku = Lukuteksti(kanta.teksti(t.dokumentti.id), haku.ehto?.termit ?: emptyList())
                    add("K|${luku.kappaleet.size}|${luku.osumat.joinToString(",")}|${luku.alku}|${tiiviste(luku.kappaleet.joinToString("\n") { it.teksti })}")
                }
                val vertailu = kanta.vertaa(k, listOf("SDP", "KOK", "VIHR"))
                add("V|${vertailu.ehto?.kuvaus ?: "-"}|${vertailu.sivut.joinToString { (p, s) -> "$p ${s.yhteensa} ${s.tulokset.map { it.dokumentti.id }}" }}")
                kanta.aiheenEhto(k)?.let { ehto ->
                    add("Y|${kanta.aiheVuosittain(ehto).joinToString { "${it.vuosi} ${it.osuus.osumat}/${it.osuus.kaikki}" }}")
                    add("P|${kanta.aihePuolueittain(ehto, 2024).joinToString { "${it.puolue} ${it.osuus.osumat}/${it.osuus.kaikki}" }}")
                }
                add("KU|${kanta.aanestyshaunKuvaus(k) ?: "-"}")
                for (kausi in Kausi.entries) for (budjetti in listOf(true, false)) {
                    val r = Aanestysrajaus(kausi, k, budjetti)
                    val parit = kanta.puolueparit(r)
                    add("PA|${parit.joinToString { "${it.id} ${it.samaa.osumat}/${it.samaa.kaikki}" }}")
                    parit.lastOrNull()?.let { p ->
                        val e = kanta.erimielisyydet(p.a, p.b, r)
                        add("E|${e.yhteensa}|${e.tulokset.joinToString(",") { "${it.aanestys.id}:${it.a.jaa}-${it.b.ei}" }}")
                    }
                    val h = kanta.hajonnat(r)
                    add("HA|${h.yhteensa}|${h.tulokset.joinToString(",") { "${it.aanestys.id}:${it.puolue}" }}")
                    for (puoli in Puoli.entries) {
                        val s = kanta.rintamat(r, puoli)
                        add("R|${s.yhteensa}|${s.tulokset.joinToString(",") { "${it.aanestys.id}:${it.jaa.joinToString("+")}/${it.ei.joinToString("+")}:${it.hallitus.jaa}:${it.oppositio.ei}" }}")
                    }
                    for (a in kanta.aanestykset(r).tulokset)
                        add("Ä|${a.id}|${a.paiva}|${a.istuntonumero}|${a.lahde ?: "-"}|${a.vaihtoehdot?.first ?: "-"}|${a.vaihtoehdot?.second ?: "-"}|${a.asia.replace("\n", "/")}")
                }
            }
            for (kysely in kyselysarjat.sortedBy { it.id }) for (jako in 2..5) {
                val vastaukset = kysely.kohdat.mapIndexed { i, k -> k.id to if (i % jako == 0) Vastaus.eri else Vastaus.samaa }.toMap()
                val tulokset = Kysely.tulokset(kysely.kohdat, vastaukset) ?: continue
                add("T|${kysely.id}|$jako|${tulokset.joinToString { "${it.puolue} ${Math.round(it.osuus * 1_000_000)} ${it.vaitteita}" }}|${Kysely.lahimmat(tulokset).size}")
            }
        }
    }

    private fun palat(palat: List<Pala>) = java.text.Normalizer.normalize(
        palat.joinToString("") { if (it.osuma) "[${it.teksti}]" else it.teksti }, java.text.Normalizer.Form.NFC)

    private fun tiiviste(teksti: String) =
        MessageDigest.getInstance("SHA-256").digest(teksti.toByteArray()).take(8).joinToString("") { "%02x".format(it) }
}
