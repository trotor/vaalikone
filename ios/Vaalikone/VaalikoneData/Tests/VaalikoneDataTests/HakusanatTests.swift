import Testing
@testable import VaalikoneData

struct HakusanatTests {
    /// Odotusarvot on ajettu Pythonin search_terms-funktiolla.
    static let odotukset: [(String, [String])] = [
        ("ydinvoima", ["ydinv"]),
        ("Mitä mieltä SDP on ydinvoimasta?", ["mielt", "sdp", "ydinvoim"]),
        ("EU ja eu", ["eu"]),
        ("PS KD verotus", ["ps", "kd", "verot"]),
        ("vaihtoehtobudjetissa suojaosasta", ["vaihtoehtobudjet", "suojaos"]),
        ("\"ydin* AND (NEAR OR", ["ydin", "and", "near", "or"]),
        ("2027 budjetti", ["2027", "budje"]),
        ("a b c", []),
        ("sää SÄÄ", ["sää"]),
        ("maahanmuutto työ perhe koulu terveys vero ilmasto velka eläke",
         ["maahanmu", "työ", "perhe", "koulu", "terve", "vero", "ilmas", "velka"]),
        ("sosiaali- ja terveyspalvelut", ["sosia", "terveyspalv"]),
        ("🙂 ☢️", []),
        ("½ talous", ["talou"]),
        ("HE 113/2025 vp", ["he", "113", "2025"]),
    ]

    @Test(arguments: odotukset)
    func samatSanatKuinPalvelimella(kysely: String, odotus: [String]) {
        #expect(Hakusanat.vartalot(kysely) == odotus)
    }

    @Test func alaviivaErottaaSanatKutenFTS5() {
        #expect(Hakusanat.vartalot("___ foo_bar") == ["foo", "bar"])
    }

    @Test func hajotettuÄKelpaa() {
        #expect(Hakusanat.vartalot("sa\u{308}a\u{308}") == ["sää"])
    }

    @Test func portaatTarkimmastaVäljimpään() {
        let portaat = Hakusanat.portaat("Perintövero ja sää", myosJokin: true)
        #expect(portaat.map(\.kuvaus) == ["perintöver* ja sää*", "perintö* ja sää*", "perintöver* tai sää*"])
        #expect(portaat.map(\.fts) == [#""perintöver"* AND "sää"*"#, #""perintö"* AND "sää"*"#,
                                       #""perintöver"* OR "sää"*"#])
        #expect(Hakusanat.portaat("Perintövero ja sää", myosJokin: false).count == 2)
        #expect(Hakusanat.portaat("ydinvoima 2027", myosJokin: false)[0].termit == ["ydinvoim", "2027"])
        #expect(Hakusanat.portaat("? ja", myosJokin: true).isEmpty)
    }

    @Test func osumatSananAlusta() {
        let t = "Ydinvoima, pienydinvoima ja YDINVOIMALA"
        #expect(Hakusanat.osumat(t, termit: ["ydinv"]).map { String(t[$0]) } == ["Ydinvoima", "YDINVOIMALA"])
    }
}

struct LukutekstiTests {
    @Test func rivitysPuretaanMuttaSanatSäilyvät() {
        let teksti = "Otsikko\nEnsimmäinen rivi\n  jatkuu tavu-\nviivalla.\n\nToinen."
        let luku = Lukuteksti(teksti, termit: ["jatku"])
        #expect(luku.kappaleet.map(\.teksti) == ["Otsikko", "Ensimmäinen rivi jatkuu tavu- viivalla.", "Toinen."])
        #expect(luku.osumat == [1])
    }

    @Test func pitkäKappaleJaetaanVirkkeistäJaSisältöSäilyy() {
        let teksti = Array(repeating: "Tämä on virke numero yksi.", count: 200).joined(separator: " ")
        let luku = Lukuteksti(teksti, termit: [])
        #expect(luku.kappaleet.count > 5)
        #expect(luku.kappaleet.map(\.teksti).joined(separator: " ") == teksti)
    }

    @Test func aloitetaanKappaleestaJossaOnEnitenHakusanoja() {
        let luku = Lukuteksti("Vero.\nMuuta.\nVero ja työ.\nTyö.", termit: ["vero", "työ"])
        #expect(luku.osumat == [0, 2, 3])
        #expect(luku.alku == 1)
    }

    @Test func tyhjäTeksti() {
        #expect(Lukuteksti("", termit: ["a"]).kappaleet.isEmpty)
    }
}
