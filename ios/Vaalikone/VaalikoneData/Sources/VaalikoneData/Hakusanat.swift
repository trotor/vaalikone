import Foundation

/// Yksi tapa hakea: sanojen alut ja se, vaaditaanko kaikki.
public struct Hakuehto: Sendable, Hashable {
    public let termit: [String]
    public let kaikki: Bool

    /// Näytetään käyttäjälle, esim. "ydinvoim* ja verotu*".
    public var kuvaus: String { termit.map { $0 + "*" }.joined(separator: kaikki ? " ja " : " tai ") }

    /// Jokainen sana on lainausmerkeissä, joten käyttäjän syöte ei voi olla FTS5:n syntaksia.
    var fts: String {
        termit.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"*" }
            .joined(separator: kaikki ? " AND " : " OR ")
    }
}

/// Hakusanat käyttäjän tekstistä. `vartalot` on sama katkaisu kuin palvelinpuolen
/// `query/hybrid_search.py:search_terms`; sanalistan muutokset pitää tehdä molempiin.
public enum Hakusanat {
    static let yleissanat = Set("""
    mitä mikä mitkä miten millä missä mistä mihin milloin miksi kuka ketkä kenen kuinka
    onko ovatko oliko olisiko voiko pitäisikö onks ole ovat oli olla olisi on ei eivät
    ja tai sekä että kun jos niin kuin myös vain sen se ne nämä tämä tuo siitä siihen sitä
    mutta eli joka jotka jota jonka mitään kaikki eri esim noin paljon hyvin voi voisi
    pitäisi tulee tulisi sanoo sanovat sanotaan sanoneet kertoo kerro vertaa vertaile
    kanta kantaa kannat suhtautuu suhtautuvat ajattelee ajattelevat haluaa haluavat
    asiasta asiaan osalta liittyen mukaan koskien suhteen kohtaan
    puolue puolueet puolueen puolueiden puolueita puolueilla
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    static let enintaan = 8

    /// Hakutavat tarkimmasta väljimpään; käytetään ensimmäistä, jolla on osumia.
    /// Pelkkä vartalo on usein liian väljä ("perintövero" → "perintö"), joten ensin
    /// kokeillaan sanaa ilman viimeistä kirjainta ("perintöver"). `myosJokin` lisää
    /// viimeiseksi haun, jolle riittää yksikin sana; laskelmissa sitä ei käytetä.
    public static func portaat(_ kysely: String, myosJokin: Bool) -> [Hakuehto] {
        let sanat = kokonaiset(kysely)
        guard !sanat.isEmpty else { return [] }
        let tarkat = eriSanat(sanat.map { onLyhyt($0) ? $0 : String($0.dropLast()) })
        var portaat = [Hakuehto(termit: tarkat, kaikki: true),
                       Hakuehto(termit: eriSanat(sanat.map(katkaise)), kaikki: true)]
        if myosJokin, tarkat.count > 1 { portaat.append(Hakuehto(termit: tarkat, kaikki: false)) }
        return portaat
    }

    static func vartalot(_ kysely: String) -> [String] { eriSanat(kokonaiset(kysely).map(katkaise)) }

    /// Pienaakkosin, ilman yleissanoja. Kaksikirjaimiset lyhenteet (EU, PS) pidetään
    /// vain isoilla kirjoitettuina.
    private static func kokonaiset(_ kysely: String) -> [String] {
        sanat(kysely).compactMap { alue in
            let raaka = String(kysely[alue])
            let pieni = raaka.lowercased().precomposedStringWithCanonicalMapping
            if pieni.count < 3, !(pieni.count == 2 && onIsoilla(raaka)) { return nil }
            return yleissanat.contains(pieni) ? nil : pieni
        }
    }

    private static func eriSanat(_ sanat: [String]) -> [String] {
        var nahdyt = Set<String>()
        return Array(sanat.filter { nahdyt.insert($0).inserted }.prefix(enintaan))
    }

    private static func onLyhyt(_ sana: String) -> Bool { sana.count <= 5 || sana.allSatisfy(\.isNumber) }

    static func katkaise(_ sana: String) -> String {
        onLyhyt(sana) ? sana : String(sana.prefix(max(5, sana.count - 4)))
    }

    private static func onIsoilla(_ sana: String) -> Bool {
        sana == sana.uppercased() && sana != sana.lowercased()
    }

    /// Sanojen paikat. Alaviiva erottaa sanat kuten FTS5:n unicode61 (Pythonin \w ei erota).
    static func sanat(_ teksti: String) -> [Range<String.Index>] {
        var tulos: [Range<String.Index>] = []
        var alku: String.Index?
        var i = teksti.startIndex
        while i < teksti.endIndex {
            let c = teksti[i]
            if c.isLetter || c.isNumber {
                if alku == nil { alku = i }
            } else if let a = alku {
                tulos.append(a..<i)
                alku = nil
            }
            i = teksti.index(after: i)
        }
        if let a = alku { tulos.append(a..<teksti.endIndex) }
        return tulos
    }

    /// Kohdat, joissa sana alkaa jollakin hakusanalla (sama ehto kuin FTS5:n etuliitehaussa).
    public static func osumat(_ teksti: String, termit: [String]) -> [Range<String.Index>] {
        guard !termit.isEmpty else { return [] }
        let alueet = sanat(teksti)
        let sanat = alueet.map { teksti[$0].lowercased().precomposedStringWithCanonicalMapping }
        // Usean sanan termi on fraasi: sanat peräkkäin, viimeisestä riittää alku
        let fraasit = termit.map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
        return alueet.indices.compactMap { i in
            let pituudet = fraasit.filter { f in
                i + f.count <= sanat.count && sanat[i + f.count - 1].hasPrefix(f[f.count - 1])
                    && zip(sanat[i...], f.dropLast()).allSatisfy(==)
            }.map(\.count)
            return pituudet.max().map { alueet[i].lowerBound..<alueet[i + $0 - 1].upperBound }
        }
    }
}
