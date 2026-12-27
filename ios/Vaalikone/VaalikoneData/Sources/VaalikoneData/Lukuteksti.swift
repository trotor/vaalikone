import Foundation

public struct Kappale: Sendable, Hashable, Identifiable {
    public let id: Int
    public let teksti: String
    public let osuu: Bool
}

/// Dokumentin teksti kappaleina laiskaa listaa varten (pisimmissä on yli 500 000 merkkiä).
/// Vain välejä ja rivinvaihtoja muutetaan; sanat ja PDF:n tavuviivat jäävät ennalleen.
public struct Lukuteksti: Sendable {
    public let kappaleet: [Kappale]
    /// Kappaleet, joissa on osuma.
    public let osumat: [Int]
    /// Paikka `osumat`-listassa, josta lukeminen alkaa: ensimmäinen kappale, jossa on eniten eri hakusanoja.
    public let alku: Int

    static let pisin = 900

    public init(_ teksti: String, termit: [String]) {
        var kappaleet: [Kappale] = []
        var osumat: [Int] = []
        var paras = (paikka: 0, sanoja: 0)
        for osa in Self.kappaleiksi(teksti) {
            let kohdat = Hakusanat.osumat(osa, termit: termit)
            if !kohdat.isEmpty {
                let sanat = kohdat.map { osa[$0].lowercased() }
                let eri = termit.filter { t in sanat.contains { $0.hasPrefix(t) } }.count
                if eri > paras.sanoja { paras = (osumat.count, eri) }
                osumat.append(kappaleet.count)
            }
            kappaleet.append(Kappale(id: kappaleet.count, teksti: osa, osuu: !kohdat.isEmpty))
        }
        self.kappaleet = kappaleet
        self.osumat = osumat
        alku = paras.paikka
    }

    static func kappaleiksi(_ teksti: String) -> [String] {
        var tulos: [String] = []
        var nykyinen = ""
        func paata() {
            if !nykyinen.isEmpty { tulos += jaa(nykyinen) }
            nykyinen = ""
        }
        for rivi in teksti.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let siisti = rivi.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard let eka = siisti.first else { paata(); continue }
            // PDF:n rivitys katkeaa kesken virkkeen: pienellä alkava rivi jatkaa edellistä
            if !nykyinen.isEmpty, eka.isLowercase {
                nykyinen += " " + siisti
            } else {
                paata()
                nykyinen = siisti
            }
        }
        paata()
        return tulos
    }

    /// Pitkä kappale virkkeiden rajoilta osiin, jotta osumaan voi vierittää.
    private static func jaa(_ teksti: String) -> [String] {
        guard teksti.count > pisin else { return [teksti] }
        var tulos: [String] = []
        var osa = ""
        var pituus = 0
        for sana in teksti.split(separator: " ") {
            if pituus > pisin / 2, let loppu = osa.last, ".!?".contains(loppu), sana.first?.isUppercase == true {
                tulos.append(osa)
                osa = ""
                pituus = 0
            }
            osa += osa.isEmpty ? String(sana) : " " + sana
            pituus += sana.count + 1
        }
        if !osa.isEmpty { tulos.append(osa) }
        return tulos
    }
}
