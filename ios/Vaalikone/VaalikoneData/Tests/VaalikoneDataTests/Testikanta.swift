import Foundation
import SQLite3
@testable import VaalikoneData

/// Pieni keksitty kanta. Rakenne luetaan viejän lähdekoodista (`export/app_db.py`), joten
/// testit huomaavat, jos kannan taulut muuttuvat eivätkä sovelluksen kyselyt enää sovi niihin.
enum Testikanta {
    static let puheet: [(puolue: String?, vuosi: Int, teksti: String)] = [
        ("AAA", 2024, "Ydinvoimaa tarvitaan. Sää on kaunis."),
        ("AAA", 2024, "Verotus kevenee."),
        ("BBB", 2024, "Koulutus on tärkeää."),
        ("BBB", 2025, "Ydinvoimalan lupa ja verotus."),
        (nil, 2025, "Ydinvoima ilman puoluetta."),
        ("AAA", 2025, "Verotuksesta ja koulutuksesta."),
        ("AAA", 2025, "Eläkkeet."),
    ]

    static func luo(versio: String = "2", lisaa: String = "") throws -> URL {
        let juuri = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../../../../src/vaalikone/export/app_db.py").standardizedFileURL
        let viejä = try String(contentsOf: juuri, encoding: .utf8)
        guard let alku = viejä.range(of: "SCHEMA = \"\"\""),
              let loppu = viejä.range(of: "\"\"\"", range: alku.upperBound..<viejä.endIndex)
        else { throw KantaVirhe.sqlite("SCHEMA puuttuu tiedostosta app_db.py") }

        var sql = String(viejä[alku.upperBound..<loppu.lowerBound])
        sql += """
            INSERT INTO meta VALUES ('schema_version', '\(versio)'),
                ('created_at', '2026-12-27T05:41:20+00:00'), ('latest_voting', '2026-12-04 13:16:40.227000');
            INSERT INTO parties VALUES ('AAA', 'A-puolue', 'https://example.org'), ('BBB', 'B-puolue', NULL),
                ('CCC', 'C-puolue', '');
            INSERT INTO documents (title, party, type, year, language, url, body) VALUES
                ('Energiaohjelma', 'AAA', 'puolueohjelma', 2023, 'fi', 'https://example.org/PUH 1/2',
                 'Alku.' || char(10) || 'Rakennetaan lisää ydinvoimaa' || char(10) || 'ja tuulivoimaa.'),
                ('Hallitusohjelma', NULL, 'hallitusohjelma', NULL, 'fi', NULL, 'Verotusta uudistetaan.');
            """
        for p in puheet {
            let puolue = p.puolue.map { "'\($0)'" } ?? "NULL"
            sql += "INSERT INTO documents (title, party, type, year, language, body) VALUES "
                + "('Ryhmäpuheenvuoro', \(puolue), 'puheenvuoro', \(p.vuosi), 'fi', '\(p.teksti)');"
        }
        // id, aika, vaihe, asia, ryhmien (jaa, ei): AAA, BBB, CCC
        let aanestykset: [(Int, String, String, String, [(Int, Int)])] = [
            (1, "2022-05-01 10:00:00", "Toinen käsittely", "Verolaki", [(10, 0), (0, 10), (5, 0)]),
            (2, "2023-06-20 00:00:01", "Toinen käsittely", "Verolaki", [(10, 0), (8, 2), (0, 5)]),
            (3, "2024-02-01 10:00:00", "Toinen käsittely", "Koululaki", [(6, 4), (0, 10), (2, 2)]),
            (4, "2024-03-01 10:00:00", "Budjetin alikohta", "Pääluokka 29", [(10, 0), (0, 0), (0, 5)]),
            (5, "2025-03-01 10:00:00", "Toinen käsittely", "Verolaki | Toinen verolaki", [(1, 9), (0, 10), (4, 1)]),
        ]
        for (id, aika, vaihe, asia, ryhmat) in aanestykset {
            sql += "INSERT INTO votings VALUES (\(id), 't\(id)', '\(aika)', 'Mietintö JAA / Ehdotus EI', "
                + "'\(asia)', '\(vaihe)', 'HE \(id)/2024 vp', \(ryhmat.map(\.0).reduce(0, +)), "
                + "\(ryhmat.map(\.1).reduce(0, +)), 0, 0, 1);"
            for (puolue, r) in zip(["AAA", "BBB", "CCC"], ryhmat) {
                sql += "INSERT INTO voting_groups VALUES (\(id), '\(puolue.lowercased())', NULL, '\(puolue)', "
                    + "\(r.0), \(r.1), 1, 2);"
            }
        }
        // Puolueeton yhden edustajan ryhmä ei saa näkyä puoluevertailuissa
        sql += """
            INSERT INTO government_parties VALUES ('2019-06-07', '2023-06-20', 'AAA'), ('2019-06-07', '2023-06-20', 'BBB'),
                ('2023-06-20', '9999', 'AAA'), ('2023-06-20', '9999', 'CCC');
            INSERT INTO voting_groups VALUES (5, 'zz', 'Ryhmä Z', NULL, 1, 1, 0, 0);
            \(lisaa)
            INSERT INTO documents_fts(documents_fts) VALUES ('rebuild');
            INSERT INTO votings_fts(votings_fts) VALUES ('rebuild');
            """

        let url = FileManager.default.temporaryDirectory.appending(path: "testi ä \(UUID().uuidString).db")
        var db: OpaquePointer?
        sqlite3_open(url.path, &db)
        defer { sqlite3_close(db) }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw KantaVirhe.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        return url
    }

    static func avaa() throws -> Kanta { try Kanta(url: luo()) }
}
