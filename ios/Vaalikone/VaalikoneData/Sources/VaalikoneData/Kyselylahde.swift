import Foundation

/// Hakee kyselyn palvelimelta. Pyynnössä on vain työkalun nimi: vastauksia ei lähetetä koskaan.
/// Ilman verkkoa käytetään viimeksi haettua kyselyä ja viimeisenä sovelluksen mukana tulevaa.
public struct Kyselylahde: Sendable {
    public enum Alkupera: Sendable { case palvelin, valimuisti, mukana }

    public static let palvelin = URL(string: "https://vaalidata.inetor.fi/mcp")!

    private let osoite: URL
    private let valimuisti: URL
    private let istunto: URLSession

    public init(osoite: URL = palvelin, valimuisti: URL = .cachesDirectory.appending(path: "puoluekysely.json")) {
        self.osoite = osoite
        self.valimuisti = valimuisti
        let asetukset = URLSessionConfiguration.ephemeral
        asetukset.timeoutIntervalForRequest = 4
        asetukset.timeoutIntervalForResource = 6
        istunto = URLSession(configuration: asetukset)
    }

    public func hae() async throws -> (Puoluekysely, Alkupera) {
        if let data = try? await lataa(), let kysely = try? Self.vastauksesta(data) {
            try? data.write(to: valimuisti, options: .atomic)
            return (kysely, .palvelin)
        }
        if let data = try? Data(contentsOf: valimuisti), let kysely = try? Self.vastauksesta(data) {
            return (kysely, .valimuisti)
        }
        return (try Self.mukanaTuleva(), .mukana)
    }

    public static func mukanaTuleva() throws -> Puoluekysely {
        guard let osoite = Bundle.module.url(forResource: "puoluekysely", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(Puoluekysely.self, from: Data(contentsOf: osoite))
    }

    /// MCP-työkalukutsun vastaus. Palvelin on tilaton, joten kättelyä ei tarvita.
    static func vastauksesta(_ data: Data) throws -> Puoluekysely {
        struct Kuori: Decodable {
            struct Tulos: Decodable { let structuredContent: Puoluekysely }
            let result: Tulos
        }
        return try JSONDecoder().decode(Kuori.self, from: data).result.structuredContent
    }

    private func lataa() async throws -> Data {
        var pyynto = URLRequest(url: osoite)
        pyynto.httpMethod = "POST"
        pyynto.setValue("application/json", forHTTPHeaderField: "Content-Type")
        pyynto.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        pyynto.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"questionnaire","arguments":{}}}"#.utf8)
        let (data, vastaus) = try await istunto.data(for: pyynto)
        guard (vastaus as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}
