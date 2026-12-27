import Foundation

/// Kysely ja tieto siitä, mistä se saatiin.
public struct Kyselysarja: Sendable, Hashable, Identifiable {
    public enum Alkupera: Sendable, Hashable { case palvelin, valimuisti, mukana }

    public let kysely: Puoluekysely
    public let alkupera: Alkupera
    /// Epätosi, jos palvelinta ei tavoitettu tai sen kyselyä ei saatu: palvelimella voi olla uudempi.
    public let tarkistettu: Bool
    public var id: String { kysely.id }
}

/// Kyselyt sovelluksen mukana ja palvelimelta. Pyynnössä on vain kyselyn tunnus: vastauksia ei
/// lähetetä koskaan, ja kaikki palvelimen kyselyt haetaan aina, joten haku ei kerro, mikä kiinnostaa.
/// Kysely toimii mukana tulevana, vaikka palvelin ei vielä tuntisi sitä.
public struct Kyselylahde: Sendable {
    public static let palvelin = URL(string: "https://vaalidata.inetor.fi/mcp")!
    public static let peruskysely = "puoluekysely"
    private static let jarjestys = ["pikakysely", peruskysely, "talous", "tyo", "sote", "ymparisto", "turvallisuus", "tuoreet"]
    private static let enintaan = 20

    private let osoite: URL
    private let valimuisti: URL
    private let istunto: URLSession

    /// `valimuisti` on kansio.
    public init(osoite: URL = palvelin, valimuisti: URL = .cachesDirectory) {
        self.init(osoite: osoite, valimuisti: valimuisti, asetukset: .ephemeral)
    }

    init(osoite: URL, valimuisti: URL, asetukset: URLSessionConfiguration) {
        self.osoite = osoite
        self.valimuisti = valimuisti
        asetukset.timeoutIntervalForRequest = 4
        asetukset.timeoutIntervalForResource = 6
        istunto = URLSession(configuration: asetukset)
    }

    /// Kyselyt ilman verkkoa: mukana tulevat ja aiemmin haetut, kustakin uudempi versio.
    public func paikalliset() -> [Kyselysarja] { sarjat(haetut: [:], tarkistamatta: nil) }

    /// Kyselyt palvelimen tarkistuksen jälkeen. Jos palvelinta ei tavoiteta, samat kuin paikalliset.
    public func hae() async -> [Kyselysarja] {
        guard let data = try? await lataa(Self.peruskysely),
              let perus = try? Self.vastauksesta(data), perus.id == Self.peruskysely else { return paikalliset() }
        talleta(data, perus.id)
        var haetut = [perus.id: perus]
        let muut = Self.tarjolla(data).filter { $0 != perus.id }
        await withTaskGroup(of: (Data, Puoluekysely)?.self) { ryhma in
            for id in muut {
                ryhma.addTask {
                    guard let data = try? await lataa(id), let kysely = try? Self.vastauksesta(data),
                          kysely.id == id else { return nil }
                    return (data, kysely)
                }
            }
            for await case let (data, kysely)? in ryhma {
                talleta(data, kysely.id)
                haetut[kysely.id] = kysely
            }
        }
        for id in valimuistissa() where id != perus.id && !muut.contains(id) {
            try? FileManager.default.removeItem(at: tiedosto(id))
        }
        return sarjat(haetut: haetut, tarkistamatta: Set(muut).subtracting(haetut.keys))
    }

