import Foundation
import Testing
@testable import VaalikoneData

struct OtteetTests {
    private func otteet(_ teksti: String, _ termit: [String], kaikki: Bool = false) -> [String] {
        Otteet.etsi(teksti, ehto: Hakuehto(termit: termit, kaikki: kaikki)).map { $0.map(\.teksti).joined() }
    }

    @Test func ympäröivätVirkkeetMukana() {
        // Ohjelma referoi vastustajaa: ilman edellistä virkettä merkitys kääntyisi
        let teksti = "Alku on tässä. Oikeisto väittää muuta. Työttömyysturvaa tulisi heikentää. Emme hyväksy sitä. Loppu."
        #expect(otteet(teksti, ["työttömyysturva"])
            == ["Oikeisto väittää muuta. Työttömyysturvaa tulisi heikentää. Emme hyväksy sitä."])
    }

    @Test func rivinvaihdotJaTavutusPoistetaan() {
        let teksti = "Sitoudumme antamaan turvalli\u{AD}\nsuusehdot täyttä-\nville ydinvoima-\nhankkeille luvan maa-\nja metsätalouden rinnalla."
        #expect(otteet(teksti, ["ydinvoim"])
            == ["Sitoudumme antamaan turvallisuusehdot täyttäville ydinvoimahankkeille luvan maa- ja metsätalouden rinnalla."])
    }

    @Test func luettelomerkkiJaTyhjäRiviKatkaisevat() {
        let teksti = "Aivan toinen asia on tässä näin.\n\n• Lisäämme ydinvoimaa Suomeen jo ensi vuonna • Kolmas asia"
        #expect(otteet(teksti, ["ydinvoim"]) == ["Lisäämme ydinvoimaa Suomeen jo ensi vuonna"])
        #expect(otteet("Ydinvoima 12", ["ydinvoim"]).isEmpty)  // sisällysluettelo
    }

    @Test func fraasiJaKaikkiSanat() {
        let teksti = "Vahvistamme ammatillista koulutusta koko maassa nyt."
        #expect(otteet(teksti, ["ammatillista koulutus"]).count == 1)
        #expect(otteet(teksti, ["ammatillista maa"]).isEmpty)
        #expect(otteet(teksti, ["ammatillis", "maassa"], kaikki: true).count == 1)
        #expect(otteet(teksti, ["ammatillis", "puuttuu"], kaikki: true).isEmpty)
    }

    @Test func tavoitteetEnsinJaSisällysluetteloPois() {
        let teksti = "Ydinvoima on osa Suomen sähköntuotantoa jo nyt.\n\nYdinvoimaa on lisättävä Suomessa heti ensi vuonna.\n\n1.1. Ydinvoima ja muu energia 1.2. Vero ja raha"
        #expect(otteet(teksti, ["ydinvoim"])
            == ["Ydinvoimaa on lisättävä Suomessa heti ensi vuonna.", "Ydinvoima on osa Suomen sähköntuotantoa jo nyt."])
    }

    @Test func pitkäOteKatkaistaanSanarajasta() throws {
        let ote = try #require(otteet(String(repeating: "sana ", count: 200) + "ydinvoima " + String(repeating: "loppu ", count: 200),
                                      ["ydinvoim"]).first)
        #expect(ote.hasPrefix("… sana") && ote.hasSuffix("loppu …") && ote.count < 560)
    }
}

struct LupausTests {
    let kanta: Kanta
    let ydinvoima = Hakuehto(termit: ["ydinvoim"], kaikki: false)
    init() throws {
        func ohjelma(_ nimi: String, _ tyyppi: String, _ vuosi: Int) -> String {
            "INSERT INTO documents (title, party, type, year, language, body) VALUES ('\(nimi)', 'AAA', '\(tyyppi)', \(vuosi), 'fi', 'Haluamme lisää ydinvoimaa Suomeen (\(nimi)) heti.');"
        }
        kanta = try Kanta(url: Testikanta.luo(lisaa: ohjelma("V19", "vaaliohjelma", 2019) + ohjelma("V21", "vaaliohjelma", 2021)
            + ohjelma("V23", "vaaliohjelma", 2023) + ohjelma("P22", "puolueohjelma", 2022) + ohjelma("P26", "puolueohjelma", 2026)))
    }

