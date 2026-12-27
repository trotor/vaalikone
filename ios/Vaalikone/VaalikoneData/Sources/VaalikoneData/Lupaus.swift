import Foundation

/// Vaalikausi ja sitä edeltäneet eduskuntavaalit.
public enum Vaalikausi: String, Decodable, Sendable, CaseIterable, Identifiable {
    case nykyinen, edellinen

    public var id: String { rawValue }
    public var vaalivuosi: Int { self == .nykyinen ? 2023 : 2019 }
    public var nimi: String { self == .nykyinen ? "2023–" : "2019–2023" }

    var alku: String { self == .nykyinen ? "2023-04-05" : "2019-04-17" }
    var loppu: String { self == .nykyinen ? "9999" : "2023-04-05" }
}

/// Ohjelmissa ja äänestyksissä on eri hakusanat: ohjelma puhuu ydinvoimasta, laki on ydinenergialaki.
public struct Aihe: Sendable, Hashable, Identifiable {
    public let id: String
    public let nimi: String
    /// Kaudet, joilta otteiden osuvuus on mitattu riittäväksi. Muuta aihetta voi hakea vapaalla haulla.
    public let kaudet: Set<Vaalikausi>
    public let ohjelmahaku: Hakuehto
    public let aanestyshaku: Hakuehto
}

/// Aiheet ovat dataa, jotta ne voi myöhemmin hakea palvelimelta kuten kyselyn.
public struct Aihelista: Decodable, Sendable {
    public static let rakenneversio = 1
    public let versio: Int
    public let aiheet: [Aihe]

    private enum Avain: String, CodingKey { case rakenne = "schema_version", version, topics }
    private struct Kohta: Decodable {
        let id: String, title: String, periods: Set<Vaalikausi>, program_terms: [String], voting_terms: [String]
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Avain.self)
        guard try c.decode(Int.self, forKey: .rakenne) == Self.rakenneversio else {
            throw DecodingError.dataCorruptedError(forKey: .rakenne, in: c, debugDescription: "Tuntematon rakenne")
        }
        versio = try c.decode(Int.self, forKey: .version)
        aiheet = try c.decode([Kohta].self, forKey: .topics).map {
            Aihe(id: $0.id, nimi: $0.title, kaudet: $0.periods, ohjelmahaku: Hakuehto(termit: $0.program_terms, kaikki: false),
                 aanestyshaku: Hakuehto(termit: $0.voting_terms, kaikki: false))
        }
    }

    public static func mukana() throws -> Aihelista {
        guard let url = Bundle.module.url(forResource: "aiheet", withExtension: "json") else { throw KantaVirhe.puuttuu }
        return try JSONDecoder().decode(Aihelista.self, from: Data(contentsOf: url))
    }
}

public struct Ohjelmakohdat: Sendable, Hashable, Identifiable {
    public let ohjelma: Dokumentti
    /// Sanatarkat otteet: ensin ne, joissa osumavirke on muodoltaan tavoite, muuten ohjelman järjestys.
    public let otteet: [[Pala]]
    /// Yhden aihealueen ohjelma, joka näytetään, koska aineistossa ei ole yleistä vaaliohjelmaa.
    public var teemaohjelma = false
    public var id: Int { ohjelma.id }
}

public struct Puolueaani: Sendable, Hashable, Identifiable {
    public let aanestys: Aanestys
    public let aanet: Aanimaarat
    public var id: Int { aanestys.id }
}

/// Virkkeet, joissa hakuehto osuu, ja niiden naapurivirkkeet. Ympäristö on mukana, koska ohjelma voi
/// referoida myös vastustajan kantaa. Teksti on sanatarkka: vain rivinvaihdot ja niiden tavuviivat poistetaan.
enum Otteet {
    /// Osuman ympäriltä näytetään enintään näin monta merkkiä suuntaansa.
    static let ymparilla = 260

    static func etsi(_ teksti: String, ehto: Hakuehto) -> [[Pala]] {
        let otteet = kappaleet(teksti).flatMap { virkkeet -> [(palat: [Pala], tavoite: Bool)] in
            var otteet: [(palat: [Pala], tavoite: Bool)] = []
            var i = 0
            while i < virkkeet.count {
                guard osuu(virkkeet[i], ehto) else { i += 1; continue }
                // Peräkkäiset osumat samaan otteeseen
                var viimeinen = i
                while viimeinen + 1 < virkkeet.count, osuu(virkkeet[viimeinen + 1], ehto) { viimeinen += 1 }
                let ote = virkkeet[max(0, i - 1)...min(virkkeet.count - 1, viimeinen + 1)].joined(separator: " ")
                // Otsikot ja sisällysluettelon rivit eivät ole kannanottoja
                if ote.split(separator: " ").count >= 6, !onSisallysluettelo(ote) {
                    otteet.append((palat(ote, termit: ehto.termit), virkkeet[i...viimeinen].contains(where: onTavoite)))
                }
                i = viimeinen + 1
            }
            return otteet
        }
        return (otteet.filter(\.tavoite) + otteet.filter { !$0.tavoite }).map(\.palat)
    }

