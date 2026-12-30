import Foundation
import Testing
@testable import VaalikoneData

struct KyselyTests {
    private func kohta(_ numero: Int, _ puoli: String, _ aanet: [String: (Int, Int)]) throws -> Kyselykohta {
        let votes = aanet.map { #""\#($0)":{"jaa":\#($1.0),"ei":\#($1.1),"tyhja":7,"poissa":9}"# }.joined(separator: ",")
        return try JSONDecoder().decode(Kyselykohta.self, from: Data(#"""
            {"number":\#(numero),"topic":"A","statement":"V","voting_id":"x\#(numero)","agree_side":"\#(puoli)",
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

        vastaukset[kohdat[8].id] = .ohitettu
        #expect(Kysely.tulokset(kohdat, vastaukset) != nil)
        vastaukset[kohdat[7].id] = .ohitettu
        #expect(Kysely.vastattuja(kohdat, vastaukset) == 7)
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
        let kysely = try #require(Kyselylahde.mukanaTulevat().first { $0.id == Kyselylahde.peruskysely })
        #expect(kysely.kohdat.map(\.numero) == Array(1...20))
        #expect(kysely.kohdat.filter { $0.samaaMielta == .ei }.count == 7)
        #expect(kysely.kohdat.allSatisfy { $0.lahde != nil })
        #expect(!kysely.luonnos && kysely.vuosilta == "vuosilta 2020–2025")
        let tulos = try #require(Kysely.tulokset(
            kysely.kohdat, Dictionary(uniqueKeysWithValues: kysely.kohdat.map { ($0.id, Vastaus.samaa) })))
        #expect(Dictionary(uniqueKeysWithValues: tulos.map { ($0.puolue, Int(($0.osuus * 100).rounded())) }) == [
            "KOK": 70, "RKP": 65, "VIHR": 59, "PS": 51, "VAS": 50, "SDP": 50, "KESK": 47, "KD": 45, "LIIK": 40,
        ])
    }

