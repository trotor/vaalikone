package fi.inetor.vaalikone.data

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

/** Kysely ja tieto siitä, mistä se saatiin. */
data class Kyselysarja(
    val kysely: Puoluekysely, val alkupera: Alkupera,
    /** Epätosi, jos palvelinta ei tavoitettu tai sen kyselyä ei saatu: palvelimella voi olla uudempi. */
    val tarkistettu: Boolean,
) {
    enum class Alkupera { palvelin, valimuisti, mukana }

    val id: String get() = kysely.id
}

/**
 * Kyselyt sovelluksen mukana ja palvelimelta. Pyynnössä on vain kyselyn tunnus: vastauksia ei lähetetä koskaan,
 * ja kaikki palvelimen kyselyt haetaan aina, joten haku ei kerro, mikä kiinnostaa.
 */
class Kyselylahde(
    mukana: List<String>, private val valimuisti: File, private val lataa: (id: String) -> String = verkosta(PALVELIN),
) {
    private val mukanaTulevat = mukana.map { json.decodeFromString<Puoluekysely>(it) }

    /** Kyselyt ilman verkkoa: mukana tulevat ja aiemmin haetut, kustakin uudempi versio. */
    fun paikalliset(): List<Kyselysarja> = sarjat(emptyMap(), null)

    /** Kyselyt palvelimen tarkistuksen jälkeen. Jos palvelinta ei tavoiteta, samat kuin paikalliset. */
    suspend fun hae(): List<Kyselysarja> = withContext(Dispatchers.IO) {
        val (data, perus) = hae(PERUSKYSELY) ?: return@withContext paikalliset()
        val muut = tarjolla(data).filter { it != perus.id }
        val haetut = coroutineScope { muut.map { id -> async { hae(id) } }.awaitAll() }
            .filterNotNull().associate { it.second.id to it.second } + (perus.id to perus)
        valimuistissa().filter { it != perus.id && it !in muut }.forEach { tiedosto(it).delete() }
        sarjat(haetut, muut.toSet() - haetut.keys)
    }

    private fun hae(id: String): Pair<String, Puoluekysely>? = try {
        val data = lataa(id)
        val kysely = vastauksesta(data)
        if (kysely.id != id) null else {
            runCatching { valimuisti.mkdirs(); tiedosto(id).korvaa(data.toByteArray()) }
            data to kysely
        }
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    /** `tarkistamatta`: kyselyt, joita palvelin tarjoaa mutta joita ei saatu; null, jos palvelinta ei tavoitettu. */
    private fun sarjat(haetut: Map<String, Puoluekysely>, tarkistamatta: Set<String>?): List<Kyselysarja> {
        val parhaat = HashMap<String, Kyselysarja>()
        fun ehdota(kysely: Puoluekysely, alkupera: Kyselysarja.Alkupera) {
            if ((parhaat[kysely.id]?.kysely?.versio ?: Int.MIN_VALUE) > kysely.versio) return
            parhaat[kysely.id] = Kyselysarja(kysely, alkupera, tarkistamatta != null && kysely.id !in tarkistamatta)
        }
        mukanaTulevat.forEach { ehdota(it, Kyselysarja.Alkupera.mukana) }
        for (id in valimuistissa()) {
            if (id in haetut) continue
            val kysely = runCatching { vastauksesta(tiedosto(id).readText()) }.getOrNull()
            if (kysely?.id == id) ehdota(kysely, Kyselysarja.Alkupera.valimuisti)
        }
        haetut.values.forEach { ehdota(it, Kyselysarja.Alkupera.palvelin) }
        return parhaat.values.sortedWith(
            compareBy({ jarjestys.indexOf(it.id).let { i -> if (i < 0) Int.MAX_VALUE else i } }, { it.kysely.nimi }, { it.id }),
        )
    }

    private fun tiedosto(id: String) = File(valimuisti, "kysely-$id.json")

    private fun valimuistissa(): List<String> = (valimuisti.list() ?: emptyArray())
        .filter { it.startsWith("kysely-") && it.endsWith(".json") }.map { it.removePrefix("kysely-").removeSuffix(".json") }

    companion object {
        const val PALVELIN = "https://vaalidata.inetor.fi/mcp"
        const val PERUSKYSELY = "puoluekysely"
        private val jarjestys = listOf("pikakysely", PERUSKYSELY, "talous", "tyo", "sote", "ymparisto", "turvallisuus", "tuoreet")
        private const val ENINTAAN = 20
        private const val SUURIN_VASTAUS = 1_000_000
        private val turvallinenTunnus = Regex("[a-z0-9][a-z0-9-]{0,39}")
        private val json = Json { ignoreUnknownKeys = true }

        // MCP-työkalukutsun vastaus. Palvelin on tilaton, joten kättelyä ei tarvita.
        private fun sisalto(data: String): JsonElement =
            json.parseToJsonElement(data).jsonObject.getValue("result").jsonObject.getValue("structuredContent")

        fun vastauksesta(data: String): Puoluekysely = json.decodeFromJsonElement(sisalto(data))

        /** Palvelimen kyselyjen tunnukset. Tunnuksesta tulee tiedostonimi, joten vain turvalliset kelpaavat. */
        fun tarjolla(data: String): List<String> = runCatching {
            sisalto(data).jsonObject.getValue("available").jsonArray.map { it.jsonObject.getValue("id").jsonPrimitive.content }
        }.getOrDefault(emptyList()).filter(turvallinenTunnus::matches).distinct().take(ENINTAAN)

        fun pyynto(id: String): String =
            """{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"questionnaire","arguments":{"questionnaire_id":"$id"}}}"""

        fun verkosta(osoite: String): (String) -> String = { id ->
            val yhteys = URL(osoite).openConnection() as HttpURLConnection
            try {
                yhteys.connectTimeout = 4000
                yhteys.readTimeout = 4000
                yhteys.requestMethod = "POST"
                yhteys.doOutput = true
                yhteys.setRequestProperty("Content-Type", "application/json")
                yhteys.setRequestProperty("Accept", "application/json, text/event-stream")
                // Oletus kertoisi puhelimen mallin ja Android-version
                yhteys.setRequestProperty("User-Agent", "Louhi")
                yhteys.outputStream.use { it.write(pyynto(id).toByteArray()) }
                if (yhteys.responseCode != 200) throw IOException("HTTP ${yhteys.responseCode}")
                yhteys.inputStream.use { virta ->
                    val runko = ByteArrayOutputStream()
                    val puskuri = ByteArray(16_384)
                    while (true) {
                        val n = virta.read(puskuri)
                        if (n < 0) break
                        runko.write(puskuri, 0, n)
                        if (runko.size() > SUURIN_VASTAUS) throw IOException("liian suuri vastaus")
                    }
                    runko.toString("UTF-8")
                }
            } finally {
                yhteys.disconnect()
            }
        }
    }
}