    @Test func vainOhjelmatEnnenÄänestyksiä() async throws {
        func nimet(_ kausi: Vaalikausi, muut: Bool = false) async throws -> [String] {
            try await kanta.lupaukset("AAA", ehto: ydinvoima, kausi: kausi, muutOhjelmat: muut).map(\.ohjelma.otsikko)
        }
        #expect(try await nimet(.nykyinen) == ["V23"])
        #expect(try await nimet(.edellinen) == ["V19"])
        // Vuoden 2023 ja 2026 puolueohjelmista ei tiedetä, onko ne julkaistu ennen vaaleja
        #expect(try await nimet(.nykyinen, muut: true) == ["V23", "P22"])
        #expect(try await nimet(.edellinen, muut: true) == ["V19"])
    }

    @Test func puuttuvaOhjelmaJaPuuttuvaOsumaErottuvat() async throws {
        #expect(try await kanta.lupaukset("BBB", ehto: ydinvoima, kausi: .nykyinen).isEmpty)
        let ilman = try await kanta.lupaukset("AAA", ehto: Hakuehto(termit: ["alkohol"], kaikki: false), kausi: .nykyinen)
        #expect(ilman.count == 1 && ilman[0].otteet.isEmpty)
    }

    @Test func teemaohjelmatVainIlmanYleistäOhjelmaa() async throws {
        func rivi(_ nimi: String, _ puolue: String, _ tyyppi: String, _ vuosi: Int, _ url: String = "https://x.fi/a", _ kohtia: Int = 1) -> String {
            let teksti = (1...kohtia).map { "Haluamme lisää ydinvoimaa Suomeen (\(nimi) \($0)) heti." }.joined(separator: "\n\n")
            return "('\(nimi)', '\(puolue)', '\(tyyppi)', \(vuosi), 'fi', '\(url)', '\(teksti)')"
        }
        let teemat = ["AAA", "BBB"].flatMap { p in [
            rivi("Talouspoliittinen ohjelma", p, "vaaliohjelma", 2023),
            rivi("Energia", p, "puolueohjelma", 2023, "https://x.fi/uploads/2023/02/e.pdf", 3),
            rivi("Myöhempi", p, "puolueohjelma", 2023, "https://x.fi/uploads/2023/09/m.pdf"),
            rivi("Koulu", p, "puolueohjelma", 2022, "https://x.fi/a", 2), rivi("Vanha", p, "puolueohjelma", 2020),
        ] }
        let k = try Kanta(url: Testikanta.luo(lisaa: "INSERT INTO documents (title, party, type, year, language, url, body) VALUES "
            + (teemat + [rivi("Vaaliohjelma", "BBB", "vaaliohjelma", 2023)]).joined(separator: ",") + ";"))
        let a = try await k.lupaukset("AAA", ehto: ydinvoima, kausi: .nykyinen)
        #expect(a.map(\.ohjelma.otsikko) == ["Energia", "Koulu"])  // useimmin aiheen mainitsevat ensin
        #expect(a.allSatisfy { $0.teemaohjelma })
        let vanhat = try await k.lupaukset("AAA", ehto: ydinvoima, kausi: .nykyinen, muutOhjelmat: true)
        #expect(vanhat.filter { !$0.teemaohjelma }.map(\.ohjelma.otsikko) == ["Vanha"])
        let b = try await k.lupaukset("BBB", ehto: ydinvoima, kausi: .nykyinen)
        #expect(Set(b.map(\.ohjelma.otsikko)) == ["Talouspoliittinen ohjelma", "Vaaliohjelma"] && !b.contains { $0.teemaohjelma })
        let tyhja = try await k.lupaukset("AAA", ehto: Hakuehto(termit: ["alkohol"], kaikki: false), kausi: .nykyinen)
        #expect(tyhja.count == 1 && tyhja[0].teemaohjelma && tyhja[0].otteet.isEmpty)
    }

    @Test func muidenVaalienOhjelmatEivätOleLupauksiaEduskuntavaaleissa() async throws {
        let rivit = ["SDP:n seurakuntavaaliohjelma 2022", "Presidentinvaaliohjelma 2022", "Församlingsvalet 2022"].map {
            "('\($0)', 'AAA', 'puolueohjelma', 2022, 'fi', 'Haluamme lisää ydinvoimaa Suomeen (\($0)) heti.')"
        }
        let k = try Kanta(url: Testikanta.luo(lisaa: "INSERT INTO documents (title, party, type, year, language, body) VALUES "
            + rivit.joined(separator: ",") + ";"))
        for muut in [false, true] {
            #expect(try await k.lupaukset("AAA", ehto: ydinvoima, kausi: .nykyinen, muutOhjelmat: muut).isEmpty)
        }
    }

