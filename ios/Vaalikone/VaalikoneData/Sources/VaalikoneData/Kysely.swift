import Foundation

/// Kyselyn väite ja äänestys, johon sitä verrataan (`Resources/kysymykset.json`).
public struct Vaite: Decodable, Sendable, Hashable {
    public enum Puoli: String, Decodable, Sendable { case jaa, ei }

    public let aihe: String
    public let teksti: String
    public let aanestystunnus: String
    /// Kumpi ääni tarkoitti samaa mieltä väitteen kanssa.
    public let samaaMielta: Puoli
    public let selitys: String

    private enum CodingKeys: String, CodingKey {
        case aihe = "topic", teksti = "statement", aanestystunnus = "voting_id"
        case samaaMielta = "agree_side", selitys = "explanation"
    }

    public static func kaikki() throws -> [Vaite] {
        guard let osoite = Bundle.module.url(forResource: "kysymykset", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode([Vaite].self, from: Data(contentsOf: osoite))
    }
}

public enum Vastaus: Sendable, Hashable { case samaa, eri, ohitettu }

public struct Kyselykohta: Sendable, Hashable, Identifiable {
    public let vaite: Vaite
    public let aanestys: Aanestys
    /// Puolueen ryhmien äänet yhteensä.
    public let aanet: [String: Aanimaarat]
    public var id: String { vaite.aanestystunnus }

    public init(vaite: Vaite, aanestys: Aanestys, aanet: [String: Aanimaarat]) {
        self.vaite = vaite
        self.aanestys = aanestys
        self.aanet = aanet
    }

    /// Osuus puolueen jaa- ja ei-äänistä, jotka olivat vastauksen kannalla.
    /// nil: väite ohitettiin tai puolueella ei ollut jaa- eikä ei-ääniä.
    public func yhteensopivuus(_ puolue: String, _ vastaus: Vastaus) -> Double? {
        guard vastaus != .ohitettu, let a = aanet[puolue], a.jaa + a.ei > 0 else { return nil }
        let jaa = Double(a.jaa) / Double(a.jaa + a.ei)
        return (vaite.samaaMielta == .jaa) == (vastaus == .samaa) ? jaa : 1 - jaa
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
        guard vastattuja(vastaukset) >= vahintaan else { return nil }
        return puolueet.compactMap { puolue -> Kyselytulos? in
            let arvot = kohdat.compactMap { $0.yhteensopivuus(puolue, vastaukset[$0.id] ?? .ohitettu) }
            guard !arvot.isEmpty else { return nil }
            return Kyselytulos(puolue: puolue, osuus: arvot.reduce(0, +) / Double(arvot.count), vaitteita: arvot.count)
        }
        .sorted { ($1.osuus, $0.puolue) < ($0.osuus, $1.puolue) }
    }

    public static func vastattuja(_ vastaukset: [String: Vastaus]) -> Int {
        vastaukset.values.count { $0 != .ohitettu }
    }

    /// Puolueet, joiden ero lähimpään on alle viisi prosenttiyksikköä (lähin itse mukana).
    public static func lahimmat(_ tulokset: [Kyselytulos]) -> [Kyselytulos] {
        guard let paras = tulokset.first else { return [] }
        return tulokset.filter { paras.osuus - $0.osuus < pieniEro }
    }
}