    /// "3.1. Otsikko 3.2. Otsikko" tai pisteviiva sivunumeroon.
    static func onSisallysluettelo(_ ote: String) -> Bool {
        ote.contains(".....") || ote.matches(of: /\b\d+\.\d+\.\s/).count >= 2
    }

    /// Onko virke muodoltaan tavoite ("on lisättävä", "tulee", "Puretaan…", "Haluamme…")? Katsoo vain
    /// kieliasua, ei sisältöä eikä puoluetta, ja vaikuttaa vain järjestykseen: mitään ei jätetä pois.
    static func onTavoite(_ virke: String) -> Bool {
        let v = virke.lowercased()
        return v.contains(/\b(pitää|pitäisi|tulee|tulisi|täytyy|haluamme|haluaa|vaadimme|esitämme|kannatamme|tavoitteena|tavoitteenamme|tavoitteemme)\b/)
            || v.contains(/\b(on|ovat|olisi)\b.*(tava|tävä)\b/)
            || v.contains(/^[^a-zåäö]*[a-zåäö]+(taan|tään|daan|dään|mme)\b/)
    }

    private static func osuu(_ virke: String, _ ehto: Hakuehto) -> Bool {
        func loytyy(_ termit: [String]) -> Bool { !Hakusanat.osumat(virke, termit: termit).isEmpty }
        return ehto.kaikki ? ehto.termit.allSatisfy { loytyy([$0]) } : loytyy(ehto.termit)
    }

    /// Kappaleet virkkeinä. Tyhjä rivi ja luettelomerkki katkaisevat, muu rivinvaihto ei:
    /// PDF:ssä rivi vaihtuu kesken virkkeen ja sana voi olla tavutettu.
    static func kappaleet(_ teksti: String) -> [[String]] {
        teksti
            .replacing(/\u{AD}\s*/, with: "")
            .replacing(/([a-zåäö])-[ \t]*\n\s*(?!(?:ja|tai|sekä|eli)\s)([a-zåäö])/) { "\($0.output.1)\($0.output.2)" }
            .replacing(/\n[ \t]*\n|\n\s*(?=[*–—-]\s)|[•●▪■◦Ϥ]/, with: "\u{1}")
            .split(separator: "\u{1}").map { kappale in
                kappale.split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    .replacing(/([.!?])\s(?=[A-ZÅÄÖ”"])/) { "\($0.output.1)\u{1}" }
                    .split(separator: "\u{1}").map(String.init)
            }
    }

    private static func palat(_ ote: String, termit: [String]) -> [Pala] {
        let osumat = Hakusanat.osumat(ote, termit: termit)
        guard let eka = osumat.first?.lowerBound, let vika = osumat.last?.upperBound else { return [] }
        // Pitkä luettelovirke katkaistaan sanarajasta
        var alku = ote.startIndex, loppu = ote.endIndex
        if let raja = ote.index(eka, offsetBy: -ymparilla, limitedBy: alku), raja > alku {
            alku = ote[raja...].firstIndex(of: " ").map { ote.index(after: $0) } ?? raja
        }
        let keskus = ote.distance(from: eka, to: vika) > ymparilla ? eka : vika
        if let raja = ote.index(keskus, offsetBy: ymparilla, limitedBy: loppu), raja < loppu {
            loppu = ote[..<raja].lastIndex(of: " ") ?? raja
        }
        var tulos: [Pala] = alku > ote.startIndex ? [Pala(teksti: "… ", osuma: false)] : []
        var kohta = alku
        for osuma in osumat where osuma.lowerBound >= kohta && osuma.upperBound <= loppu {
            if osuma.lowerBound > kohta { tulos.append(Pala(teksti: String(ote[kohta..<osuma.lowerBound]), osuma: false)) }
            tulos.append(Pala(teksti: String(ote[osuma]), osuma: true))
            kohta = osuma.upperBound
        }
        if kohta < loppu { tulos.append(Pala(teksti: String(ote[kohta..<loppu]), osuma: false)) }
        if loppu < ote.endIndex { tulos.append(Pala(teksti: " …", osuma: false)) }
        return tulos
    }
}
