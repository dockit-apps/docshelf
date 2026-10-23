import Foundation
import SQLite3

/// A single searchable symbol / page from a docset's `docSet.dsidx`.
struct IndexEntry: Sendable {
    let name: String
    let type: String
    let path: String
    /// Lowercased UTF-8 bytes of `name`, precomputed for fast matching.
    let key: [UInt8]
}

enum DocsetIndex {
    /// Reads every entry from a docset index. Handles both the plain `searchIndex`
    /// table and the Core Data layout (`ZTOKEN` …) used by Apple-style docsets.
    static func loadEntries(from dbURL: URL) -> [IndexEntry] {
        var db: OpaquePointer?
        guard sqlite3_open_v2(dbURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }

        if tableExists("searchIndex", db), let rows = query(db, "SELECT name, type, path FROM searchIndex"), !rows.isEmpty {
            return rows
        }
        if tableExists("ZTOKEN", db) {
            let sql = """
            SELECT t.ZTOKENNAME, ty.ZTYPENAME,
                   f.ZPATH || CASE WHEN m.ZANCHOR IS NOT NULL AND m.ZANCHOR != '' THEN '#' || m.ZANCHOR ELSE '' END
            FROM ZTOKEN t
            JOIN ZTOKENTYPE ty ON t.ZTOKENTYPE = ty.Z_PK
            JOIN ZTOKENMETAINFORMATION m ON t.ZMETAINFORMATION = m.Z_PK
            JOIN ZFILEPATH f ON m.ZFILE = f.Z_PK
            """
            return query(db, sql) ?? []
        }
        return []
    }

    private static func tableExists(_ name: String, _ db: OpaquePointer?) -> Bool {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT 1 FROM sqlite_master WHERE (type='table' OR type='view') AND name=?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, name, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private static func query(_ db: OpaquePointer?, _ sql: String) -> [IndexEntry]? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        var rows: [IndexEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let n = sqlite3_column_text(stmt, 0), let p = sqlite3_column_text(stmt, 2) else { continue }
            let name = String(cString: n)
            let type = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? "Entry"
            rows.append(IndexEntry(name: name, type: type, path: String(cString: p), key: Array(name.lowercased().utf8)))
        }
        return rows
    }
}