    private func vastaus(rakenne: Int = 1, maara: Int = 8, versio: Int = 1, url: String = "https://www.eduskunta.fi/x",
                         jaa: Int = 3, tila: String = "published", id: String = "puoluekysely",
                         teksti: String = "V", tarjolla: [String] = []) -> Data {
        let kohdat = (0..<maara).map {
            #"{"number":\#($0 + 1),"topic":"A","statement":"\#(teksti)","voting_id":"x\#($0)","agree_side":"jaa","explanation":"S","voted_on":"2024-01-02","document_ref":"HE 1/2024 vp","url":"\#(url)","uusi_kentta":1,"votes":{"SDP":{"jaa":\#(jaa),"ei":1,"tyhja":0,"poissa":0}}}"#
        }.joined(separator: ",")
        let lista = tarjolla.map { #"{"id":"\#($0)","version":1}"# }.joined(separator: ",")
        return Data(#"{"jsonrpc":"2.0","id":1,"result":{"structuredContent":{"schema_version":\#(rakenne),"id":"\#(id)","version":\#(versio),"title":"T","status":"\#(tila)","updated_at":"2026-12-27","questions":[\#(kohdat)],"available":[\#(lista)]}}}"#.utf8)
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

    private func kansio() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Mukana tulevat kyselyt

    /// Kun vastaa kuten puolue itse äänesti, puolue on lähin tai tasatuloksessa lähimmän kanssa.
    @Test func puolueLöytyyOmillaVastauksillaan() throws {
        let kyselyt = Kyselylahde.mukanaTulevat()
        #expect(Set(kyselyt.map(\.id)) == ["pikakysely", "puoluekysely", "talous", "tyo", "sote", "ymparisto", "turvallisuus", "tuoreet"])
        for kysely in kyselyt {
            #expect(!kysely.luonnos)
            #expect(kysely.kohdat.allSatisfy { $0.lahde != nil })
            for puolue in Kysely.puolueet {
                var omat: [String: Vastaus] = [:]
                for k in kysely.kohdat {
                    guard let samaa = k.yhteensopivuus(puolue, .samaa), samaa != 0.5 else { continue }
                    omat[k.id] = samaa > 0.5 ? .samaa : .eri
                }
                let tulokset = try #require(Kysely.tulokset(kysely.kohdat, omat), "\(kysely.id) \(puolue)")
                #expect(Kysely.lahimmat(tulokset).contains { $0.puolue == puolue }, "\(kysely.id) \(puolue)")
            }
        }
    }

    @Test func samaÄänestysOnSamaVäiteKaikissaKyselyissä() {
        var idt: [String: String] = [:]
        for k in Kyselylahde.mukanaTulevat().flatMap(\.kohdat) {
            #expect(idt[k.aanestystunnus, default: k.id] == k.id)
            idt[k.aanestystunnus] = k.id
        }
    }

    // MARK: Haku

    @Test func ilmanVerkkoaUudempiVersioVoittaa() async throws {
        let muisti = try kansio()
        defer { try? FileManager.default.removeItem(at: muisti) }
        let lahde = Kyselylahde(osoite: URL(string: "http://127.0.0.1:9/mcp")!, valimuisti: muisti)
        func perus() async -> Kyselysarja? { await lahde.hae().first { $0.id == Kyselylahde.peruskysely } }
        #expect(await lahde.hae().count == 8 && lahde.paikalliset().map(\.id).prefix(2) == ["pikakysely", "puoluekysely"])
        let mukana = await perus()
        #expect(mukana?.alkupera == .mukana && mukana?.tarkistettu == false)
        // Vanhan sovellusversion välimuisti on samassa muodossa
        try vastaus(versio: 7).write(to: muisti.appending(path: "puoluekysely.json"))
        let haettu = await perus()
        #expect(haettu?.alkupera == .valimuisti && haettu?.kysely.versio == 7)
        try vastaus(versio: 0).write(to: muisti.appending(path: "puoluekysely.json"))
        #expect(await perus()?.alkupera == .mukana)
        try vastaus(rakenne: 2, versio: 9).write(to: muisti.appending(path: "puoluekysely.json"))
        #expect(await perus()?.alkupera == .mukana)
        // Toisen kyselyn sisältö väärässä tiedostossa ei kelpaa
        try vastaus(versio: 9).write(to: muisti.appending(path: "kysely-talous.json"))
        #expect(await lahde.hae().first { $0.id == "talous" }?.alkupera == .mukana)
    }

    /// Vastaa kyselyn tunnuksen mukaan. Osoitteen polku valitsee tilanteen, joten testit voivat olla rinnakkain.
    private final class Tynka: URLProtocol, @unchecked Sendable {
        nonisolated(unsafe) static var vastaukset: [String: [String: Data]] = [:]
        static let lukko = NSLock()

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            var runko = Data()
            if let virta = request.httpBodyStream {
                virta.open()
                var puskuri = [UInt8](repeating: 0, count: 4096)
                while case let n = virta.read(&puskuri, maxLength: puskuri.count), n > 0 { runko.append(contentsOf: puskuri[..<n]) }
                virta.close()
            }
            let teksti = String(decoding: runko, as: UTF8.self)
            let tilanne = Self.lukko.withLock { Self.vastaukset[request.url!.path()] ?? [:] }
            let data = tilanne.first { teksti.contains(#""questionnaire_id":"\#($0.key)""#) }?.value
            let vastaus = HTTPURLResponse(url: request.url!, statusCode: data == nil ? 500 : 200, httpVersion: nil, headerFields: nil)!
            client?.urlProtocol(self, didReceive: vastaus, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data ?? Data())
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    @Test func palvelimenKyselytJaRikkinäisetVastaukset() async throws {
        let muisti = try kansio()
        defer { try? FileManager.default.removeItem(at: muisti) }
        let asetukset = URLSessionConfiguration.ephemeral
        asetukset.protocolClasses = [Tynka.self]
        func hae(_ tilanne: String, _ vastaukset: [String: Data]) async -> [String: Kyselysarja] {
            Tynka.lukko.withLock { Tynka.vastaukset["/" + tilanne] = vastaukset }
            let lahde = Kyselylahde(osoite: URL(string: "https://koe.invalid/\(tilanne)")!, valimuisti: muisti, asetukset: asetukset)
            return Dictionary(uniqueKeysWithValues: await lahde.hae().map { ($0.id, $0) })
        }
        // Uusi kysely tulee mukaan, rikkinäinen, vanhempi ja väärällä tunnuksella vastaava eivät korvaa mukana tulevaa
        let lista = ["puoluekysely", "uusi", "talous", "tyo", "sote"]
        let eka = await hae("eka", [
            "puoluekysely": vastaus(versio: 5, tarjolla: lista), "uusi": vastaus(id: "uusi"), "talous": Data("{".utf8),
            "tyo": vastaus(versio: 0, id: "tyo"), "sote": vastaus(versio: 9, id: "tyo"),
        ])
        #expect(eka.count == 9 && eka["uusi"]?.alkupera == .palvelin && eka["puoluekysely"]?.kysely.versio == 5)
        #expect(eka["talous"]?.alkupera == .mukana && eka["talous"]?.tarkistettu == false)
        #expect(eka["tyo"]?.alkupera == .mukana && eka["sote"]?.alkupera == .mukana)
        #expect(eka["ymparisto"]?.tarkistettu == true)

        // Rikkinäinen pääasiallinen vastaus: aiemmin haetut jäävät
        let rikki = await hae("rikki", ["puoluekysely": Data(#"{"result":{"isError":true}}"#.utf8)])
        #expect(rikki.count == 9 && rikki["uusi"]?.alkupera == .valimuisti && rikki["puoluekysely"]?.kysely.versio == 5)

        // Vanhempi palvelin ei tunne muita kyselyjä: vain palvelimelta tullut kysely poistuu
        let vanha = await hae("vanha", ["puoluekysely": vastaus(versio: 5, tarjolla: ["puoluekysely"])])
        #expect(vanha.count == 8 && vanha["uusi"] == nil && vanha.values.allSatisfy(\.tarkistettu))
    }

    @Test func tunnuksetTarkistetaan() {
        let data = vastaus(tarjolla: ["puoluekysely", "talous", "../x", "Iso", "talous", "", String(repeating: "a", count: 41)])
        #expect(Kyselylahde.tarjolla(data) == ["puoluekysely", "talous"])
        #expect(Kyselylahde.tarjolla(Data("{".utf8)).isEmpty)
    }

    @Test func pyynnössäOnVainTunnus() throws {
        let pyynto = try #require(try JSONSerialization.jsonObject(with: Kyselylahde.pyynto("talous")) as? [String: Any])
        let params = try #require(pyynto["params"] as? [String: Any])
        #expect(params["arguments"] as? [String: String] == ["questionnaire_id": "talous"])
        #expect(Set(params.keys) == ["name", "arguments"])
    }

    // MARK: Vastaukset

    @Test func samaVäiteKäyttääSamaaVastaustaMuttaKyselytEtenevätErikseen() throws {
        let a = try Kyselylahde.vastauksesta(vastaus(id: "a")), b = try Kyselylahde.vastauksesta(vastaus(maara: 9, id: "b"))
        var muisti = Vastausmuisti()
        #expect(muisti.onTyhja && muisti.seuraava(a) == 0)
        for k in a.kohdat { muisti.vastaa(.samaa, k, a) }
        #expect(muisti.seuraava(a) == 8 && muisti.kaytyja(a) == 8)
        #expect(muisti.seuraava(b) == 0 && muisti.kaytyja(b) == 0)
        #expect(muisti.tuliMuualta(b.kohdat[0], b) && !muisti.tuliMuualta(b.kohdat[8], b) && !muisti.tuliMuualta(a.kohdat[0], a))

        muisti.vastaa(.eri, b.kohdat[0], b)
        #expect(muisti.vastaukset[a.kohdat[0].id] == .eri && muisti.seuraava(b) == 1)

        // Vain b:ssä läpikäyty vastaus säilyy, muut a:n vastaukset poistuvat
        muisti.aloitaAlusta(a)
        #expect(muisti.kaytyja(a) == 0 && muisti.vastaukset == [b.kohdat[0].id: .eri])
        muisti.aloitaAlusta(b)
        #expect(muisti.onTyhja)
    }

    @Test func muuttunutSanamuotoKysytäänUudelleen() throws {
        let vanha = try Kyselylahde.vastauksesta(vastaus()), uusi = try Kyselylahde.vastauksesta(vastaus(versio: 2, teksti: "Ei V"))
        var muisti = Vastausmuisti()
        for k in vanha.kohdat { muisti.vastaa(.samaa, k, vanha) }
        #expect(muisti.seuraava(uusi) == 0 && Kysely.tulokset(uusi.kohdat, muisti.vastaukset) == nil)
        #expect(Kysely.tulokset(vanha.kohdat, muisti.vastaukset) != nil)
    }

    @Test func vastauksetSäilyvätPuhelimessaIlmanVarmuuskopiota() throws {
        let juuri = try kansio()
        defer { try? FileManager.default.removeItem(at: juuri) }
        let varasto = Vastausvarasto(kansio: juuri.appending(path: "Vastaukset"))
        #expect(varasto.lue().onTyhja)
        let kysely = try Kyselylahde.vastauksesta(vastaus())
        var muisti = Vastausmuisti()
        for (i, v) in [Vastaus.samaa, .eri, .ohitettu].enumerated() {
            muisti.vastaa(v, kysely.kohdat[i], kysely)
            try varasto.tallenna(muisti)
        }
        #expect(varasto.lue() == muisti)
        let kansio = juuri.appending(path: "Vastaukset")
        #expect(try kansio.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        let tiedosto = kansio.appending(path: "vastaukset.json")
        try Data("rikki".utf8).write(to: tiedosto)
        #expect(varasto.lue().onTyhja)
        try varasto.tallenna(Vastausmuisti())
        #expect(!FileManager.default.fileExists(atPath: tiedosto.path))
    }
}

/// Oikea palvelin: VAALIKONE_PALVELIN=http://127.0.0.1:8004/mcp swift test --filter KyselynPalvelin
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VAALIKONE_PALVELIN"] != nil))
struct KyselynPalvelinTests {
    @Test func kyselytTulevatPalvelimeltaJaJäävätVälimuistiin() async throws {
        let osoite = try #require(URL(string: ProcessInfo.processInfo.environment["VAALIKONE_PALVELIN"]!))
        let muisti = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: muisti, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: muisti) }
        let haetut = await Kyselylahde(osoite: osoite, valimuisti: muisti).hae()
        #expect(haetut.count >= 8 && haetut.allSatisfy(\.tarkistettu))
        #expect(haetut.first { $0.id == Kyselylahde.peruskysely }?.alkupera == .palvelin)
        print(haetut.map { "\($0.id) \($0.alkupera) v\($0.kysely.versio)" })
        let ilman = Kyselylahde(osoite: URL(string: "http://127.0.0.1:9/mcp")!, valimuisti: muisti).paikalliset()
        #expect(ilman.map(\.kysely) == haetut.map(\.kysely) && ilman.allSatisfy { !$0.tarkistettu })
    }
}
