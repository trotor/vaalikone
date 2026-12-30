import CryptoKit
import Foundation
import Testing
@testable import VaalikoneData

/// Samat laskelmat samoina riveinä kuin Androidin Vertailuajo.kt. Tiedostojen pitää olla samat:
/// VAALIKONE_KANTA=/polku/vaalikone-app.db VAALIKONE_VERTAILU=/polku/ios.txt swift test --filter Vertailuajo
@Suite(.enabled(if: ProcessInfo.processInfo.environment["VAALIKONE_VERTAILU"] != nil))
struct VertailuajoTests {
    @Test func kirjoita() async throws {
        let ymparisto = ProcessInfo.processInfo.environment
        let kanta = try Kanta(url: URL(filePath: try #require(ymparisto["VAALIKONE_KANTA"])))
        var r: [String] = []
        for aihe in try Aihelista.mukana().aiheet {
            for kausi in Vaalikausi.allCases {
                for puolue in ["KD", "KESK", "KOK", "LIIK", "PS", "RKP", "SDP", "VAS", "VIHR"] {
                    for muut in [false, true] {
                        for o in try await kanta.lupaukset(puolue, ehto: aihe.ohjelmahaku, kausi: kausi, muutOhjelmat: muut) {
                            r.append("L|\(aihe.id)|\(kausi)|\(puolue)|\(muut)|\(o.ohjelma.id)|\(o.teemaohjelma)|\(o.otteet.count)")
                            r += o.otteet.map { "O|\(palat($0))" }
                        }
                    }
                    for a in try await kanta.aiheenAanestykset(puolue, ehto: aihe.aanestyshaku, kausi: kausi) {
                        r.append("A|\(aihe.id)|\(kausi)|\(puolue)|\(a.id)|\(a.aanet.jaa)|\(a.aanet.ei)|\(a.aanestys.onLopullinen)")
                    }
                }
            }
        }
        for k in ["ydinvoima", "perintövero", "ilmastolaki", "lapsilisä", "mitä mieltä ollaan koulutuksesta ja työllisyydestä",
                  "tuulivoimalle", "EU", "HE 113/2025", "sosiaali- ja terveyspalvelut", "🙂", ""] {
            let haku = try await kanta.hae(k)
            r.append("H|\(k)|\(haku.ehto?.kuvaus ?? "-")|\(haku.sivu.yhteensa)")
            for t in haku.sivu.tulokset {
                r.append("HT|\(t.id)|\(t.dokumentti.lahde?.absoluteString ?? "-")|\(palat(t.kohta))")
                let teksti = try await kanta.teksti(dokumentti: t.id).precomposedStringWithCanonicalMapping
                let luku = Lukuteksti(teksti, termit: haku.ehto?.termit ?? [])
                r.append("K|\(luku.kappaleet.count)|\(luku.osumat.map(String.init).joined(separator: ","))|\(luku.alku)|\(tiiviste(luku.kappaleet.map(\.teksti).joined(separator: "\n")))")
            }
            let vertailu = try await kanta.vertaa(k, puolueet: ["SDP", "KOK", "VIHR"])
            r.append("V|\(vertailu.ehto?.kuvaus ?? "-")|" + vertailu.sivut.map { "\($0.puolue) \($0.sivu.yhteensa) \($0.sivu.tulokset.map(\.id))" }.joined(separator: ", "))
            if let ehto = try await kanta.aiheenEhto(k) {
                r.append("Y|" + (try await kanta.aiheVuosittain(ehto)).map { "\($0.vuosi) \($0.osuus.osumat)/\($0.osuus.kaikki)" }.joined(separator: ", "))
                r.append("P|" + (try await kanta.aihePuolueittain(ehto, vuosi: 2024)).map { "\($0.puolue) \($0.osuus.osumat)/\($0.osuus.kaikki)" }.joined(separator: ", "))
            }
            r.append("KU|\(try await kanta.aanestyshaunKuvaus(k) ?? "-")")
            for kausi in Kausi.allCases {
                for budjetti in [true, false] {
                    let rajaus = Aanestysrajaus(kausi: kausi, kysely: k, budjetti: budjetti)
                    let parit = try await kanta.puolueparit(rajaus)
                    r.append("PA|" + parit.map { "\($0.id) \($0.samaa.osumat)/\($0.samaa.kaikki)" }.joined(separator: ", "))
                    if let p = parit.last {
                        let e = try await kanta.erimielisyydet(p.a, p.b, rajaus: rajaus)
                        r.append("E|\(e.yhteensa)|" + e.tulokset.map { "\($0.id):\($0.a.jaa)-\($0.b.ei)" }.joined(separator: ","))
                    }
                    let h = try await kanta.hajonnat(rajaus)
                    r.append("HA|\(h.yhteensa)|" + h.tulokset.map { "\($0.aanestys.id):\($0.puolue)" }.joined(separator: ","))
                    for puoli in Puoli.allCases {
                        let s = try await kanta.rintamat(rajaus, puoli: puoli)
                        r.append("R|\(s.yhteensa)|" + s.tulokset.map { "\($0.id):\($0.jaa.joined(separator: "+"))/\($0.ei.joined(separator: "+")):\($0.hallitus.jaa):\($0.oppositio.ei)" }.joined(separator: ","))
                    }
                    for a in try await kanta.aanestykset(rajaus).tulokset {
                        r.append("Ä|\(a.id)|\(a.paiva)|\(a.istuntonumero)|\(a.lahde?.absoluteString ?? "-")|\(a.vaihtoehdot?.jaa ?? "-")|\(a.vaihtoehdot?.ei ?? "-")|\(a.asia.replacingOccurrences(of: "\n", with: "/"))")
                    }
                }
            }
        }
        for kysely in Kyselylahde.mukanaTulevat().sorted(by: { $0.id < $1.id }) {
            for jako in 2...5 {
                let vastaukset = Dictionary(uniqueKeysWithValues: kysely.kohdat.enumerated().map { ($1.id, $0 % jako == 0 ? Vastaus.eri : .samaa) })
                guard let tulokset = Kysely.tulokset(kysely.kohdat, vastaukset) else { continue }
                r.append("T|\(kysely.id)|\(jako)|" + tulokset.map { "\($0.puolue) \(Int(($0.osuus * 1_000_000).rounded())) \($0.vaitteita)" }.joined(separator: ", ")
                    + "|\(Kysely.lahimmat(tulokset).count)")
            }
        }
        try (r.joined(separator: "\n") + "\n").write(toFile: ymparisto["VAALIKONE_VERTAILU"]!, atomically: true, encoding: .utf8)
    }

    private func palat(_ palat: [Pala]) -> String {
        palat.map { $0.osuma ? "[\($0.teksti)]" : $0.teksti }.joined().precomposedStringWithCanonicalMapping
    }

    private func tiiviste(_ teksti: String) -> String {
        SHA256.hash(data: Data(teksti.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
