import Foundation

public struct Aineistotiedot: Sendable, Equatable {
    /// Viimeisen aineistossa olevan äänestyksen päivä, esim. 4.12.2026.
    public let viimeisinAanestys: String
    public let luotu: String
    public let dokumentteja: Int
    public let aanestyksia: Int
}

public struct Puolue: Sendable, Hashable, Identifiable {
    public let lyhenne: String
    public let nimi: String
    public let sivusto: URL?
    public let dokumentteja: Int
    public var id: String { lyhenne }
}

public enum Dokumenttityyppi: String, Sendable, CaseIterable, Identifiable {
    case vaaliohjelma, puolueohjelma, varjobudjetti, hallitusohjelma
    case kuntavaaliohjelma, eurovaaliohjelma, puheenvuoro

    public var id: String { rawValue }

    public var nimi: String {
        switch self {
        case .vaaliohjelma: "Eduskuntavaaliohjelma"
        case .puolueohjelma: "Puolueohjelma"
        case .varjobudjetti: "Vaihtoehtobudjetti"
        case .hallitusohjelma: "Hallitusohjelma"
        case .kuntavaaliohjelma: "Kuntavaaliohjelma"
        case .eurovaaliohjelma: "Eurovaaliohjelma"
        case .puheenvuoro: "Ryhmäpuheenvuoro"
        }
    }

    public static let ohjelmat = Set(allCases).subtracting([.puheenvuoro])
}

public struct Dokumentti: Sendable, Hashable, Identifiable {
    public let id: Int
    public let otsikko: String
    /// nil: dokumentti ei ole yhden puolueen (hallitusohjelmat, muutama puheenvuoro).
    public let puolue: String?
    /// Kannan tyyppi sellaisenaan, jotta uusi tyyppi ei pudota dokumenttia pois.
    public let tyyppi: String
    public let vuosi: Int?
    public let julkaistu: String?
    public let lahde: URL?

    public var tyypinNimi: String { Dokumenttityyppi(rawValue: tyyppi)?.nimi ?? tyyppi }
}

/// Tekstin osa; osuma = hakusanaan osunut sana.
public struct Pala: Sendable, Hashable {
    public let teksti: String
    public let osuma: Bool
}

public struct Hakutulos: Sendable, Hashable, Identifiable {
    public let dokumentti: Dokumentti
    public let kohta: [Pala]
    public var id: Int { dokumentti.id }
}

public struct Tulossivu<T: Sendable>: Sendable {
    public let yhteensa: Int
    public let tulokset: [T]
    public init(yhteensa: Int, tulokset: [T]) {
        self.yhteensa = yhteensa
        self.tulokset = tulokset
    }
}

/// Dokumenttihaun tulos ja se ehto, jolla osumat löytyivät (nil = haettavia sanoja ei ollut).
public struct Dokumenttihaku: Sendable {
    public let ehto: Hakuehto?
    public let sivu: Tulossivu<Hakutulos>
}

public struct Vertailu: Sendable {
    public let ehto: Hakuehto?
    /// Samassa järjestyksessä kuin pyydetyt puolueet.
    public let sivut: [(puolue: String, sivu: Tulossivu<Hakutulos>)]
}

public struct Hakurajaus: Sendable, Hashable {
    public var puolue: String?
    /// Tyhjä = kaikki tyypit.
    public var tyypit: Set<Dokumenttityyppi>
    public var vuosi: Int?
    public init(puolue: String? = nil, tyypit: Set<Dokumenttityyppi> = [], vuosi: Int? = nil) {
        self.puolue = puolue
        self.tyypit = tyypit
        self.vuosi = vuosi
    }
}

public struct Aanimaarat: Decodable, Sendable, Hashable {
    public let jaa: Int
    public let ei: Int
    public let tyhja: Int
    public let poissa: Int
    public init(jaa: Int, ei: Int, tyhja: Int, poissa: Int) {
        self.jaa = jaa
        self.ei = ei
        self.tyhja = tyhja
        self.poissa = poissa
    }
}

public struct Aanestys: Sendable, Hashable, Identifiable {
    public let id: Int
    public let tunnus: String
    public let aika: String?
    public let otsikko: String
    public let asia: String
    public let vaihe: String?
    public let asiakirja: String?
    public let tulos: Aanimaarat
    /// false: eduskunnan tulossivu avaisi saman asian toisen äänestyksen.
    public let onTulossivu: Bool

    public var paiva: String { Paivays.suomeksi(aika) ?? "Päivä puuttuu" }

    /// Tämän äänestyksen tulossivu eduskunnan sivustolla.
    public var lahde: URL? { onTulossivu ? Self.lahde(tunnus: tunnus) : nil }

    /// Numero, jolla äänestys löytyy eduskunnan sivuilta: numero/istunto/vuosi.
    public var istuntonumero: String { tunnus.split(separator: "-").reversed().joined(separator: "/") }

    /// Äänestettiin koko esityksen hyväksymisestä tai hylkäämisestä.
    public var onLopullinen: Bool {
        let otsikko = otsikko.lowercased()
        return otsikko.contains("hylkäämi") && !otsikko.contains("lausumaehdotu")
    }

