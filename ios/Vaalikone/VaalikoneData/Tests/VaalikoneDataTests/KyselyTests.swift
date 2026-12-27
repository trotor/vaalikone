import Foundation
import Testing
@testable import VaalikoneData

struct KyselyTests {
    private func kohta(_ tunnus: String, _ puoli: String, _ aanet: [String: (Int, Int)]) throws -> Kyselykohta {
        let json = #"{"topic":"A","statement":"V","voting_id":"\#(tunnus)","agree_side":"\#(puoli)","explanation":"S"}"#
        let tyhja = Aanimaarat(jaa: 0, ei: 0, tyhja: 0, poissa: 0)
        return Kyselykohta(
            vaite: try JSONDecoder().decode(Vaite.self, from: Data(json.utf8)),
            aanestys: Aanestys(id: 1, tunnus: tunnus, aika: nil, otsikko: "", asia: "", vaihe: nil,
                               asiakirja: nil, tulos: tyhja),
            aanet: aanet.mapValues { Aanimaarat(jaa: $0.0, ei: $0.1, tyhja: 7, poissa: 9) })
    }

    @Test func yhteensopivuusKääntyyVastauksenJaPuolenMukaan() throws {
        let jaa = try kohta("1", "jaa", ["SDP": (3, 1), "KD": (0, 0)])
        #expect(jaa.yhteensopivuus("SDP", .samaa) == 0.75)
        #expect(jaa.yhteensopivuus("SDP", .eri) == 0.25)
        #expect(jaa.yhteensopivuus("SDP", .ohitettu) == nil)
        #expect(jaa.yhteensopivuus("KD", .samaa) == nil)
        #expect(jaa.yhteensopivuus("VAS", .samaa) == nil)
        let ei = try kohta("2", "ei", ["SDP": (3, 1)])
        #expect(ei.yhteensopivuus("SDP", .samaa) == 0.25)
        #expect(ei.yhteensopivuus("SDP", .eri) == 0.75)
    }

    @Test func keskiarvoVainVäitteistäJoissaPuolueellaOnÄäniä() throws {
        let kohdat = try (1...9).map {
            try kohta("\($0)", "jaa", $0 == 1 ? ["SDP": (1, 0), "KD": (1, 0)] : ["SDP": ($0 % 2, ($0 + 1) % 2)])
        }
        var vastaukset = Dictionary(uniqueKeysWithValues: kohdat.map { ($0.id, Vastaus.samaa) })
        let tulos = try #require(Kysely.tulokset(kohdat, vastaukset))
        #expect(tulos.map(\.puolue) == ["KD", "SDP"])
        #expect(tulos.map(\.vaitteita) == [1, 9])
        #expect(abs(tulos[1].osuus - 5.0 / 9) < 1e-9)

        vastaukset["9"] = .ohitettu
        #expect(Kysely.tulokset(kohdat, vastaukset) != nil)
        vastaukset["8"] = .ohitettu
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

    @Test func väitteetLuetaanResurssista() throws {
        let vaitteet = try Vaite.kaikki()
        #expect(vaitteet.count == 20)
        #expect(Set(vaitteet.map(\.aanestystunnus)).count == 20)
        #expect(vaitteet.filter { $0.samaaMielta == .ei }.count == 7)
        #expect(vaitteet.allSatisfy { !$0.aihe.isEmpty && !$0.teksti.isEmpty && !$0.selitys.isEmpty })
    }

    @Test func puuttuvaÄänestysOnVirhe() async throws {
        let kanta = try Testikanta.avaa()
        let vaite = try #require(try Vaite.kaikki().first)
        await #expect(throws: KantaVirhe.aanestysPuuttuu(vaite.aanestystunnus)) {
            try await kanta.kyselykohdat([vaite])
        }
    }
}

/// Oikea aineisto: VAALIKONE_KANTA=/polku/vaalikone-app.db swift test --filter KyselynAineisto
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VAALIKONE_KANTA"] != nil))
struct KyselynAineistoTests {
    /// Tarkistusluvut on laskettu erikseen 4.12.2026 aineistosta. Puuttuva äänestys kaataa testin.
    @Test func kaikkiSamaaMieltäAntaaTarkistusluvut() async throws {
        let polku = try #require(ProcessInfo.processInfo.environment["VAALIKONE_KANTA"])
        let kohdat = try await Kanta(url: URL(filePath: polku)).kyselykohdat(Vaite.kaikki())
        let tulos = try #require(Kysely.tulokset(
            kohdat, Dictionary(uniqueKeysWithValues: kohdat.map { ($0.id, Vastaus.samaa) })))
        #expect(Dictionary(uniqueKeysWithValues: tulos.map { ($0.puolue, Int(($0.osuus * 100).rounded())) }) == [
            "KOK": 70, "RKP": 65, "VIHR": 59, "PS": 51, "VAS": 50, "SDP": 50, "KESK": 47, "KD": 45, "LIIK": 40,
        ])
    }
}
