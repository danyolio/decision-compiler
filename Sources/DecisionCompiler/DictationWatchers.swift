import ApplicationServices
import Foundation
import SQLite3

// MARK: - Accessibility Selected-Text Intercept (⌥Space on highlighted text in any app)

enum FocusedTextCapture {
    @MainActor
    static func captureSelectedTextFromFrontmostApp() -> String? {
        guard OverlayPanelController.isAccessibilityTrusted(prompt: false) else {
            return nil
        }

        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        ) == .success,
              let focusedElement = focusedRef,
              CFGetTypeID(focusedElement) == AXUIElementGetTypeID() else {
            return nil
        }

        let axElement = unsafeDowncast(focusedElement, to: AXUIElement.self)

        var selectedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            axElement,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        ) == .success,
              let selectedString = selectedRef as? String else {
            return nil
        }

        let trimmed = selectedString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 2000 else {
            return nil
        }
        return trimmed
    }
}

// MARK: - Superwhisper Native Watcher

@MainActor
final class SuperwhisperWatcher {
    static var defaultRecordingsDirectories: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("superwhisper/recordings", isDirectory: true),
            home.appendingPathComponent("Documents/superwhisper/recordings", isDirectory: true)
        ]
    }

    private let recordingsDirectories: [URL]
    private var seenFolders: Set<String> = []
    private var pollTask: Task<Void, Never>?

    var onNewTranscription: ((String) -> Void)?

    var isAvailable: Bool {
        !existingDirectories.isEmpty
    }

    private var existingDirectories: [URL] {
        let fm = FileManager.default
        return recordingsDirectories.filter { dir in
            var isDir: ObjCBool = false
            return fm.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue
        }
    }

    init(recordingsDirectories: [URL] = defaultRecordingsDirectories) {
        self.recordingsDirectories = recordingsDirectories
    }

    convenience init(recordingsDirectory: URL) {
        self.init(recordingsDirectories: [recordingsDirectory])
    }

    func start() {
        seedExistingFolders()

        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { break }
                self.checkForNewTranscriptions()
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func checkForNewTranscriptions() {
        let fm = FileManager.default
        var candidates: [(folderKey: String, text: String, modifiedAt: Date)] = []

        for dir in existingDirectories {
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                guard values?.isDirectory == true else { continue }

                let folderKey = child.path
                guard !seenFolders.contains(folderKey) else { continue }

                let metaURL = child.appendingPathComponent("meta.json")
                guard let text = Self.readBestText(fromMetaURL: metaURL) else {
                    // Folder exists, but meta.json may still be writing; retry on next poll without marking seen.
                    continue
                }

                seenFolders.insert(folderKey)
                let modifiedAt = (try? fm.attributesOfItem(atPath: metaURL.path)[.modificationDate] as? Date)
                    ?? values?.contentModificationDate
                    ?? Date.distantPast
                candidates.append((folderKey: folderKey, text: text, modifiedAt: modifiedAt))
            }
        }

        if let newest = candidates.max(by: { lhs, rhs in
            if lhs.modifiedAt != rhs.modifiedAt {
                return lhs.modifiedAt < rhs.modifiedAt
            }
            return lhs.folderKey < rhs.folderKey
        }) {
            onNewTranscription?(newest.text)
        }
    }

    private func seedExistingFolders() {
        seenFolders.removeAll()
        let fm = FileManager.default
        for dir in existingDirectories {
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }
            for child in children {
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey])
                if values?.isDirectory == true {
                    seenFolders.insert(child.path)
                }
            }
        }
    }

    private struct SuperwhisperMeta: Decodable {
        let llmResult: String?
        let result: String?
        let text: String?
    }

    private static func readBestText(fromMetaURL url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              let meta = try? JSONDecoder().decode(SuperwhisperMeta.self, from: data) else {
            return nil
        }

        for candidate in [meta.llmResult, meta.result, meta.text] {
            if let cleaned = candidate?.trimmingCharacters(in: .whitespacesAndNewlines),
               !cleaned.isEmpty {
                return cleaned
            }
        }
        return nil
    }
}

// MARK: - Wispr Flow Native Watcher

