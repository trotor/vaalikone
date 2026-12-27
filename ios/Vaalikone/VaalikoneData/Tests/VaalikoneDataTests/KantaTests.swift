import Foundation
import Testing
@testable import VaalikoneData

struct KantaTests {
    let kanta: Kanta
    init() throws { kanta = try Testikanta.avaa() }

    @Test func tiedot() {
        #expect(kanta.tiedot == Aineistotiedot(viimeisinAanestys: "4.12.2026", luotu: "27.12.2026",
                                               dokumentteja: 9, aanestyksia: 5))
    }

    @Test func puuttuvaTaiVääräKantaKerrotaan() throws {
        #expect(throws: KantaVirhe.puuttuu) { try Kanta(url: nil) }
        #expect(throws: KantaVirhe.puuttuu) { try Kanta(url: URL(filePath: "/ei/ole.db")) }
        let vanha = try Testikanta.luo(versio: "1")
        #expect(throws: KantaVirhe.vaaraVersio("1")) { try Kanta(url: vanha) }
    }

    @Test func hakuNäyttääOsumakohdan() async throws {
        let haku = try await kanta.hae("ydinvoima")
        let sivu = haku.sivu
        #expect(haku.ehto?.kuvaus == "ydinvoim*")
        #expect(sivu.yhteensa == 4)
        #expect(sivu.tulokset.count == 4)
        let ohjelma = try #require(sivu.tulokset.first { $0.dokumentti.otsikko == "Energiaohjelma" })
        #expect(ohjelma.kohta.filter(\.osuma).map(\.teksti) == ["ydinvoimaa"])
        #expect(ohjelma.kohta.map(\.teksti).joined() == "Alku. Rakennetaan lisää ydinvoimaa ja tuulivoimaa.")
        #expect(ohjelma.dokumentti.lahde?.absoluteString == "https://example.org/PUH%201/2")
    }

    @Test func rajaukset() async throws {
        #expect(try await kanta.hae("ydinvoima", rajaus: .init(puolue: "BBB")).sivu.yhteensa == 1)
        #expect(try await kanta.hae("ydinvoima", rajaus: .init(tyypit: [.puolueohjelma])).sivu.yhteensa == 1)
        #expect(try await kanta.hae("ydinvoima", rajaus: .init(tyypit: [.puheenvuoro], vuosi: 2024)).sivu.yhteensa == 1)
        let raja = try await kanta.hae("ydinvoima", raja: 1).sivu
        #expect(raja.yhteensa == 4 && raja.tulokset.count == 1)
    }

    @Test func äJaAOvatEriKirjaimia() async throws {
        #expect(try await kanta.hae("sää").sivu.yhteensa == 1)
        #expect(try await kanta.hae("saa").sivu.yhteensa == 0)
    }

    @Test(arguments: ["", "   ", "\"", "*", "(", ")", "ydin\"voima", "ydin* AND", "NEAR(ydin verotus)", "title:ydin",
                      "^ydin", "-ydin +vero", "'; DROP TABLE documents;--", "🙂", "%_", "a\u{0}b", "{x y}: z"])
    func erikoismerkitEivätKaadaHakua(kysely: String) async throws {
        _ = try await kanta.hae(kysely)
        _ = try await kanta.aanestykset(.init(kausi: .kaikki, kysely: kysely))
        if let ehto = try await kanta.aiheenEhto(kysely) { _ = try await kanta.aiheVuosittain(ehto) }
        _ = try await kanta.vertaa(kysely, puolueet: ["AAA", "BBB"])
        _ = try await kanta.puolueparit(.init(kysely: kysely))
        _ = try await kanta.hajonnat(.init(kysely: kysely))
        _ = try await kanta.rintamat(.init(kysely: kysely), puoli: .oppositio)
        #expect(try await kanta.hae("ydinvoima").sivu.yhteensa == 4)
    }

    @Test func hakuKäyttääEnsimmäistäPorrastaJollaOnOsumia() async throws {
        // Mikään porras ei osu: tarkin jää voimaan
        #expect(try await kanta.hae("ydinvoimastrategia").ehto?.kuvaus == "ydinvoimastrategi*")
        // Porras 2: "tuulivoimalle" osuu vasta vartalolla "tuulivoim"
        let vartalo = try await kanta.hae("tuulivoimalle")
        #expect(vartalo.ehto?.kuvaus == "tuulivoim*")
        #expect(vartalo.sivu.yhteensa == 1)
        // Porras 3: sanat eivät esiinny yhdessä
        let jokin = try await kanta.hae("eläkkeet kaunis")
        #expect(jokin.ehto?.kuvaus == "eläkkee* tai kauni*")
        #expect(jokin.sivu.yhteensa == 2)
        // Laskelmissa kolmatta porrasta ei ole
        let ehto = try #require(try await kanta.aiheenEhto("eläkkeet kaunis"))
        #expect(ehto.kaikki)
        #expect(try await kanta.aiheVuosittain(ehto).allSatisfy { $0.osuus.osumat == 0 })
    }

    @Test func vertailussaSamaEhtoKaikille() async throws {
        // "verotus" osuu tarkasti kumpaankin; "verotuksesta" vain A:lla, joten B jää nollaan samalla ehdolla
        let vertailu = try await kanta.vertaa("verotuksesta", puolueet: ["BBB", "AAA"], tyypit: [.puheenvuoro])
        #expect(vertailu.ehto?.kuvaus == "verotuksest*")
        #expect(vertailu.sivut.map(\.puolue) == ["BBB", "AAA"])
        #expect(vertailu.sivut.map(\.sivu.yhteensa) == [0, 1])
    }

    @Test func puolueet() async throws {
        let puolueet = try await kanta.puolueet()
        #expect(puolueet.map(\.dokumentteja) == [5, 2, 0])
        #expect(puolueet[2].sivusto == nil)
        #expect(try await kanta.dokumentit(puolue: "AAA").map(\.vuosi) == [2025, 2025, 2024, 2024, 2023])
    }

    @Test func äänestykset() async throws {
        let kaikki = try await kanta.aanestykset(.init(kausi: .kaikki))
        #expect(kaikki.tulokset.map(\.id) == [5, 4, 3, 2, 1])
        #expect(kaikki.tulokset[0].asia == "Verolaki\nToinen verolaki")
        #expect(kaikki.tulokset[0].vaihtoehdot?.jaa == "Mietintö")
        #expect(kaikki.tulokset[0].vaihtoehdot?.ei == "Ehdotus")
        #expect(try await kanta.aanestykset(.init(kausi: .kaikki, kysely: "verolaki")).tulokset.map(\.id) == [5, 2, 1])
        #expect(try await kanta.aanestykset(.init(kausi: .kaikki, kysely: "he 3/2024")).tulokset.map(\.id) == [3])
        #expect(try await kanta.aanestykset(.init(kausi: .kaikki, kysely: "🙂")).yhteensa == 0)
        #expect(try await kanta.aanestykset(.init(kausi: .nykyinen)).yhteensa == 4)
        #expect(try await kanta.aanestykset(.init(kausi: .edellinen)).tulokset.map(\.id) == [1])
        let ryhmat = try await kanta.ryhmat(aanestys: 5)
        #expect(ryhmat.count == 4)
        #expect(ryhmat.last?.nimi == "Ryhmä Z" && ryhmat.last?.puolue == nil)
    }
}