    @Test func julkaisukuukausiOsoitteestaTaiTekstinLopusta() {
        func ohjelma(_ url: String) -> Dokumentti {
            Dokumentti(id: 1, otsikko: "Koulu", puolue: "AAA", tyyppi: "puolueohjelma", vuosi: 2023, julkaistu: nil, lahde: URL(string: url))
        }
        #expect(ohjelma("https://x.fi/1503").onAlkuvuodelta("Virheet on myönnettävä.\nHelmikuu 2023\n"))
        #expect(ohjelma("https://x.fi/2023/02/a.pdf").onAlkuvuodelta(""))
        #expect(!ohjelma("https://x.fi/2023/09/a.pdf").onAlkuvuodelta("Helmikuu 2022"))
        #expect(!ohjelma("https://x.fi/1503").onAlkuvuodelta("Helmikuu 2023 oli kylmä."))
    }

    @Test func toinenVersioIlmanOsumaaJääPois() async throws {
        let kaksi = try Kanta(url: Testikanta.luo(lisaa: """
            INSERT INTO documents (title, party, type, year, language, body) VALUES
                ('Pitkä', 'AAA', 'vaaliohjelma', 2023, 'fi', 'Haluamme lisää ydinvoimaa Suomeen heti ensi vuonna.'),
                ('Lyhyt', 'AAA', 'vaaliohjelma', 2023, 'fi', 'Pelkkä esittelysivu.');
            """))
        #expect(try await kaksi.lupaukset("AAA", ehto: ydinvoima, kausi: .nykyinen).map(\.ohjelma.otsikko) == ["Pitkä"])
        let muu = Hakuehto(termit: ["alkohol"], kaikki: false)
        #expect(try await kaksi.lupaukset("AAA", ehto: muu, kausi: .nykyinen).map(\.ohjelma.otsikko) == ["Pitkä"])
    }

    @Test func äänestyksetKaudeltaIlmanBudjettia() async throws {
        let laki = Hakuehto(termit: ["verolaki", "pääluokka"], kaikki: false)
        let nyt = try await kanta.aiheenAanestykset("CCC", ehto: laki, kausi: .nykyinen)
        #expect(nyt.map(\.id) == [5, 2])
        #expect(nyt[0].aanet == Aanimaarat(jaa: 4, ei: 1, tyhja: 1, poissa: 2))
        #expect(try await kanta.aiheenAanestykset("CCC", ehto: laki, kausi: .edellinen).map(\.id) == [1])
        #expect(try await kanta.ryhmapuolueet(.nykyinen) == ["AAA", "BBB", "CCC"])
    }

    @Test func vapaaHaku() async throws {
        let aihe = try #require(try await kanta.vapaaAihe("verolaki"))
        #expect(try await kanta.aiheenAanestykset("AAA", ehto: aihe.aanestyshaku, kausi: .nykyinen).count == 2)
        #expect(try await kanta.vapaaAihe("🙂 ja") == nil)
    }

    @Test func lopullinenÄänestysOtsikosta() async throws {
        let malli = try #require(try await kanta.aanestykset(.init(kausi: .kaikki)).tulokset.first)
        func lopullinen(_ otsikko: String) -> Bool {
            Aanestys(id: 1, tunnus: malli.tunnus, aika: nil, otsikko: otsikko, asia: "", vaihe: nil, asiakirja: nil,
                     tulos: malli.tulos, onTulossivu: true).onLopullinen
        }
        #expect(lopullinen("Lakiehdotuksen hyväksyminen JAA / hylkääminen EI"))
        #expect(lopullinen("Hyväksyminen / Hylkääminen"))
        #expect(!lopullinen("Mietinnön lausumaehdotus 1 JAA / hylkääminen EI"))
        #expect(!lopullinen("Mietintö JAA / Ehdotus EI"))
    }

    @Test func mukanaTulevatAiheet() throws {
        let aiheet = try Aihelista.mukana().aiheet
        #expect(aiheet.count == 10 && Set(aiheet.map(\.id)).count == 10)
        for kausi in Vaalikausi.allCases { #expect(aiheet.contains { $0.kaudet.contains(kausi) }) }
        #expect(aiheet.allSatisfy { !$0.kaudet.isEmpty })
        for t in aiheet.flatMap({ $0.ohjelmahaku.termit + $0.aanestyshaku.termit }) {
            #expect(t == t.lowercased() && t.count >= 5)
        }
    }
}
