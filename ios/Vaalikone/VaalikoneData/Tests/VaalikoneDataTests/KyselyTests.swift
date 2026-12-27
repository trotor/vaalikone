import Foundation
import Testing
@testable import VaalikoneData

struct KyselyTests {
    private func kohta(_ numero: Int, _ puoli: String, _ aanet: [String: (Int, Int)]) throws -> Kyselykohta {
        let votes = aanet.map { #""\#($0)":{"jaa":\#($1.0),"ei":\#($1.1),"tyhja":7,"poissa":9}"# }.joined(separator: ",")
        return try JSONDecoder().decode(Kyselykohta.self, from: Data(#"""
            {"number":\#(numero),"topic":"A","statement":"V","voting_id":"x","agree_side":"\#(puoli)",
             "explanation":"S","votes":{\#(votes)}}
            """#.utf8))
    }

    @Test func yhteensopivuusKääntyyVastauksenJaPuolenMukaan() throws {
        let jaa = try kohta(1, "jaa", ["SDP": (3, 1), "KD": (0, 0)])
        #expect(jaa.yhteensopivuus("SDP", .samaa) == 0.75)
        #expect(jaa.yhteensopivuus("SDP", .eri) == 0.25)
        #expect(jaa.yhteensopivuus("SDP", .ohitettu) == nil)
        #expect(jaa.yhteensopivuus("KD", .samaa) == nil)
        #expect(jaa.yhteensopivuus("VAS", .samaa) == nil)
        let ei = try kohta(2, "ei", ["SDP": (3, 1)])
        #expect(ei.yhteensopivuus("SDP", .samaa) == 0.25)
        #expect(ei.yhteensopivuus("SDP", .eri) == 0.75)
    }

    @Test func keskiarvoVainVäitteistäJoissaPuolueellaOnÄäniä() throws {
        let kohdat = try (1...9).map {
            try kohta($0, "jaa", $0 == 1 ? ["SDP": (1, 0), "KD": (1, 0)] : ["SDP": ($0 % 2, ($0 + 1) % 2)])
        }
        var vastaukset = Dictionary(uniqueKeysWithValues: kohdat.map { ($0.id, Vastaus.samaa) })
        let tulos = try #require(Kysely.tulokset(kohdat, vastaukset))
        #expect(tulos.map(\.puolue) == ["KD", "SDP"])
        #expect(tulos.map(\.vaitteita) == [1, 9])
        #expect(abs(tulos[1].osuus - 5.0 / 9) < 1e-9)

        vastaukset[9] = .ohitettu
        #expect(Kysely.tulokset(kohdat, vastaukset) != nil)
        vastaukset[8] = .ohitettu
        #expect(Kysely.vastattuja(vastaukset) == 7)
        #expect(Kysely.tulokset(kohdat, vastaukset) == nil)
    }

    @Test func alleViidenYksikönErotOvatYhtäLähellä() {
        let tulokset = [("A", 0.70), ("B", 0.651), ("C", 0.64)].map {
            Kyselytulos(puolue: $0.0, osuus: $0.1, vaitteita: 10)
        }
        #expect(Kysely.lahimmat(tulokset).map(\.puolue) == ["A", "B"])
        #expect(Kysely.lahimmat([]).isEmpty)
    }

    /// Tarkistusluvut on laskettu erikseen 4.12.2026 aineistosta.
    @Test func mukanaTulevaKyselyAntaaTarkistusluvut() throws {
        let kysely = try Kyselylahde.mukanaTuleva()
        #expect(kysely.kohdat.map(\.numero) == Array(1...20))
        #expect(kysely.kohdat.filter { $0.samaaMielta == .ei }.count == 7)
        #expect(kysely.kohdat.allSatisfy { $0.lahde != nil })
        #expect(kysely.luonnos && kysely.vuosilta == "vuosilta 2020–2025")
        let tulos = try #require(Kysely.tulokset(
            kysely.kohdat, Dictionary(uniqueKeysWithValues: kysely.kohdat.map { ($0.id, Vastaus.samaa) })))
        #expect(Dictionary(uniqueKeysWithValues: tulos.map { ($0.puolue, Int(($0.osuus * 100).rounded())) }) == [
            "KOK": 70, "RKP": 65, "VIHR": 59, "PS": 51, "VAS": 50, "SDP": 50, "KESK": 47, "KD": 45, "LIIK": 40,
        ])
    }

    private func vastaus(rakenne: Int = 1, maara: Int = 8, versio: Int = 1, url: String = "https://www.eduskunta.fi/x",
                         jaa: Int = 3, tila: String = "published") -> Data {
        let kohdat = (0..<maara).map {
            #"{"number":\#($0 + 1),"topic":"A","statement":"V","voting_id":"x","agree_side":"jaa","explanation":"S","voted_on":"2024-01-02","document_ref":"HE 1/2024 vp","url":"\#(url)","uusi_kentta":1,"votes":{"SDP":{"jaa":\#(jaa),"ei":1,"tyhja":0,"poissa":0}}}"#
        }.joined(separator: ",")
        return Data(#"{"jsonrpc":"2.0","id":1,"result":{"structuredContent":{"schema_version":\#(rakenne),"id":"k","version":\#(versio),"title":"T","status":"\#(tila)","updated_at":"2026-12-27","questions":[\#(kohdat)]}}}"#.utf8)
    }

    @Test func kelvotonVastausHylätään() throws {
        let kysely = try Kyselylahde.vastauksesta(vastaus())
        #expect(!kysely.luonnos && kysely.vuosilta == "vuodelta 2024")
        #expect(try Kyselylahde.vastauksesta(vastaus(tila: "draft")).luonnos)
        for data in [vastaus(rakenne: 2), vastaus(maara: 7), vastaus(jaa: -1), Data("{".utf8),
                     Data(#"{"result":{"isError":true,"content":[{"type":"text","text":"suljettu"}]}}"#.utf8)] {
            #expect(throws: (any Error).self) { try Kyselylahde.vastauksesta(data) }
        }
    }

    @Test func linkiksiKelpaaVainEduskunta() throws {
        for url in ["http://www.eduskunta.fi/x", "https://eduskunta.fi.example.org/x", "tel:123"] {
            #expect(try Kyselylahde.vastauksesta(vastaus(url: url)).kohdat[0].lahde == nil)
        }
    }

    @Test func ilmanVerkkoaVälimuistiJaSittenMukanaTuleva() async throws {
        let muisti = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: muisti) }
        let lahde = Kyselylahde(osoite: URL(string: "http://127.0.0.1:9/mcp")!, valimuisti: muisti)
        #expect(try await lahde.hae().1 == .mukana)
        try vastaus(versio: 7).write(to: muisti)
        let (kysely, mista) = try await lahde.hae()
        #expect(mista == .valimuisti && kysely.versio == 7)
        try vastaus(rakenne: 2).write(to: muisti)
        #expect(try await lahde.hae().1 == .mukana)
    }
}

/// Oikea palvelin: VAALIKONE_PALVELIN=http://127.0.0.1:8004/mcp swift test --filter KyselynPalvelin
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VAALIKONE_PALVELIN"] != nil))
struct KyselynPalvelinTests {
    @Test func kyselyTuleePalvelimeltaJaJääVälimuistiin() async throws {
        let osoite = try #require(URL(string: ProcessInfo.processInfo.environment["VAALIKONE_PALVELIN"]!))
        let muisti = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: muisti) }
        let (kysely, mista) = try await Kyselylahde(osoite: osoite, valimuisti: muisti).hae()
        #expect(mista == .palvelin && kysely.kohdat.count >= Kysely.vahintaan)
        let ilman = Kyselylahde(osoite: URL(string: "http://127.0.0.1:9/mcp")!, valimuisti: muisti)
        let (sama, valimuistista) = try await ilman.hae()
        #expect(sama == kysely && valimuistista == .valimuisti)
    }
}