struct LouhintaTests {
    let kanta: Kanta
    init() throws { kanta = try Testikanta.avaa() }

    @Test func aiheVuosittainLaskeeVainPuheenvuorot() async throws {
        let ehto = try #require(try await kanta.aiheenEhto("ydinvoima"))
        let vuodet = try await kanta.aiheVuosittain(ehto)
        // Puolueeton puheenvuoro kuuluu vuoden kokonaismäärään
        #expect(vuodet == [Vuosiosuus(vuosi: 2024, osuus: Osuus(osumat: 1, kaikki: 3)),
                           Vuosiosuus(vuosi: 2025, osuus: Osuus(osumat: 2, kaikki: 4))])
        #expect(try await kanta.aiheenEhto("?") == nil)
        // Luvusta avautuva dokumenttilista vastaa lukua
        for v in vuodet {
            let sivu = try await kanta.hae(ehto: ehto, rajaus: .init(tyypit: [.puheenvuoro], vuosi: v.vuosi))
            #expect(sivu.yhteensa == v.osuus.osumat)
        }
    }

    @Test func aihePuolueittainSuhteutetaanOmiinPuheenvuoroihin() async throws {
        let ehto = try #require(try await kanta.aiheenEhto("ydinvoima"))
        #expect(try await kanta.aihePuolueittain(ehto) == [
            Puolueosuus(puolue: "BBB", osuus: Osuus(osumat: 1, kaikki: 2)),
            Puolueosuus(puolue: "AAA", osuus: Osuus(osumat: 1, kaikki: 4))])
        #expect(try await kanta.aihePuolueittain(ehto, vuosi: 2024) == [
            Puolueosuus(puolue: "AAA", osuus: Osuus(osumat: 1, kaikki: 2)),
            Puolueosuus(puolue: "BBB", osuus: Osuus(osumat: 0, kaikki: 1))])
    }

    /// Nykyinen kausi, äänestykset 2–5. Enemmistöt: AAA j j j e, BBB j e – e, CCC e – e j.
    @Test func paritJättävätTasatilanteetPois() async throws {
        let parit = try await kanta.puolueparit(.init())
        #expect(parit == [Puoluepari(a: "AAA", b: "BBB", samaa: Osuus(osumat: 2, kaikki: 3)),
                          Puoluepari(a: "AAA", b: "CCC", samaa: Osuus(osumat: 0, kaikki: 3)),
                          Puoluepari(a: "BBB", b: "CCC", samaa: Osuus(osumat: 0, kaikki: 2))])
    }

    @Test func parienRajaukset() async throws {
        let ilmanBudjettia = try await kanta.puolueparit(.init(budjetti: false))
        #expect(ilmanBudjettia.first { $0.id == "AAA–CCC" }?.samaa == Osuus(osumat: 0, kaikki: 2))
        let vero = try await kanta.puolueparit(.init(kysely: "verolaki"))
        #expect(vero.first { $0.id == "AAA–BBB" }?.samaa == Osuus(osumat: 2, kaikki: 2))
        let edellinen = try await kanta.puolueparit(.init(kausi: .edellinen))
        #expect(edellinen.first?.id == "AAA–CCC")
        #expect(edellinen.first?.samaa == Osuus(osumat: 1, kaikki: 1))
    }

    @Test func erimielisyydetVastaavatParinLukua() async throws {
        for pari in try await kanta.puolueparit(.init()) {
            #expect(try await kanta.erimielisyydet(pari.a, pari.b, rajaus: .init()).yhteensa == pari.eri)
        }
        let ab = try await kanta.erimielisyydet("AAA", "BBB", rajaus: .init())
        #expect(ab.tulokset.map(\.id) == [3])
        #expect(ab.tulokset[0].a == Aanimaarat(jaa: 6, ei: 4, tyhja: 1, poissa: 2))
        #expect(ab.tulokset[0].b.ei == 10)
    }

    @Test func hajonnatSuurinEnsinIlmanPuolueettomia() async throws {
        let sivu = try await kanta.hajonnat(.init())
        #expect(sivu.tulokset.map(\.id) == ["3-AAA", "3-CCC", "2-BBB", "5-CCC", "5-AAA"])
        #expect(sivu.tulokset.map(\.vahemmisto) == [4, 2, 2, 1, 1])
        #expect(sivu.yhteensa == 5)
        #expect(try await kanta.hajonnat(.init(), puolue: "CCC").tulokset.map(\.id) == ["3-CCC", "5-CCC"])
        #expect(try await kanta.hajonnat(.init(kausi: .edellinen)).yhteensa == 0)
    }

    @Test func rintamatÄänestyspäivänHallituksenMukaan() async throws {
        // 1: edellinen hallitus AAA + BBB. 2, 4, 5: nykyinen AAA + CCC. 3: CCC:n tasatilanne ei ole kanta.
        let hallitus = try await kanta.rintamat(.init(kausi: .kaikki), puoli: .hallitus)
        #expect(hallitus.tulokset.map(\.id) == [5, 4, 2, 1])
        #expect(hallitus.yhteensa == 4)
        #expect(hallitus.tulokset[0].jaa == ["CCC"] && hallitus.tulokset[0].ei == ["AAA"])
        #expect(hallitus.tulokset[3].jaa == ["AAA"] && hallitus.tulokset[3].ei == ["BBB"])
        // Summissa on myös puolueeton ryhmä Z, kuten eduskunnan omissa luvuissa
        #expect(hallitus.tulokset[0].hallitus == Aanimaarat(jaa: 5, ei: 10, tyhja: 2, poissa: 4))
        #expect(hallitus.tulokset[0].oppositio == Aanimaarat(jaa: 1, ei: 11, tyhja: 1, poissa: 2))
        #expect(try await kanta.rintamat(.init(kausi: .kaikki, budjetti: false), puoli: .hallitus).yhteensa == 3)
        #expect(try await kanta.rintamat(.init(kausi: .kaikki), puoli: .oppositio).yhteensa == 0)
    }

    @Test func äänestyksenLähdeosoite() {
        #expect(Aanestys.lahde(tunnus: "2022-84-3")?.absoluteString == "https://www.eduskunta.fi/aanestystulos/3/84/2022")
        #expect(Aanestys.lahde(tunnus: "t1") == nil)
    }
}

