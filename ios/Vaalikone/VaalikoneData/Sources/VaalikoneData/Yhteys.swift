import Foundation
import SQLite3

public enum KantaVirhe: LocalizedError, Equatable {
    case puuttuu
    case vaaraVersio(String)
    case sqlite(String)
    case aanestysPuuttuu(String)

    public var errorDescription: String? {
        switch self {
        case .puuttuu: "Aineistoa ei ole tässä sovelluspaketissa. Ohje on tiedostossa ios/Vaalikone/README.md."
        case .vaaraVersio(let v): "Aineiston rakenne (versio \(v)) ei sovi tähän sovellukseen."
        case .aanestysPuuttuu(let tunnus): "Kyselyn äänestystä \(tunnus) ei ole aineistossa."
        case .sqlite(let viesti): "Aineiston lukeminen epäonnistui: \(viesti)"
        }
    }
}

enum Arvo {
    case teksti(String)
    case luku(Int)
}

/// Ohut kääre järjestelmän SQLitelle. Käytetään vain Kanta-aktorin sisältä.
final class Yhteys: @unchecked Sendable {
    private var db: OpaquePointer?

    init(vainLuku url: URL) throws {
        // immutable: paketin tiedosto ei muutu, joten lukkoja ja -wal-tiedostoa ei tarvita
        let osoite = url.absoluteString + "?immutable=1"
        let tila = sqlite3_open_v2(osoite, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard tila == SQLITE_OK else {
            let viesti = virheviesti
            sqlite3_close_v2(db)
            db = nil
            throw KantaVirhe.sqlite(viesti)
        }
    }

    deinit { sqlite3_close_v2(db) }

    private var virheviesti: String { sqlite3_errmsg(db).map { String(cString: $0) } ?? "tuntematon virhe" }

    func rivit<T>(_ sql: String, _ arvot: [Arvo] = [], _ lue: (Rivi) -> T) throws -> [T] {
        var lause: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &lause, nil) == SQLITE_OK else {
            throw KantaVirhe.sqlite(virheviesti)
        }
        defer { sqlite3_finalize(lause) }
        let kopioi = unsafeBitCast(-1, to: sqlite3_destructor_type.self) // SQLITE_TRANSIENT
        for (i, arvo) in arvot.enumerated() {
            let tila = switch arvo {
            case .teksti(let s): sqlite3_bind_text(lause, Int32(i + 1), s, -1, kopioi)
            case .luku(let n): sqlite3_bind_int64(lause, Int32(i + 1), Int64(n))
            }
            guard tila == SQLITE_OK else { throw KantaVirhe.sqlite(virheviesti) }
        }
        var tulos: [T] = []
        while true {
            switch sqlite3_step(lause) {
            case SQLITE_ROW: tulos.append(lue(Rivi(lause: lause)))
            case SQLITE_DONE: return tulos
            default: throw KantaVirhe.sqlite(virheviesti)
            }
        }
    }

    func luku(_ sql: String, _ arvot: [Arvo] = []) throws -> Int {
        try rivit(sql, arvot) { $0.luku(0) ?? 0 }.first ?? 0
    }
}

struct Rivi {
    fileprivate let lause: OpaquePointer?

    func teksti(_ i: Int32) -> String? {
        sqlite3_column_text(lause, i).map { String(cString: $0) }
    }

    func luku(_ i: Int32) -> Int? {
        sqlite3_column_type(lause, i) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(lause, i))
    }
}
