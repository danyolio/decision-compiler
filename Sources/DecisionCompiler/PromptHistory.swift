import Foundation

struct PromptHistoryEntry: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let createdAt: Date
    let rawTranscript: String
    let enrichedPrompt: String
    let depth: Int
    let modelLabel: String
    let contextTitles: [String]
    let compilationResult: CompilationResult?
    let selectedOptions: [String: String]
    let filledInputs: [String: String]
    let customInputs: [String: String]
    let lockedDecisions: [LockedDecision]
}

enum PromptHistoryStore {
    static var defaultURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("DecisionCompiler", isDirectory: true)
            .appendingPathComponent("prompt_history.json")
    }

    static func load(from url: URL = defaultURL) -> [PromptHistoryEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([PromptHistoryEntry].self, from: data) {
            return decoded
        }
        return (try? JSONDecoder().decode([PromptHistoryEntry].self, from: data)) ?? []
    }

    static func save(_ entries: [PromptHistoryEntry], to url: URL = defaultURL) {
        let dir = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(entries) {
            try? data.write(to: url, options: .atomic)
        }
    }

    static func upsert(
        _ entry: PromptHistoryEntry,
        into entries: inout [PromptHistoryEntry],
        maxEntries: Int = 100
    ) {
        if let existingIdx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries.remove(at: existingIdx)
        } else if let first = entries.first,
                  first.rawTranscript == entry.rawTranscript,
                  first.enrichedPrompt == entry.enrichedPrompt {
            entries.removeFirst()
        }

        entries.insert(entry, at: 0)
        if entries.count > maxEntries {
            entries = Array(entries.prefix(maxEntries))
        }
    }

    static func filter(_ entries: [PromptHistoryEntry], query: String) -> [PromptHistoryEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        let lower = trimmed.lowercased()

        return entries.filter { entry in
            entry.rawTranscript.lowercased().contains(lower) ||
            entry.enrichedPrompt.lowercased().contains(lower) ||
            entry.modelLabel.lowercased().contains(lower) ||
            entry.contextTitles.contains(where: { $0.lowercased().contains(lower) })
        }
    }
}
