import Foundation

public enum Vastaus: String, Codable, Sendable, Hashable { case samaa, eri, ohitettu }

/// Kyselyn väite ja äänestys, johon sitä verrataan. Äänet tulevat kyselyn mukana, jotta uusi
/// kysely toimii, vaikka sovelluksen oma aineisto olisi vanhempi.
public struct Kyselykohta: Decodable, Sendable, Hashable, Identifiable {
    public enum Puoli: String, Decodable, Sendable { case jaa, ei }

    public let numero: Int
    public let aihe: String
    public let teksti: String
    public let aanestystunnus: String
    /// Kumpi ääni tarkoitti samaa mieltä väitteen kanssa.
    public let samaaMielta: Puoli
    public let selitys: String
    /// Äänestyksen päivä muodossa 2024-06-28.
    public let paiva: String?
    public let asiakirja: String?
    public let osoite: String?
    /// Puolueen ryhmien äänet yhteensä.
    public let aanet: [String: Aanimaarat]
    /// Sama väite eri kyselyissä on sama kohta. Jos sanamuoto tai puoli muuttuu, vanha vastaus ei enää päde.
    public var id: String { "\(aanestystunnus)|\(samaaMielta.rawValue)|\(teksti)" }
    /// Osoite tulee verkosta: vain eduskunnan sivut kelpaavat linkiksi.
    public var lahde: URL? {
        guard let url = osoite.flatMap(URL.init(string:)), url.scheme == "https",
              url.host() == "www.eduskunta.fi" else { return nil }
        return url
    }

    private enum CodingKeys: String, CodingKey {
        case numero = "number", aihe = "topic", teksti = "statement", aanestystunnus = "voting_id"
        case samaaMielta = "agree_side", selitys = "explanation", paiva = "voted_on"
        case asiakirja = "document_ref", osoite = "url", aanet = "votes"
    }

    /// Osuus puolueen jaa- ja ei-äänistä, jotka olivat vastauksen kannalla.
    /// nil: väite ohitettiin tai puolueella ei ollut jaa- eikä ei-ääniä.
    public func yhteensopivuus(_ puolue: String, _ vastaus: Vastaus) -> Double? {
        guard vastaus != .ohitettu, let a = aanet[puolue], a.jaa + a.ei > 0 else { return nil }
        let jaa = Double(a.jaa) / Double(a.jaa + a.ei)
        return (samaaMielta == .jaa) == (vastaus == .samaa) ? jaa : 1 - jaa
    }
}

public struct Puoluekysely: Decodable, Sendable, Hashable {
    public let id: String
    public let versio: Int
    public let nimi: String
    /// Puuttuu vanhasta kyselymuodosta.
    public let kuvaus: String?
    public let luonnos: Bool
    public let paivitetty: String
    public let kohdat: [Kyselykohta]

    private enum CodingKeys: String, CodingKey {
        case rakenne = "schema_version", id, versio = "version", nimi = "title", tila = "status"
        case kuvaus = "description", paivitetty = "updated_at", kohdat = "questions"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard try c.decode(Int.self, forKey: .rakenne) == 1 else {
            throw DecodingError.dataCorruptedError(forKey: .rakenne, in: c, debugDescription: "tuntematon rakenne")
        }
        id = try c.decode(String.self, forKey: .id)
        versio = try c.decode(Int.self, forKey: .versio)
        nimi = try c.decode(String.self, forKey: .nimi)
        kuvaus = try c.decodeIfPresent(String.self, forKey: .kuvaus)
        luonnos = try c.decode(String.self, forKey: .tila) != "published"
        paivitetty = try c.decode(String.self, forKey: .paivitetty)
        kohdat = try c.decode([Kyselykohta].self, forKey: .kohdat)
        guard kohdat.count >= Kysely.vahintaan, Set(kohdat.map(\.numero)).count == kohdat.count,
              Set(kohdat.map(\.id)).count == kohdat.count,
              kohdat.allSatisfy({ $0.aanet.values.allSatisfy { min($0.jaa, $0.ei, $0.tyhja, $0.poissa) >= 0 } }) else {
            throw DecodingError.dataCorruptedError(forKey: .kohdat, in: c, debugDescription: "virheelliset väitteet")
        }
    }

    /// Arvio vastausajasta: noin 12 sekuntia väitettä kohti.
    public var minuutteja: Int { max(1, Int((Double(kohdat.count) / 5).rounded())) }

    /// Vuodet, joilta kyselyn äänestykset ovat, esim. "vuosilta 2020–2025".
    public var vuosilta: String? {
        let vuodet = kohdat.compactMap { $0.paiva.map { String($0.prefix(4)) } }
        guard let alku = vuodet.min(), let loppu = vuodet.max() else { return nil }
        return alku == loppu ? "vuodelta \(alku)" : "vuosilta \(alku)–\(loppu)"
    }
}

public struct Kyselytulos: Sendable, Hashable, Identifiable {
    public let puolue: String
    /// Keskiarvo välillä 0–1.
    public let osuus: Double
    /// Väitteet, joissa puolueella oli ääniä.
    public let vaitteita: Int
    public var id: String { puolue }
}

public enum Kysely {
    public static let puolueet = ["KOK", "PS", "RKP", "KD", "SDP", "KESK", "VIHR", "VAS", "LIIK"]
    public static let vahintaan = 8
    /// Tätä pienempi ero ei erota puolueita toisistaan.
    public static let pieniEro = 0.05

    /// Lähin puolue ensin; nil, jos vastauksia on alle kahdeksan.
    public static func tulokset(_ kohdat: [Kyselykohta], _ vastaukset: [String: Vastaus]) -> [Kyselytulos]? {
        guard vastattuja(kohdat, vastaukset) >= vahintaan else { return nil }
        return puolueet.compactMap { puolue -> Kyselytulos? in
            let arvot = kohdat.compactMap { $0.yhteensopivuus(puolue, vastaukset[$0.id] ?? .ohitettu) }
            guard !arvot.isEmpty else { return nil }
            return Kyselytulos(puolue: puolue, osuus: arvot.reduce(0, +) / Double(arvot.count), vaitteita: arvot.count)
        }
        .sorted { ($1.osuus, $0.puolue) < ($0.osuus, $1.puolue) }
    }

    /// Vastaukset tämän kyselyn väitteisiin. Vastauksissa voi olla muidenkin kyselyjen väitteitä.
    public static func vastattuja(_ kohdat: [Kyselykohta], _ vastaukset: [String: Vastaus]) -> Int {
        kohdat.count { (vastaukset[$0.id] ?? .ohitettu) != .ohitettu }
    }

    /// Puolueet, joiden ero lähimpään on alle viisi prosenttiyksikköä (lähin itse mukana).
    public static func lahimmat(_ tulokset: [Kyselytulos]) -> [Kyselytulos] {
        guard let paras = tulokset.first else { return [] }
        return tulokset.filter { paras.osuus - $0.osuus < pieniEro }
    }
}
