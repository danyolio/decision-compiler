import Foundation

@MainActor
final class HexWatcher {
    static var defaultCandidateURLs: [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            home.appendingPathComponent("Library/Containers/com.kitlangton.Hex/Data/Library/Application Support/com.kitlangton.Hex/transcription_history.json"),
            home.appendingPathComponent("Library/Application Support/com.kitlangton.Hex/transcription_history.json")
        ]
    }

    private let candidateURLs: [URL]
    private var seenEntryKeys: Set<String> = []
    private var lastSeenTimestamp: Double = -Double.greatestFiniteMagnitude
    private var lastFileSignature: String = ""
    private var pollTask: Task<Void, Never>?

    var onNewTranscription: ((String) -> Void)?

    var isAvailable: Bool {
        activeHistoryURL != nil
    }

    private var activeHistoryURL: URL? {
        let fm = FileManager.default
        return candidateURLs.first(where: { fm.fileExists(atPath: $0.path) })
    }

    init(historyURLs: [URL] = defaultCandidateURLs) {
        self.candidateURLs = historyURLs
    }

    convenience init(historyURL: URL) {
        self.init(historyURLs: [historyURL])
    }

    func start() {
        seedExistingEntries()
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
        guard let url = activeHistoryURL,
              let entries = Self.loadEntries(from: url) else {
            return
        }

        var unseen: [(entry: ParsedHexEntry, orderIndex: Int)] = []
        for (index, entry) in entries.enumerated() {
            if !seenEntryKeys.contains(entry.stableKey) {
                unseen.append((entry, index))
            }
        }

        guard !unseen.isEmpty else { return }

        for item in unseen {
            seenEntryKeys.insert(item.entry.stableKey)
        }

        let candidates = unseen.filter { !$0.entry.trimmedText.isEmpty }
        guard !candidates.isEmpty else { return }

        // Prefer entries newer than any previously seen timestamp; fall back to highest timestamp across unseen items.
        let picked = candidates.max { lhs, rhs in
            let lt = lhs.entry.timestamp ?? lastSeenTimestamp
            let rt = rhs.entry.timestamp ?? lastSeenTimestamp
            if lt != rt {
                return lt < rt
            }
            return lhs.orderIndex > rhs.orderIndex
        }

        if let maxTS = candidates.compactMap(\.entry.timestamp).max() {
            lastSeenTimestamp = max(lastSeenTimestamp, maxTS)
        }

        if let newestText = picked?.entry.trimmedText {
            onNewTranscription?(newestText)
        }
    }

    private func seedExistingEntries() {
        seenEntryKeys.removeAll()
        lastSeenTimestamp = -Double.greatestFiniteMagnitude
        guard let url = activeHistoryURL,
              let entries = Self.loadEntries(from: url) else {
            return
        }
        for entry in entries {
            seenEntryKeys.insert(entry.stableKey)
            if let ts = entry.timestamp {
                lastSeenTimestamp = max(lastSeenTimestamp, ts)
            }
        }
    }

    private func computeFileSignature() -> String {
        guard let url = activeHistoryURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return "missing"
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(url.path)|\(size):\(mtime)"
    }

    // MARK: - Flexible JSON Decoding

    private struct ParsedHexEntry {
        let id: String?
        let text: String
        let timestamp: Double?

        var trimmedText: String {
            text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var stableKey: String {
            if let id = id?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty {
                return "id:\(id)"
            }
            return "ts:\(timestamp ?? 0)|\(trimmedText)"
        }
    }

    private struct RawHexRoot: Decodable {
        let history: [RawHexEntry]?
        let entries: [RawHexEntry]?
    }

    private struct RawHexEntry: Decodable {
        let id: FlexibleString?
        let text: String?
        let result: String?
        let timestamp: FlexibleTimestamp?

        func toParsed() -> ParsedHexEntry? {
            let resolvedText = (text ?? result ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !resolvedText.isEmpty else { return nil }
            return ParsedHexEntry(
                id: id?.value,
                text: resolvedText,
                timestamp: timestamp?.seconds
            )
        }
    }

    private struct FlexibleString: Decodable {
        let value: String

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let str = try? container.decode(String.self) {
                value = str
            } else if let intVal = try? container.decode(Int64.self) {
                value = String(intVal)
            } else if let uuidVal = try? container.decode(UUID.self) {
                value = uuidVal.uuidString
            } else {
                throw DecodingError.typeMismatch(
                    String.self,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported ID type")
                )
            }
        }
    }

    private struct FlexibleTimestamp: Decodable {
        let seconds: Double

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let num = try? container.decode(Double.self) {
                seconds = num
            } else if let str = try? container.decode(String.self),
                      let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(str))
                          ?? (try? Date.ISO8601FormatStyle(includingFractionalSeconds: false).parse(str)) {
                seconds = date.timeIntervalSince1970
            } else {
                throw DecodingError.typeMismatch(
                    Double.self,
                    DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unsupported timestamp type")
                )
            }
        }
    }

    private static func loadEntries(from url: URL) -> [ParsedHexEntry]? {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return nil
        }

        let decoder = JSONDecoder()
        if let root = try? decoder.decode(RawHexRoot.self, from: data),
           let list = root.history ?? root.entries {
            return list.compactMap { $0.toParsed() }
        }

        if let array = try? decoder.decode([RawHexEntry].self, from: data) {
            return array.compactMap { $0.toParsed() }
        }

        return nil
    }
}