/// Laadun käsin tarkistus: VAALIKONE_KANTA=… VAALIKONE_VEDOS=/polku/vedos.json swift test --filter VedosTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VAALIKONE_VEDOS"] != nil))
struct VedosTests {
    @Test func kirjoita() async throws {
        let ymparisto = ProcessInfo.processInfo.environment
        let kanta = try Kanta(url: URL(filePath: try #require(ymparisto["VAALIKONE_KANTA"])))
        var rivit: [[String: String]] = []
        for aihe in try Aihelista.mukana().aiheet {
            for kausi in Vaalikausi.allCases {
                for puolue in ["KD", "KESK", "KOK", "LIIK", "PS", "RKP", "SDP", "VAS", "VIHR"] {
                    let perus = ["aihe": aihe.id, "kausi": kausi.rawValue, "puolue": puolue]
                    for o in try await kanta.lupaukset(puolue, ehto: aihe.ohjelmahaku, kausi: kausi) {
                        rivit.append(perus.merging(["laji": "ohjelma", "teksti": o.ohjelma.otsikko]) { $1 })
                        rivit += o.otteet.map { ote in
                            perus.merging(["laji": "ote", "teksti": ote.map(\.teksti).joined()]) { $1 }
                        }
                    }
                    guard puolue == "KD" else { continue }
                    rivit += try await kanta.aiheenAanestykset(puolue, ehto: aihe.aanestyshaku, kausi: kausi).map { a in
                        perus.merging(["laji": a.aanestys.onLopullinen ? "lopullinen" : "muu",
                                       "teksti": "\(a.aanestys.otsikko) # \(a.aanestys.asia)"]) { $1 }
                    }
                }
            }
        }
        try JSONSerialization.data(withJSONObject: rivit).write(to: URL(filePath: ymparisto["VAALIKONE_VEDOS"]!))
    }
}

/// Nopeus oikealla kannalla: VAALIKONE_KANTA=/polku/vaalikone-app.db swift test -c release
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VAALIKONE_KANTA"] != nil), .serialized)
struct NopeusTests {
    @Test func mittaa() async throws {
        let polku = try #require(ProcessInfo.processInfo.environment["VAALIKONE_KANTA"])
        let kanta = try Kanta(url: URL(filePath: polku))
        func aika(_ nimi: String, _ tyo: () async throws -> Int) async rethrows {
            var maara = 0
            let kesto = try await ContinuousClock().measure { maara = try await tyo() }
            print("KESTO \(nimi): \(kesto.formatted(.units(allowed: [.milliseconds], fractionalPart: .show(length: 1)))) (\(maara))")
        }
        for k in ["ydinvoima", "vero", "suomessa", "mitä mieltä ollaan koulutuksesta ja työllisyydestä",
                  "maahanmuutto työ perhe koulu terveys vero ilmasto velka"] {
            try await aika("haku \(k)") { try await kanta.hae(k).sivu.yhteensa }
        }
        try await aika("aihe vuosittain") { try await kanta.aiheVuosittain(kanta.aiheenEhto("suomessa")!).count }
        try await aika("puolueparit") { try await kanta.puolueparit(.init(kausi: .kaikki)).count }
        try await aika("hajonnat") { try await kanta.hajonnat(.init(kausi: .kaikki)).yhteensa }
        for puoli in Puoli.allCases {
            try await aika("rintamat \(puoli)") { try await kanta.rintamat(.init(kausi: .kaikki), puoli: puoli).yhteensa }
        }
        try await aika("äänestykset laki") { try await kanta.aanestykset(.init(kausi: .kaikki, kysely: "laki")).yhteensa }
    }
}
