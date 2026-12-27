import Foundation

/// Sovelluskanta (`vaalikone export app`). Kaikki kyselyt ajetaan pois pääsäikeestä.
public actor Kanta {
    public static let rakenneversio = "2"

    private let yhteys: Yhteys
    public nonisolated let tiedot: Aineistotiedot

    public init(url: URL?) throws {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { throw KantaVirhe.puuttuu }
        let yhteys = try Yhteys(vainLuku: url)
        let meta = Dictionary(
            try yhteys.rivit("SELECT key, value FROM meta") { ($0.teksti(0) ?? "", $0.teksti(1) ?? "") },
            uniquingKeysWith: { a, _ in a })
        let versio = meta["schema_version"] ?? "?"
        guard versio == Self.rakenneversio else { throw KantaVirhe.vaaraVersio(versio) }
        self.yhteys = yhteys
        tiedot = Aineistotiedot(
            viimeisinAanestys: Paivays.suomeksi(meta["latest_voting"]) ?? "ei tiedossa",
            luotu: Paivays.suomeksi(meta["created_at"]) ?? "ei tiedossa",
            dokumentteja: try yhteys.luku("SELECT count(*) FROM documents"),
            aanestyksia: try yhteys.luku("SELECT count(*) FROM votings"))
    }

    // MARK: - Dokumentit

    public func puolueet() throws -> [Puolue] {
        try yhteys.rivit("""
            SELECT p.abbreviation, p.name, p.website, count(d.id)
            FROM parties p LEFT JOIN documents d ON d.party = p.abbreviation
            GROUP BY p.abbreviation ORDER BY p.name
            """) {
            Puolue(lyhenne: $0.teksti(0) ?? "", nimi: $0.teksti(1) ?? "",
                   sivusto: Self.osoite($0.teksti(2)), dokumentteja: $0.luku(3) ?? 0)
        }
    }

    /// Kokeilee hakuportaat ja palauttaa parhaat osumat ensin.
    public func hae(_ kysely: String, rajaus: Hakurajaus = .init(), raja: Int = 50) throws -> Dokumenttihaku {
        guard let ehto = try valitse(Hakusanat.portaat(kysely, myosJokin: true), rajaukset: [rajaus]) else {
            return Dokumenttihaku(ehto: nil, sivu: Tulossivu(yhteensa: 0, tulokset: []))
        }
        return Dokumenttihaku(ehto: ehto, sivu: try hae(ehto: ehto, rajaus: rajaus, raja: raja))
    }

    /// Sama haku usealle puolueelle. Ehto on kaikille sama, jotta tulokset ovat vertailukelpoisia.
    public func vertaa(_ kysely: String, puolueet: [String], tyypit: Set<Dokumenttityyppi> = [],
                       raja: Int = 5) throws -> Vertailu {
        let rajaukset = puolueet.map { Hakurajaus(puolue: $0, tyypit: tyypit) }
        guard let ehto = try valitse(Hakusanat.portaat(kysely, myosJokin: true), rajaukset: rajaukset) else {
            return Vertailu(ehto: nil, sivut: [])
        }
        return Vertailu(ehto: ehto, sivut: try zip(puolueet, rajaukset).map {
            ($0, try hae(ehto: ehto, rajaus: $1, raja: raja))
        })
    }

    /// Ensimmäinen porras, jolla on osumia jossakin rajauksessa; muuten tarkin.
    private func valitse(_ portaat: [Hakuehto], rajaukset: [Hakurajaus]) throws -> Hakuehto? {
        for porras in portaat {
            for rajaus in rajaukset {
                let (ehto, arvot) = Self.ehto(rajaus)
                let osumia = try yhteys.luku("""
                    SELECT EXISTS (SELECT 1 FROM documents_fts JOIN documents d ON d.id = documents_fts.rowid
                    WHERE documents_fts MATCH ?\(ehto))
                    """, [.teksti(porras.fts)] + arvot)
                if osumia > 0 { return porras }
            }
        }
        return portaat.first
    }

    /// Parhaat osumat ensin (bm25, otsikko painavampi).
    public func hae(ehto hakuehto: Hakuehto, rajaus: Hakurajaus = .init(),
                    raja: Int = 50) throws -> Tulossivu<Hakutulos> {
        let lauseke = hakuehto.fts
        let (ehto, arvot) = Self.ehto(rajaus)
        let mista = """
            FROM documents_fts JOIN documents d ON d.id = documents_fts.rowid
            WHERE documents_fts MATCH ?\(ehto)
            """
        let yhteensa = try yhteys.luku("SELECT count(*) \(mista)", [.teksti(lauseke)] + arvot)
        let loydetyt = try yhteys.rivit("""
            SELECT \(Self.dokumenttisarakkeet) \(mista)
            ORDER BY bm25(documents_fts, 5.0, 1.0), d.id LIMIT ?
            """, [.teksti(lauseke)] + arvot + [.luku(raja)], Self.dokumentti)

        // Katkelma lasketaan vain näytettäville: ORDER BY:n kanssa se laskettaisiin joka osumalle
        let paikat = Array(repeating: "?", count: loydetyt.count).joined(separator: ",")
        let kohdat = Dictionary(uniqueKeysWithValues: try yhteys.rivit("""
            SELECT rowid, snippet(documents_fts, 1, char(2), char(3), '…', 32) FROM documents_fts
            WHERE documents_fts MATCH ? AND rowid IN (\(paikat))
            """, [.teksti(lauseke)] + loydetyt.map { .luku($0.id) }) {
            ($0.luku(0) ?? 0, Self.palat($0.teksti(1) ?? ""))
        })
        return Tulossivu(yhteensa: yhteensa,
                         tulokset: loydetyt.map { Hakutulos(dokumentti: $0, kohta: kohdat[$0.id] ?? []) })
    }

    public func dokumentit(puolue: String) throws -> [Dokumentti] {
        try yhteys.rivit("""
            SELECT \(Self.dokumenttisarakkeet) FROM documents d WHERE d.party = ?
            ORDER BY d.year IS NULL, d.year DESC, d.published_at DESC, d.title
            """, [.teksti(puolue)], Self.dokumentti)
    }

    public func teksti(dokumentti id: Int) throws -> String {
        try yhteys.rivit("SELECT body FROM documents WHERE id = ?", [.luku(id)]) { $0.teksti(0) ?? "" }.first ?? ""
    }

    // MARK: - Äänestykset

    /// Uusin ensin; tyhjä kysely listaa kaikki. Myös asiakirjan tunnus käy hauksi (HE 113/2025).
    public func aanestykset(_ rajaus: Aanestysrajaus, raja: Int = 50) throws -> Tulossivu<Aanestys> {
        guard let (ehto, arvot) = try aanestysehto(rajaus) else { return Tulossivu(yhteensa: 0, tulokset: []) }
        return Tulossivu(
            yhteensa: try yhteys.luku("SELECT count(*) FROM votings v WHERE \(ehto)", arvot),
            tulokset: try yhteys.rivit("""
                SELECT \(Self.aanestyssarakkeet) FROM votings v WHERE \(ehto)
                ORDER BY v.voted_at DESC, v.id DESC LIMIT ?
                """, arvot + [.luku(raja)], Self.aanestys))
    }

    public func ryhmat(aanestys id: Int) throws -> [Ryhmatulos] {
        try yhteys.rivit("""
            SELECT group_code, group_name, party, jaa, ei, tyhja, poissa FROM voting_groups
            WHERE voting = ? ORDER BY jaa + ei + tyhja + poissa DESC, group_code
            """, [.luku(id)]) {
            Ryhmatulos(koodi: $0.teksti(0) ?? "", nimi: $0.teksti(1) ?? $0.teksti(0) ?? "",
                       puolue: $0.teksti(2), aanet: Self.aanet($0, 3))
        }
    }

    /// nil, jos äänestys on uudempi kuin sovelluksen aineisto.
    public func aanestys(tunnus: String) throws -> Aanestys? {
        try yhteys.rivit("SELECT \(Self.aanestyssarakkeet) FROM votings v WHERE v.voting_id = ?",
                         [.teksti(tunnus)], Self.aanestys).first
    }

    // MARK: - Louhinta

    /// Ehto, jolla aiheen luvut lasketaan. Valitaan kerran kaikista ryhmäpuheenvuoroista, jotta
    /// vuodet, puolueet ja dokumenttilista käyttävät samaa ehtoa.
    public func aiheenEhto(_ kysely: String) throws -> Hakuehto? {
        try valitse(Hakusanat.portaat(kysely, myosJokin: false), rajaukset: [.init(tyypit: [.puheenvuoro])])
    }

    /// Aihetta käsitelleiden ryhmäpuheenvuorojen osuus vuoden kaikista ryhmäpuheenvuoroista.
    public func aiheVuosittain(_ ehto: Hakuehto) throws -> [Vuosiosuus] {
        return try yhteys.rivit("""
            SELECT year, count(*), sum(id IN (SELECT rowid FROM documents_fts WHERE documents_fts MATCH ?))
            FROM documents WHERE type = 'puheenvuoro' AND year IS NOT NULL GROUP BY year ORDER BY year
            """, [.teksti(ehto.fts)]) {
            Vuosiosuus(vuosi: $0.luku(0) ?? 0, osuus: Osuus(osumat: $0.luku(2) ?? 0, kaikki: $0.luku(1) ?? 0))
        }
    }

    /// Sama puolueittain: osuus puolueen omista ryhmäpuheenvuoroista (vuosi nil = kaikki vuodet).
    public func aihePuolueittain(_ ehto: Hakuehto, vuosi: Int? = nil) throws -> [Puolueosuus] {
        let osuudet = try yhteys.rivit("""
            SELECT party, count(*), sum(id IN (SELECT rowid FROM documents_fts WHERE documents_fts MATCH ?))
            FROM documents WHERE type = 'puheenvuoro' AND party IS NOT NULL
            \(vuosi == nil ? "" : "AND year = ?") GROUP BY party ORDER BY party
            """, [.teksti(ehto.fts)] + (vuosi.map { [.luku($0)] } ?? [])) {
            Puolueosuus(puolue: $0.teksti(0) ?? "", osuus: Osuus(osumat: $0.luku(2) ?? 0, kaikki: $0.luku(1) ?? 0))
        }
        return osuudet.sorted { ($1.osuus.arvo, $0.puolue) < ($0.osuus.arvo, $1.puolue) }
    }

    /// Kuinka usein kahden puolueen ryhmien enemmistö oli samalla kannalla.
    /// Mukana ovat äänestykset, joissa kummallakin ryhmällä on enemmistö (jaa ≠ ei).
    public func puolueparit(_ rajaus: Aanestysrajaus) throws -> [Puoluepari] {
        guard let (ehto, arvot) = try aanestysehto(rajaus) else { return [] }
        let parit = try yhteys.rivit("""
            SELECT a.party, b.party, sum((a.jaa > a.ei) = (b.jaa > b.ei)), count(*)
            FROM votings v
            JOIN voting_groups a ON a.voting = v.id AND a.party IS NOT NULL AND a.jaa != a.ei
            JOIN voting_groups b ON b.voting = v.id AND b.party > a.party AND b.jaa != b.ei
            WHERE \(ehto) GROUP BY a.party, b.party
            """, arvot) {
            Puoluepari(a: $0.teksti(0) ?? "", b: $0.teksti(1) ?? "",
                       samaa: Osuus(osumat: $0.luku(2) ?? 0, kaikki: $0.luku(3) ?? 0))
        }
        return parit.sorted { ($1.samaa.arvo, $0.id) < ($0.samaa.arvo, $1.id) }
    }

    /// Äänestykset, joissa kahden puolueen enemmistöt olivat vastakkain, uusin ensin.
    public func erimielisyydet(_ a: String, _ b: String, rajaus: Aanestysrajaus,
                               raja: Int = 50) throws -> Tulossivu<Erimielisyys> {
        guard let (ehto, arvot) = try aanestysehto(rajaus) else { return Tulossivu(yhteensa: 0, tulokset: []) }
        let mista = """
            FROM votings v
            JOIN voting_groups a ON a.voting = v.id AND a.party = ? AND a.jaa != a.ei
            JOIN voting_groups b ON b.voting = v.id AND b.party = ? AND b.jaa != b.ei
            WHERE (a.jaa > a.ei) != (b.jaa > b.ei) AND \(ehto)
            """
        let kaikki: [Arvo] = [.teksti(a), .teksti(b)] + arvot
        return Tulossivu(
            yhteensa: try yhteys.luku("SELECT count(*) \(mista)", kaikki),
            tulokset: try yhteys.rivit("""
                SELECT \(Self.aanestyssarakkeet), a.jaa, a.ei, a.tyhja, a.poissa, b.jaa, b.ei, b.tyhja, b.poissa
                \(mista) ORDER BY v.voted_at DESC, v.id DESC LIMIT ?
                """, kaikki + [.luku(raja)]) {
                Erimielisyys(aanestys: Self.aanestys($0), a: Self.aanet($0, 12), b: Self.aanet($0, 16))
            })
    }

    /// Äänestykset, joissa saman ryhmän sisällä oli sekä jaa- että ei-ääniä.
    /// Järjestys: ryhmän vähemmistön koko, sitten vähemmistön osuus, sitten uusin.
    public func hajonnat(_ rajaus: Aanestysrajaus, puolue: String? = nil,
                         raja: Int = 50) throws -> Tulossivu<Hajonta> {
        guard let (ehto, arvot) = try aanestysehto(rajaus) else { return Tulossivu(yhteensa: 0, tulokset: []) }
        let mista = """
            FROM votings v JOIN voting_groups g ON g.voting = v.id
            WHERE g.party IS NOT NULL AND g.jaa > 0 AND g.ei > 0 AND \(ehto)
            \(puolue == nil ? "" : "AND g.party = ?")
            """
        let kaikki = arvot + (puolue.map { [.teksti($0)] } ?? [])
        return Tulossivu(
            yhteensa: try yhteys.luku("SELECT count(*) \(mista)", kaikki),
            tulokset: try yhteys.rivit("""
                SELECT \(Self.aanestyssarakkeet), g.jaa, g.ei, g.tyhja, g.poissa, g.party \(mista)
                ORDER BY min(g.jaa, g.ei) DESC, 1.0 * min(g.jaa, g.ei) / (g.jaa + g.ei) DESC,
                         v.voted_at DESC, v.id DESC LIMIT ?
                """, kaikki + [.luku(raja)]) {
                Hajonta(aanestys: Self.aanestys($0), puolue: $0.teksti(16) ?? "", aanet: Self.aanet($0, 12))
            })
    }

    /// Äänestykset, joissa hallituksen (tai opposition) ryhmistä ainakin yhden enemmistö oli jaa ja
    /// ainakin yhden ei. Hallitus on äänestyspäivän hallitus. Uusin ensin.
    public func rintamat(_ rajaus: Aanestysrajaus, puoli: Puoli, raja: Int = 50) throws -> Tulossivu<Rintama> {
        guard let (ehto, arvot) = try aanestysehto(rajaus) else { return Tulossivu(yhteensa: 0, tulokset: []) }
        let omalla = "g.party IS NOT NULL AND h.party IS \(puoli == .hallitus ? "NOT NULL" : "NULL")"
        func summat(_ h: String) -> String {
            ["jaa", "ei", "tyhja", "poissa"].map { "sum(iif(h.party IS \(h), g.\($0), 0))" }.joined(separator: ", ")
        }
        let mista = """
            FROM votings v JOIN voting_groups g ON g.voting = v.id
            LEFT JOIN government_parties h
                ON h.party = g.party AND v.voted_at >= h.first_day AND v.voted_at < h.end_day
            WHERE \(ehto) AND EXISTS (SELECT 1 FROM government_parties k
                WHERE v.voted_at >= k.first_day AND v.voted_at < k.end_day)
            GROUP BY v.id
            HAVING sum(\(omalla) AND g.jaa > g.ei) > 0 AND sum(\(omalla) AND g.ei > g.jaa) > 0
            """
        return Tulossivu(
            yhteensa: try yhteys.luku("SELECT count(*) FROM (SELECT v.id \(mista))", arvot),
            tulokset: try yhteys.rivit("""
                SELECT \(Self.aanestyssarakkeet), \(summat("NOT NULL")), \(summat("NULL")),
                    group_concat(iif(\(omalla) AND g.jaa > g.ei, g.party, NULL)),
                    group_concat(iif(\(omalla) AND g.ei > g.jaa, g.party, NULL))
                \(mista) ORDER BY v.voted_at DESC, v.id DESC LIMIT ?
                """, arvot + [.luku(raja)]) {
                Rintama(aanestys: Self.aanestys($0), hallitus: Self.aanet($0, 12), oppositio: Self.aanet($0, 16),
                        jaa: Self.lista($0.teksti(20)), ei: Self.lista($0.teksti(21)))
            })
    }

    // MARK: - Lupaus ja äänestys

    /// Puolueen ohjelmat, jotka on varmasti julkaistu ennen kauden äänestyksiä. Aineistossa on
    /// ohjelmista vain vuosi, joten muista kuin vaaliohjelmista otetaan vaalivuotta vanhemmat.
    /// Tyhjä lista: aineistossa ei ole ohjelmaa. Ohjelma ilman otteita: haku ei löytänyt kohtaa.
    ///
    /// Jos puolueella ei ole yleistä vaaliohjelmaa, mukaan tulevat vaalien alla julkaistut teemaohjelmat:
    /// vaalivuoden "…poliittinen ohjelma", edellisvuoden puolueohjelmat ja vaalivuoden puolueohjelmat, joiden
    /// lähdeosoite tai tekstin lopun päiväys näyttää julkaisun tammi–maaliskuulle. Sääntö on kaikille puolueille sama.
    public func lupaukset(_ puolue: String, ehto: Hakuehto, kausi: Vaalikausi,
                          muutOhjelmat: Bool = false) throws -> [Ohjelmakohdat] {
        var nahdyt = Set<String>()
        let rivit = try yhteys.rivit("""
            SELECT \(Self.dokumenttisarakkeet), d.body FROM documents d
            WHERE d.party = ? AND ((d.type = 'vaaliohjelma' AND d.year = ?)
                \(muutOhjelmat ? "OR (d.type = 'puolueohjelma' AND d.year < ? AND d.year >= ? - 4)" : "")
                OR (d.type = 'puolueohjelma' AND d.year IN (? - 1, ?)))
            ORDER BY d.type DESC, d.year DESC, d.language != 'fi', length(d.body) DESC, d.id
            """, [.teksti(puolue), .luku(kausi.vaalivuosi)]
                + (muutOhjelmat ? [.luku(kausi.vaalivuosi), .luku(kausi.vaalivuosi)] : [])
                + [.luku(kausi.vaalivuosi), .luku(kausi.vaalivuosi)]) {
            (Self.dokumentti($0), $0.teksti(7) ?? "")
        }.filter { dokumentti, teksti in
            !dokumentti.onMuidenVaalienOhjelma
                && (dokumentti.onVaaliohjelma || dokumentti.vuosi != kausi.vaalivuosi || dokumentti.onAlkuvuodelta(teksti))
        }
        let onYleinen = rivit.contains { $0.0.onVaaliohjelma && !$0.0.onTeemaohjelma }
        let kaikki = rivit.filter { dokumentti, _ in
            dokumentti.onVaaliohjelma || !onYleinen || (muutOhjelmat && (dokumentti.vuosi ?? .max) < kausi.vaalivuosi)
        }.map { dokumentti, teksti in
            // Sama virke voi olla ohjelman kahdessa versiossa
            let otteet = Otteet.etsi(teksti, ehto: ehto).filter { nahdyt.insert($0.map(\.teksti).joined()).inserted }
            let teema = !onYleinen && (dokumentti.onVaaliohjelma || (dokumentti.vuosi ?? 0) >= kausi.vaalivuosi - 1)
            return Ohjelmakohdat(ohjelma: dokumentti, otteet: otteet, teemaohjelma: teema)
        }
        guard onYleinen else {
            // Teemaohjelmia voi olla monta, ja aihe mainitaan useissa ohimennen: näytetään kaksi, joissa se
            // esiintyy useimmin. Jos kohtaa ei löytynyt, yksi riittää kertomaan sen.
            let teemat = kaikki.filter(\.teemaohjelma)
            let osuneet = teemat.filter { !$0.otteet.isEmpty }.enumerated()
                .sorted { ($1.element.otteet.count, $0.offset) < ($0.element.otteet.count, $1.offset) }.map(\.element)
            return Array(osuneet.isEmpty ? teemat.prefix(1) : osuneet.prefix(2))
                + kaikki.filter { !$0.teemaohjelma && !$0.otteet.isEmpty }
        }
        // Samasta vaaliohjelmasta voi olla kaksi versiota tai käännös: tyhjä näytetään vain,
        // jos kohtaa ei löytynyt mistään versiosta
        let vaali = kaikki.filter(\.ohjelma.onVaaliohjelma)
        let osuneet = vaali.filter { !$0.otteet.isEmpty }
        return (osuneet.isEmpty ? Array(vaali.prefix(1)) : osuneet)
            + kaikki.filter { !$0.ohjelma.onVaaliohjelma && !$0.otteet.isEmpty }
    }

    /// Aiheen äänestykset ja puolueen ryhmän äänet, uusin ensin. Haku ja rajaus ovat kaikille
    /// puolueille samat. Talousarvion kohdat jäävät pois.
    public func aiheenAanestykset(_ puolue: String, ehto: Hakuehto, kausi: Vaalikausi) throws -> [Puolueaani] {
        try yhteys.rivit("""
            SELECT \(Self.aanestyssarakkeet), g.jaa, g.ei, g.tyhja, g.poissa
            FROM votings v JOIN voting_groups g ON g.voting = v.id AND g.party = ?
            WHERE v.voted_at >= ? AND v.voted_at < ? AND coalesce(v.stage, '') != 'Budjetin alikohta'
                AND v.id IN (SELECT rowid FROM votings_fts WHERE votings_fts MATCH ?)
            ORDER BY v.voted_at DESC, v.id DESC
            """, [.teksti(puolue), .teksti(kausi.alku), .teksti(kausi.loppu), .teksti(ehto.fts)]) {
            Puolueaani(aanestys: Self.aanestys($0), aanet: Self.aanet($0, 12))
        }
    }

    /// Puolueet, joilla oli kaudella oma eduskuntaryhmä.
    public func ryhmapuolueet(_ kausi: Vaalikausi) throws -> [String] {
        try yhteys.rivit("""
            SELECT DISTINCT g.party FROM votings v JOIN voting_groups g ON g.voting = v.id
            WHERE v.voted_at >= ? AND v.voted_at < ? AND g.party IS NOT NULL ORDER BY g.party
            """, [.teksti(kausi.alku), .teksti(kausi.loppu)]) { $0.teksti(0) ?? "" }
    }

    /// Vapaan haun ehdot: sama kaikille puolueille, joten porras valitaan koko aineistosta.
    public func vapaaAihe(_ kysely: String) throws -> Aihe? {
        let portaat = Hakusanat.portaat(kysely, myosJokin: false)
        guard let tarkin = portaat.first,
              let ohjelmat = try valitse(portaat, rajaukset: [.init(tyypit: [.vaaliohjelma, .puolueohjelma])])
        else { return nil }
        let aanestykset = try portaat.first {
            try yhteys.luku("SELECT EXISTS (SELECT 1 FROM votings_fts WHERE votings_fts MATCH ?)", [.teksti($0.fts)]) > 0
        }
        return Aihe(id: "vapaa", nimi: kysely, kaudet: Set(Vaalikausi.allCases), ohjelmahaku: ohjelmat, aanestyshaku: aanestykset ?? tarkin)
    }

    // MARK: - Apurit

    private static func lista(_ teksti: String?) -> [String] {
        (teksti ?? "").split(separator: ",").map(String.init).sorted()
    }

    private static let dokumenttisarakkeet = "d.id, d.title, d.party, d.type, d.year, d.published_at, d.url"
    private static let aanestyssarakkeet = """
        v.id, v.voting_id, v.voted_at, v.title, v.item_title, v.stage, v.document_ref, \
        v.jaa, v.ei, v.tyhja, v.poissa, v.has_result_page
        """

    private static func dokumentti(_ r: Rivi) -> Dokumentti {
        Dokumentti(id: r.luku(0) ?? 0, otsikko: r.teksti(1) ?? "Nimetön", puolue: r.teksti(2),
                   tyyppi: r.teksti(3) ?? "", vuosi: r.luku(4), julkaistu: Paivays.suomeksi(r.teksti(5)),
                   lahde: osoite(r.teksti(6)))
    }

    private static func aanestys(_ r: Rivi) -> Aanestys {
        // Yhdistetyissä asioissa nimikkeet on erotettu pystyviivalla
        let asia = (r.teksti(4) ?? "").split(separator: "|")
            .map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "\n")
        return Aanestys(id: r.luku(0) ?? 0, tunnus: r.teksti(1) ?? "", aika: r.teksti(2),
                        otsikko: r.teksti(3) ?? "", asia: asia, vaihe: r.teksti(5),
                        asiakirja: r.teksti(6), tulos: aanet(r, 7),
                        onTulossivu: r.luku(11) == 1)
    }

    private static func aanet(_ r: Rivi, _ i: Int32) -> Aanimaarat {
        Aanimaarat(jaa: r.luku(i) ?? 0, ei: r.luku(i + 1) ?? 0,
                   tyhja: r.luku(i + 2) ?? 0, poissa: r.luku(i + 3) ?? 0)
    }

    /// Vain http(s); puheenvuorojen osoitteissa on välilyöntejä, jotka URL koodaa.
    static func osoite(_ teksti: String?) -> URL? {
        guard let teksti, let url = URL(string: teksti), url.scheme == "https" || url.scheme == "http"
        else { return nil }
        return url
    }

    private static func ehto(_ rajaus: Hakurajaus) -> (String, [Arvo]) {
        var ehto = ""
        var arvot: [Arvo] = []
        if let puolue = rajaus.puolue {
            ehto += " AND d.party = ?"
            arvot.append(.teksti(puolue))
        }
        if !rajaus.tyypit.isEmpty {
            ehto += " AND d.type IN (\(rajaus.tyypit.map { _ in "?" }.joined(separator: ",")))"
            arvot += rajaus.tyypit.map { .teksti($0.rawValue) }
        }
        if let vuosi = rajaus.vuosi {
            ehto += " AND d.year = ?"
            arvot.append(.luku(vuosi))
        }
        return (ehto, arvot)
    }

    /// Äänestysten hakuehto näytettäväksi, esim. "ydinvoim*" tai "HE 113/2025 vp".
    public func aanestyshaunKuvaus(_ kysely: String) throws -> String? {
        switch try aanestyshaku(kysely) {
        case .asiakirja(let tunnus): tunnus
        case .sanat(let ehto): ehto.kuvaus
        case .kaikki, .eiHaettavaa: nil
        }
    }

    private enum Aanestyshaku {
        case kaikki, eiHaettavaa
        case asiakirja(String)
        case sanat(Hakuehto)
    }

    /// Porras valitaan koko aineistosta, joten sama kysely tarkoittaa samaa kaikilla kausilla.
    private func aanestyshaku(_ kysely: String) throws -> Aanestyshaku {
        let kysely = kysely.trimmingCharacters(in: .whitespacesAndNewlines)
        if kysely.isEmpty { return .kaikki }
        if let tunnus = kysely.wholeMatch(of: /([A-Za-zÅÄÖåäö]{1,5})\s+(\d+\/\d{4})(\s+vp)?/) {
            return .asiakirja("\(tunnus.1.uppercased()) \(tunnus.2) vp")
        }
        let portaat = Hakusanat.portaat(kysely, myosJokin: false)
        let valittu = try portaat.first {
            try yhteys.luku("SELECT EXISTS (SELECT 1 FROM votings_fts WHERE votings_fts MATCH ?)", [.teksti($0.fts)]) > 0
        }
        return (valittu ?? portaat.first).map { .sanat($0) } ?? .eiHaettavaa
    }

    /// nil = kyselyssä on tekstiä mutta ei yhtään hakusanaa, joten osumia ei ole.
    private func aanestysehto(_ rajaus: Aanestysrajaus) throws -> (String, [Arvo])? {
        var ehdot = ["v.voted_at >= ?", "v.voted_at < ?"]
        var arvot: [Arvo] = [.teksti(rajaus.kausi.alku), .teksti(rajaus.kausi.loppu)]
        if !rajaus.budjetti {
            ehdot.append("coalesce(v.stage, '') != 'Budjetin alikohta'")
        }
        switch try aanestyshaku(rajaus.kysely) {
        case .kaikki: break
        case .eiHaettavaa: return nil
        case .asiakirja(let tunnus):
            ehdot.append("v.document_ref = ?")
            arvot.append(.teksti(tunnus))
        case .sanat(let ehto):
            ehdot.append("v.id IN (SELECT rowid FROM votings_fts WHERE votings_fts MATCH ?)")
            arvot.append(.teksti(ehto.fts))
        }
        return (ehdot.joined(separator: " AND "), arvot)
    }

    /// FTS5:n katkelma paloiksi; rivinvaihdot ja peräkkäiset välit yhdeksi väliksi.
    static func palat(_ katkelma: String) -> [Pala] {
        let siisti = katkelma.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        var tulos: [Pala] = []
        for (i, osa) in siisti.components(separatedBy: "\u{2}").enumerated() {
            guard i > 0, let loppu = osa.firstIndex(of: "\u{3}") else {
                if !osa.isEmpty { tulos.append(Pala(teksti: osa, osuma: false)) }
                continue
            }
            tulos.append(Pala(teksti: String(osa[..<loppu]), osuma: true))
            let jatko = String(osa[osa.index(after: loppu)...])
            if !jatko.isEmpty { tulos.append(Pala(teksti: jatko, osuma: false)) }
        }
        return tulos
    }
}