@MainActor
final class WisprFlowWatcher {
    static var defaultDatabaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Wispr Flow/flow.sqlite")
    }

    private let databaseURL: URL
    private var seenRowIDs: Set<String> = []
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
        seedExistingRows()
        lastFileSignature = computeFileSignature()

        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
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
        let rows = queryHistoryRows(onlyNewSinceSeen: true)
        guard !rows.isEmpty else { return }

        var newestText: String?
        for row in rows {
            seenRowIDs.insert(row.rowKey)
            if !row.isArchived, let text = row.bestText {
                newestText = text
            }
        }

        if let newestText {
            onNewTranscription?(newestText)
        }
    }

    private func seedExistingRows() {
        seenRowIDs.removeAll()
        for row in queryHistoryRows(onlyNewSinceSeen: false) {
            seenRowIDs.insert(row.rowKey)
        }
    }

    private struct HistoryRow {
        let rowKey: String
        let bestText: String?
        let isArchived: Bool
    }

    private func queryHistoryRows(onlyNewSinceSeen: Bool) -> [HistoryRow] {
        guard isAvailable else { return [] }

        var db: OpaquePointer?
        let openFlags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(databaseURL.path, &db, openFlags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        sqlite3_busy_timeout(db, 150)

        let columns = fetchTableColumns(db: db, table: "History")
        guard !columns.isEmpty else { return [] }

        let hasEntityId = columns.contains("transcriptEntityId")
        let hasEdited = columns.contains("editedText")
        let hasFormatted = columns.contains("formattedText")
        let hasAsr = columns.contains("asrText")
        let hasArchived = columns.contains("isArchived")
        let hasStatus = columns.contains("status")

        guard hasEdited || hasFormatted || hasAsr else { return [] }

        let selectCols = [
            "rowid",
            hasEntityId ? "transcriptEntityId" : "''",
            hasEdited ? "editedText" : "NULL",
            hasFormatted ? "formattedText" : "NULL",
            hasAsr ? "asrText" : "NULL",
            hasArchived ? "COALESCE(isArchived, 0)" : "0",
            hasStatus ? "COALESCE(status, '')" : "''"
        ].joined(separator: ", ")

        let sql = "SELECT \(selectCols) FROM History ORDER BY rowid ASC"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var results: [HistoryRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let rowID = sqlite3_column_int64(stmt, 0)
            let entityID = columnString(stmt, index: 1) ?? ""
            let rowKey = entityID.isEmpty ? "rowid:\(rowID)" : "entity:\(entityID)"

            if onlyNewSinceSeen && seenRowIDs.contains(rowKey) {
                continue
            }

            let edited = columnString(stmt, index: 2)
            let formatted = columnString(stmt, index: 3)
            let asr = columnString(stmt, index: 4)
            let isArchived = sqlite3_column_int64(stmt, 5) != 0
            let status = (columnString(stmt, index: 6) ?? "").lowercased()

            let bestText = [edited, formatted, asr]
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty })

            // If still formatting/recording with no text yet, leave unseen for the next poll.
            if onlyNewSinceSeen && bestText == nil && (status.isEmpty || status == "pending" || status == "processing") {
                continue
            }

            results.append(HistoryRow(rowKey: rowKey, bestText: bestText, isArchived: isArchived))
        }

        return results
    }

    private func fetchTableColumns(db: OpaquePointer, table: String) -> Set<String> {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK,
              let stmt else {
            return []
        }
        defer { sqlite3_finalize(stmt) }

        var names: Set<String> = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let name = columnString(stmt, index: 1) {
                names.insert(name)
            }
        }
        return names
    }

    private func columnString(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard let cString = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cString)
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

// MARK: - Unified Dictation Watcher Hub

@MainActor
final class DictationWatcherHub {
    let openWhisprWatcher: OpenWhisprWatcher
    let hexWatcher: HexWatcher
    let superwhisperWatcher: SuperwhisperWatcher
    let wisprFlowWatcher: WisprFlowWatcher

    var onNewTranscription: ((String) -> Void)?

    init(
        openWhisprWatcher: OpenWhisprWatcher = OpenWhisprWatcher(),
        hexWatcher: HexWatcher = HexWatcher(),
        superwhisperWatcher: SuperwhisperWatcher = SuperwhisperWatcher(),
        wisprFlowWatcher: WisprFlowWatcher = WisprFlowWatcher()
    ) {
        self.openWhisprWatcher = openWhisprWatcher
        self.hexWatcher = hexWatcher
        self.superwhisperWatcher = superwhisperWatcher
        self.wisprFlowWatcher = wisprFlowWatcher

        let forward: (String) -> Void = { [weak self] text in
            self?.onNewTranscription?(text)
        }
        self.openWhisprWatcher.onNewTranscription = forward
        self.hexWatcher.onNewTranscription = forward
        self.superwhisperWatcher.onNewTranscription = forward
        self.wisprFlowWatcher.onNewTranscription = forward
    }

    var detectedSources: [String] {
        var sources: [String] = []
        if openWhisprWatcher.isAvailable { sources.append("OpenWhispr") }
        if hexWatcher.isAvailable { sources.append("Hex") }
        if superwhisperWatcher.isAvailable { sources.append("Superwhisper") }
        if wisprFlowWatcher.isAvailable { sources.append("Wispr Flow") }
        return sources
    }

    var hasNativeWatcher: Bool {
        !detectedSources.isEmpty
    }

    func start() {
        openWhisprWatcher.start()
        hexWatcher.start()
        superwhisperWatcher.start()
        wisprFlowWatcher.start()
    }

    func stop() {
        openWhisprWatcher.stop()
        hexWatcher.stop()
        superwhisperWatcher.stop()
        wisprFlowWatcher.stop()
    }
}