    /// `tarkistamatta`: kyselyt, joita palvelin tarjoaa mutta joita ei saatu; nil, jos palvelinta ei tavoitettu.
    private func sarjat(haetut: [String: Puoluekysely], tarkistamatta: Set<String>?) -> [Kyselysarja] {
        var parhaat: [String: Kyselysarja] = [:]
        func ehdota(_ kysely: Puoluekysely, _ alkupera: Kyselysarja.Alkupera) {
            if let nykyinen = parhaat[kysely.id], nykyinen.kysely.versio > kysely.versio { return }
            let tarkistettu = tarkistamatta.map { !$0.contains(kysely.id) } ?? false
            parhaat[kysely.id] = Kyselysarja(kysely: kysely, alkupera: alkupera, tarkistettu: tarkistettu)
        }
        for kysely in Self.mukanaTulevat() { ehdota(kysely, .mukana) }
        for id in valimuistissa() where haetut[id] == nil {
            guard let data = try? Data(contentsOf: tiedosto(id)), let kysely = try? Self.vastauksesta(data),
                  kysely.id == id else { continue }
            ehdota(kysely, .valimuisti)
        }
        for kysely in haetut.values { ehdota(kysely, .palvelin) }
        return parhaat.values.sorted {
            let a = Self.jarjestys.firstIndex(of: $0.id) ?? .max, b = Self.jarjestys.firstIndex(of: $1.id) ?? .max
            return (a, $0.kysely.nimi, $0.id) < (b, $1.kysely.nimi, $1.id)
        }
    }

    static func mukanaTulevat() -> [Puoluekysely] {
        (Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .filter { tunnus($0) != nil }
            .compactMap { try? JSONDecoder().decode(Puoluekysely.self, from: Data(contentsOf: $0)) }
    }

    // MARK: Tiedostot: puoluekysely.json (sama kuin ennen versiota 0.3.0) ja kysely-<tunnus>.json

    private func tiedosto(_ id: String) -> URL {
        valimuisti.appending(path: id == Self.peruskysely ? "puoluekysely.json" : "kysely-\(id).json")
    }

    private static func tunnus(_ tiedosto: URL) -> String? {
        let nimi = tiedosto.lastPathComponent
        if nimi == "puoluekysely.json" { return peruskysely }
        guard nimi.hasPrefix("kysely-"), nimi.hasSuffix(".json") else { return nil }
        return String(nimi.dropFirst(7).dropLast(5))
    }

    private func valimuistissa() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(at: valimuisti, includingPropertiesForKeys: nil)) ?? [])
            .compactMap(Self.tunnus)
    }

    private func talleta(_ data: Data, _ id: String) {
        try? data.write(to: tiedosto(id), options: .atomic)
    }

    // MARK: MCP-työkalukutsun vastaus. Palvelin on tilaton, joten kättelyä ei tarvita.

    private struct Kuori<Sisalto: Decodable>: Decodable {
        struct Tulos: Decodable { let structuredContent: Sisalto }
        let result: Tulos
    }

    static func vastauksesta(_ data: Data) throws -> Puoluekysely {
        try JSONDecoder().decode(Kuori<Puoluekysely>.self, from: data).result.structuredContent
    }

    /// Palvelimen kyselyjen tunnukset. Tunnuksesta tulee tiedostonimi, joten vain turvalliset kelpaavat.
    static func tarjolla(_ data: Data) -> [String] {
        struct Lista: Decodable {
            struct Kohta: Decodable { let id: String }
            let available: [Kohta]
        }
        let kaikki = (try? JSONDecoder().decode(Kuori<Lista>.self, from: data))?.result.structuredContent.available ?? []
        var tunnukset: [String] = []
        for id in kaikki.map(\.id) where id.wholeMatch(of: /[a-z0-9][a-z0-9-]{0,39}/) != nil && !tunnukset.contains(id) {
            tunnukset.append(id)
        }
        return Array(tunnukset.prefix(enintaan))
    }

    static func pyynto(_ id: String) -> Data {
        Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"questionnaire","arguments":{"questionnaire_id":"\#(id)"}}}"#.utf8)
    }

    private func lataa(_ id: String) async throws -> Data {
        var pyynto = URLRequest(url: osoite)
        pyynto.httpMethod = "POST"
        pyynto.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pyynto.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        pyynto.httpBody = Self.pyynto(id)
        let (data, vastaus) = try await istunto.data(for: pyynto)
        guard (vastaus as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
