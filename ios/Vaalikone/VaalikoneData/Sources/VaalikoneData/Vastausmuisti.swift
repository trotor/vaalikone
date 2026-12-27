import Foundation

/// Vastaukset kaikkiin kyselyihin. Sama väite käyttää samaa vastausta, mutta jokaisella kyselyllä
/// on oma tieto siitä, mitkä väitteet siinä on käyty läpi.
public struct Vastausmuisti: Codable, Sendable, Equatable {
    /// Väitteen id -> vastaus.
    public private(set) var vastaukset: [String: Vastaus] = [:]
    /// Kyselyn id -> läpikäytyjen väitteiden id:t.
    private var kayty: [String: Set<String>] = [:]

    public init() {}

    public var onTyhja: Bool { vastaukset.isEmpty && kayty.isEmpty }

    public mutating func vastaa(_ vastaus: Vastaus, _ kohta: Kyselykohta, _ kysely: Puoluekysely) {
        vastaukset[kohta.id] = vastaus
        kayty[kysely.id, default: []].insert(kohta.id)
    }

    public func kaytyja(_ kysely: Puoluekysely) -> Int {
        let omat = kayty[kysely.id] ?? []
        return kysely.kohdat.count { omat.contains($0.id) }
    }

    /// Ensimmäinen väite, jota kyselyssä ei ole käyty läpi, tai väitteiden määrä, kun kaikki on käyty.
    public func seuraava(_ kysely: Puoluekysely) -> Int {
        let omat = kayty[kysely.id] ?? []
        return kysely.kohdat.firstIndex { !omat.contains($0.id) } ?? kysely.kohdat.count
    }

    /// Vastattiinko väitteeseen jo toisessa kyselyssä, ennen kuin se tuli vastaan tässä.
    public func tuliMuualta(_ kohta: Kyselykohta, _ kysely: Puoluekysely) -> Bool {
        (vastaukset[kohta.id] ?? .ohitettu) != .ohitettu && kayty[kysely.id]?.contains(kohta.id) != true
    }

    /// Kysely alkaa alusta. Vastaus säilyy, jos väite on käyty läpi myös toisessa kyselyssä.
    public mutating func aloitaAlusta(_ kysely: Puoluekysely) {
        let omat = kayty.removeValue(forKey: kysely.id) ?? []
        for id in omat where !kayty.values.contains(where: { $0.contains(id) }) {
            vastaukset[id] = nil
        }
    }
}

/// Vastaukset tiedostossa puhelimessa. Ne ovat poliittisia mielipiteitä, joten tiedosto on salattu,
/// kun puhelin on lukossa, eikä se mene iCloud- tai tietokonevarmuuskopioon.
public struct Vastausvarasto: Sendable {
    private let kansio: URL
    private var tiedosto: URL { kansio.appending(path: "vastaukset.json") }

    public init(kansio: URL = .applicationSupportDirectory.appending(path: "Vastaukset")) {
        self.kansio = kansio
    }

    /// Tyhjä, jos tiedostoa ei ole tai sitä ei voi tulkita.
    public func lue() -> Vastausmuisti {
        guard let data = try? Data(contentsOf: tiedosto),
              let muisti = try? JSONDecoder().decode(Vastausmuisti.self, from: data) else { return Vastausmuisti() }
        return muisti
    }

    public func tallenna(_ muisti: Vastausmuisti) throws {
        if muisti.onTyhja {
            if FileManager.default.fileExists(atPath: tiedosto.path) { try FileManager.default.removeItem(at: tiedosto) }
            return
        }
        try FileManager.default.createDirectory(at: kansio, withIntermediateDirectories: true)
        // Kansion merkintä koskee sisältöä: tiedoston oma merkintä katoaisi, kun tiedosto korvataan
        var kohde = kansio
        var arvot = URLResourceValues()
        arvot.isExcludedFromBackup = true
        try kohde.setResourceValues(arvot)
        #if os(iOS)
        let tapa: Data.WritingOptions = [.atomic, .completeFileProtection]
        #else
        let tapa: Data.WritingOptions = .atomic
        #endif
        try JSONEncoder().encode(muisti).write(to: tiedosto, options: tapa)
    }
}
