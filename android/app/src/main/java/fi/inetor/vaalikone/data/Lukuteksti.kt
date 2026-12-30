package fi.inetor.vaalikone.data

data class Kappale(val teksti: String, val osuu: Boolean)

/**
 * Dokumentin teksti kappaleina laiskaa listaa varten (pisimmissä on yli 500 000 merkkiä).
 * Vain välejä ja rivinvaihtoja muutetaan; sanat ja PDF:n tavuviivat jäävät ennalleen.
 */
class Lukuteksti(teksti: String, termit: List<String>) {
    val kappaleet: List<Kappale>
    /** Kappaleet, joissa on osuma. */
    val osumat: List<Int>
    /** Paikka `osumat`-listassa, josta lukeminen alkaa: ensimmäinen kappale, jossa on eniten eri hakusanoja. */
    val alku: Int

    init {
        val osuneet = ArrayList<Int>()
        var parasPaikka = 0
        var parasSanoja = 0
        kappaleet = kappaleiksi(teksti).mapIndexed { i, osa ->
            val kohdat = Hakusanat.osumat(osa, termit)
            if (kohdat.isNotEmpty()) {
                val sanat = kohdat.map { osa.substring(it).lowercase() }
                val eri = termit.count { t -> sanat.any { it.startsWith(t) } }
                if (eri > parasSanoja) { parasPaikka = osuneet.size; parasSanoja = eri }
                osuneet += i
            }
            Kappale(osa, kohdat.isNotEmpty())
        }
        osumat = osuneet
        alku = parasPaikka
    }

    companion object {
        private const val PISIN = 900
        private val rivinvaihto = Regex("\\r\\n|[\\n\\r\\u000B\\u000C\\u0085\\u2028\\u2029]")

        fun kappaleiksi(teksti: String): List<String> {
            val tulos = ArrayList<String>()
            val nykyinen = StringBuilder()
            fun paata() {
                if (nykyinen.isNotEmpty()) tulos += jaa(nykyinen.toString())
                nykyinen.clear()
            }
            for (rivi in teksti.split(rivinvaihto)) {
                val siisti = siisti(rivi)
                if (siisti.isEmpty()) { paata(); continue }
                // PDF:n rivitys katkeaa kesken virkkeen: pienellä alkava rivi jatkaa edellistä
                if (nykyinen.isNotEmpty() && siisti[0].isLowerCase()) {
                    nykyinen.append(' ').append(siisti)
                } else {
                    paata()
                    nykyinen.append(siisti)
                }
            }
            paata()
            return tulos
        }

        /** Pitkä kappale virkkeiden rajoilta osiin, jotta osumaan voi vierittää. */
        private fun jaa(teksti: String): List<String> {
            if (teksti.length <= PISIN) return listOf(teksti)
            val tulos = ArrayList<String>()
            val osa = StringBuilder()
            for (sana in teksti.split(" ")) {
                if (osa.length + 1 > PISIN / 2 && osa.isNotEmpty() && osa.last() in ".!?" && sana.firstOrNull()?.isUpperCase() == true) {
                    tulos += osa.toString()
                    osa.clear()
                }
                if (osa.isNotEmpty()) osa.append(' ')
                osa.append(sana)
            }
            if (osa.isNotEmpty()) tulos += osa.toString()
            return tulos
        }
    }
}