extension Dokumentti {
    var onVaaliohjelma: Bool { tyyppi == Dokumenttityyppi.vaaliohjelma.rawValue }

    /// Seurakunta- ja presidentinvaalien ohjelmat ovat kannassa puolueohjelmina, mutta ne eivät ole lupauksia eduskuntatyöstä.
    var onMuidenVaalienOhjelma: Bool {
        otsikko.lowercased().contains(/seurakuntavaal|församlingsval|presidentinvaal|presidentval/)
    }

    /// Nimi kertoo yhden aihealueen, esimerkiksi "Talouspoliittinen ohjelma". "Poliittinen ohjelma" on yleinen.
    var onTeemaohjelma: Bool { otsikko.lowercased().contains(/[a-zåäö]poliittinen ohjelma/) }

    /// Julkaistu ennen kevään vaaleja: osoitteessa on ".../2023/02/..." tai teksti päättyy "Helmikuu 2023".
    func onAlkuvuodelta(_ teksti: String) -> Bool {
        guard let vuosi else { return false }
        if let osoite = lahde?.absoluteString, ["01", "02", "03"].contains(where: { osoite.contains("/\(vuosi)/\($0)/") }) {
            return true
        }
        let loppu = teksti.suffix(60).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return ["tammikuu", "helmikuu", "maaliskuu"].contains { loppu.hasSuffix("\($0) \(vuosi)") }
    }
}