    /// Tunnus on vuosi-istunto-numero. Osoitemalli on eduskunnan linkitysohjeesta (27.12.2026):
    /// /aanestystulos/numero/istunto/vuosi.
    static func lahde(tunnus: String) -> URL? {
        guard let osat = tunnus.wholeMatch(of: /(\d{4})-(\d+)-(\d+)/) else { return nil }
        return URL(string: "https://www.eduskunta.fi/aanestystulos/\(osat.3)/\(osat.2)/\(osat.1)")
    }

    /// Mitä jaa ja ei tarkoittavat, jos otsikko kertoo sen muodossa "X JAA / Y EI".
    public var vaihtoehdot: (jaa: String, ei: String)? {
        guard otsikko.hasSuffix(" EI"),
              let vali = otsikko.range(of: #"\s+JAA\s*/\s*"#, options: .regularExpression)
        else { return nil }
        let jaa = String(otsikko[..<vali.lowerBound])
        let ei = String(otsikko[vali.upperBound...].dropLast(3))
        return jaa.isEmpty || ei.isEmpty ? nil : (jaa, ei)
    }
}

public struct Ryhmatulos: Sendable, Hashable, Identifiable {
    public let koodi: String
    public let nimi: String
    public let puolue: String?
    public let aanet: Aanimaarat
    public var id: String { koodi }
}

/// Aikaväli on puoliavoin: alku mukana, loppu ei.
public enum Kausi: String, Sendable, CaseIterable, Identifiable {
    case nykyinen, edellinen, kaikki

    public var id: String { rawValue }

    public var nimi: String {
        switch self {
        case .nykyinen: "20.6.2023 alkaen"
        case .edellinen: "Vaalikausi 2019–2023"
        case .kaikki: "Koko aineisto"
        }
    }

    var alku: String { self == .nykyinen ? "2023-06-20" : "0000" }
    var loppu: String { self == .edellinen ? "2023-04-05" : "9999" }
}

public struct Aanestysrajaus: Sendable, Hashable {
    public var kausi: Kausi
    public var kysely: String
    public var budjetti: Bool
    public init(kausi: Kausi = .nykyinen, kysely: String = "", budjetti: Bool = true) {
        self.kausi = kausi
        self.kysely = kysely
        self.budjetti = budjetti
    }
}

/// Osuus kokonaisuudesta; molemmat luvut kulkevat mukana, jotta ne voidaan näyttää.
public struct Osuus: Sendable, Hashable {
    public let osumat: Int
    public let kaikki: Int
    public init(osumat: Int, kaikki: Int) {
        self.osumat = osumat
        self.kaikki = kaikki
    }
    public var arvo: Double { kaikki == 0 ? 0 : Double(osumat) / Double(kaikki) }
}

public struct Vuosiosuus: Sendable, Hashable, Identifiable {
    public let vuosi: Int
    public let osuus: Osuus
    public var id: Int { vuosi }
}

public struct Puolueosuus: Sendable, Hashable, Identifiable {
    public let puolue: String
    public let osuus: Osuus
    public var id: String { puolue }
}

public struct Puoluepari: Sendable, Hashable, Identifiable {
    public let a: String
    public let b: String
    /// osumat = samaa mieltä, kaikki = vertailukelpoiset äänestykset.
    public let samaa: Osuus
    public var id: String { a + "–" + b }
    public var eri: Int { samaa.kaikki - samaa.osumat }
}

public struct Erimielisyys: Sendable, Hashable, Identifiable {
    public let aanestys: Aanestys
    public let a: Aanimaarat
    public let b: Aanimaarat
    public var id: Int { aanestys.id }
}

public struct Hajonta: Sendable, Hashable, Identifiable {
    public let aanestys: Aanestys
    public let puolue: String
    public let aanet: Aanimaarat
    public var id: String { "\(aanestys.id)-\(puolue)" }
    /// Ryhmän vähemmistöön jääneiden äänten määrä.
    public var vahemmisto: Int { min(aanet.jaa, aanet.ei) }
}

public enum Puoli: String, Sendable, CaseIterable, Identifiable {
    case hallitus, oppositio
    public var id: String { rawValue }
    public var nimi: String { self == .hallitus ? "Hallitus" : "Oppositio" }
}

/// Äänestys, jossa saman puolen ryhmien enemmistöt olivat vastakkain.
public struct Rintama: Sendable, Hashable, Identifiable {
    public let aanestys: Aanestys
    public let hallitus: Aanimaarat
    public let oppositio: Aanimaarat
    /// Valitun puolen puolueet ryhmän enemmistön mukaan.
    public let jaa: [String]
    public let ei: [String]
    public var id: Int { aanestys.id }
}

public enum Paivays {
    /// "2026-12-04 13:16:40.227000" → "4.12.2026". Ei aikavyöhykemuunnosta: kannan aika on Suomen aikaa.
    public static func suomeksi(_ iso: String?) -> String? {
        guard let osat = iso?.prefix(10).split(separator: "-"), osat.count == 3,
              let v = Int(osat[0]), let k = Int(osat[1]), let p = Int(osat[2]) else { return nil }
        return "\(p).\(k).\(v)"
    }
}
