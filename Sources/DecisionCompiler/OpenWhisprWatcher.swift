import Foundation
import SQLite3

@MainActor
final class OpenWhisprWatcher {
    static var defaultDatabaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/open-whispr/transcriptions.db")
    }

    private let databaseURL: URL
    private var lastSeenID: Int64 = 0
    private var lastFileSignature: String = ""
    private var pollTask: Task<Void, Never>?

    var onNewTranscription: ((String) -> Void)?

    var isAvailable: Bool {
        FileManager.default.fileExists(atPath: databaseURL.path)
    }

    init(databaseURL: URL = defaultDatabaseURL) {
        self.databaseURL = databaseURL
    }

    func start() {
        lastSeenID = queryMaxID()
        lastFileSignature = computeFileSignature()

        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, let self else { break }

                let signature = self.computeFileSignature()
                guard signature != self.lastFileSignature else { continue }
                self.lastFileSignature = signature
                self.checkForNewTranscriptions()
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func checkForNewTranscriptions() {
        guard isAvailable else { return }

        var db: OpaquePointer?
        let openFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databaseURL.path, &db, openFlags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 150)

        let sql = """
        SELECT id, text
        FROM transcriptions
        WHERE id > ?
          AND status = 'completed'
          AND (deleted_at IS NULL OR deleted_at = '')
        ORDER BY id ASC
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return
        }
        defer { sqlite3_finalize(stmt) }

        sqlite3_bind_int64(stmt, 1, lastSeenID)

        var newestID = lastSeenID
        var newestText: String?

        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowID = sqlite3_column_int64(stmt, 0)
            newestID = max(newestID, rowID)
            if let cString = sqlite3_column_text(stmt, 1) {
                let text = String(cString: cString).trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    newestText = text
                }
            }
        }

        if newestID > lastSeenID {
            lastSeenID = newestID
        }

        if let newestText {
            onNewTranscription?(newestText)
        }
    }

    private func queryMaxID() -> Int64 {
        guard isAvailable else { return 0 }

        var db: OpaquePointer?
        let openFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databaseURL.path, &db, openFlags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return 0
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 150)

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(id), 0) FROM transcriptions", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return 0
        }
        defer { sqlite3_finalize(stmt) }

        if sqlite3_step(stmt) == SQLITE_ROW {
            return sqlite3_column_int64(stmt, 0)
        }
        return 0
    }

    private func computeFileSignature() -> String {
        let fm = FileManager.default
        let paths = [databaseURL.path, databaseURL.path + "-wal"]
        return paths.map { path in
            guard let attrs = try? fm.attributesOfItem(atPath: path) else {
                return "missing"
            }
            let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            return "\(size):\(mtime)"
        }.joined(separator: "|")
    }
}
