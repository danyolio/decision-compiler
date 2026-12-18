import Foundation

struct DecisionOption: Codable, Identifiable, Equatable, Sendable {
    static let customOptionID = "__custom__"

    let id: String
    let label: String          // e.g., "IG Story (9:16)"
    let promptFragment: String // e.g., "formatted as a vertical 9:16 Instagram Story"
}

struct DecisionNudge: Codable, Identifiable, Equatable, Sendable {
    let id: String
    let category: String       // e.g., "Format", "Vibe", "Tone", "Scope"
    let question: String       // e.g., "Where is this going?"
    let options: [DecisionOption]
    let defaultOptionId: String
}

struct MissingInputSlot: Codable, Identifiable, Equatable, Sendable {
    let id: String            // e.g., "image_subject"
    let label: String         // e.g., "Subject"
    let question: String      // e.g., "What should the image be of?"
    let placeholder: String   // e.g., "e.g., A cozy neon ramen shop in Tokyo"
    let promptPrefix: String  // e.g., "depicting"
}

struct CompilationResult: Codable, Equatable, Sendable {
    let rawTranscript: String
    let inferredGoal: String   // 1-line summary
    let missingInputs: [MissingInputSlot]?
    let decisions: [DecisionNudge]

    init(
        rawTranscript: String,
        inferredGoal: String,
        missingInputs: [MissingInputSlot]? = nil,
        decisions: [DecisionNudge]
    ) {
        self.rawTranscript = rawTranscript
        self.inferredGoal = inferredGoal
        self.missingInputs = missingInputs
        self.decisions = decisions
    }

    var resolvedMissingInputs: [MissingInputSlot] {
        missingInputs ?? []
    }

    /// Ensures every decision and missing-input slot is trimmed and valid.
    func sanitized(fallbackTranscript: String) -> CompilationResult {
        let cleanedTranscript = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? fallbackTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            : rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)

        let cleanedGoal = inferredGoal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? cleanedTranscript
            : inferredGoal.trimmingCharacters(in: .whitespacesAndNewlines)

        let validMissingInputs: [MissingInputSlot] = (missingInputs ?? []).compactMap { slot in
            let slotID = slot.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let slotLabel = slot.label.trimmingCharacters(in: .whitespacesAndNewlines)
            let slotQuestion = slot.question.trimmingCharacters(in: .whitespacesAndNewlines)
            let slotPlaceholder = slot.placeholder.trimmingCharacters(in: .whitespacesAndNewlines)
            let slotPrefix = slot.promptPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !slotID.isEmpty, !slotLabel.isEmpty else { return nil }
            return MissingInputSlot(
                id: slotID,
                label: slotLabel,
                question: slotQuestion.isEmpty ? "Enter \(slotLabel.lowercased())" : slotQuestion,
                placeholder: slotPlaceholder.isEmpty ? "Type \(slotLabel.lowercased())…" : slotPlaceholder,
                promptPrefix: slotPrefix
            )
        }

        let validDecisions: [DecisionNudge] = decisions.compactMap { nudge in
            let validOptions: [DecisionOption] = nudge.options.compactMap { opt in
                let optID = opt.id.trimmingCharacters(in: .whitespacesAndNewlines)
                let optLabel = opt.label.trimmingCharacters(in: .whitespacesAndNewlines)
                let optFragment = opt.promptFragment.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !optID.isEmpty, !optLabel.isEmpty else { return nil }
                return DecisionOption(id: optID, label: optLabel, promptFragment: optFragment)
            }
            guard let firstOption = validOptions.first else { return nil }

            let trimmedDefault = nudge.defaultOptionId.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedDefault = validOptions.contains(where: { $0.id == trimmedDefault })
                ? trimmedDefault
                : firstOption.id

            return DecisionNudge(
                id: nudge.id.trimmingCharacters(in: .whitespacesAndNewlines),
                category: nudge.category.trimmingCharacters(in: .whitespacesAndNewlines),
                question: nudge.question.trimmingCharacters(in: .whitespacesAndNewlines),
                options: validOptions,
                defaultOptionId: resolvedDefault
            )
        }

        return CompilationResult(
            rawTranscript: cleanedTranscript,
            inferredGoal: cleanedGoal,
            missingInputs: Array(validMissingInputs.prefix(2)),
            decisions: validDecisions
        )
    }
}

struct LockedDecision: Codable, Equatable, Sendable {
    let depth: Int
    let category: String
    let text: String
}

enum PromptComposer {
    static func defaultSelections(for result: CompilationResult) -> [String: String] {
        var selections: [String: String] = [:]
        for decision in result.decisions {
            if decision.options.contains(where: { $0.id == decision.defaultOptionId }) {
                selections[decision.id] = decision.defaultOptionId
            } else if let first = decision.options.first {
                selections[decision.id] = first.id
            }
        }
        return selections
    }

    static func resolvedDecisions(
        result: CompilationResult,
        selections: [String: String],
        filledInputs: [String: String],
        customInputs: [String: String] = [:],
        depth: Int
    ) -> [LockedDecision] {
        var items: [LockedDecision] = []

        for slot in result.resolvedMissingInputs {
            let userValue = (filledInputs[slot.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !userValue.isEmpty else { continue }
            let normalized = formattedMissingInputValue(slot: slot, userValue: userValue)
            guard !normalized.isEmpty else { continue }
            items.append(LockedDecision(depth: depth, category: slot.label, text: normalized))
        }

        for decision in result.decisions {
            let selectedID = selections[decision.id] ?? decision.defaultOptionId
            if selectedID == DecisionOption.customOptionID {
                let customText = (customInputs[decision.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !customText.isEmpty else { continue }
                let normalized = normalizeFragment(customText)
                guard !normalized.isEmpty else { continue }
                items.append(LockedDecision(depth: depth, category: decision.category, text: normalized))
                continue
            }
            guard let option = decision.options.first(where: { $0.id == selectedID }) ?? decision.options.first else {
                continue
            }
            let fragment = normalizeFragment(option.promptFragment)
            guard !fragment.isEmpty else { continue }
            items.append(LockedDecision(depth: depth, category: decision.category, text: fragment))
        }

        return items
    }

    /// Re-composes the enriched prompt locally in zero extra LLM latency as chips or fill-ins change,
    /// combining any previously locked deeper layers with the current depth's selections.
    static func compose(
        result: CompilationResult,
        selections: [String: String],
        filledInputs: [String: String] = [:],
        customInputs: [String: String] = [:],
        lockedDecisions: [LockedDecision] = []
    ) -> String {
        let goal = ensureSentence(result.inferredGoal)
        var lines: [String] = []
        if !goal.isEmpty {
            lines.append(goal)
        }

        var orderedEntries: [(key: String, category: String, text: String)] = []

        func upsertBullet(category: String, text: String) {
            let key = category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, !text.isEmpty else { return }
            if let existingIndex = orderedEntries.firstIndex(where: { $0.key == key }) {
                orderedEntries[existingIndex] = (key, category, text)
            } else {
                orderedEntries.append((key, category, text))
            }
        }

        for locked in lockedDecisions {
            upsertBullet(category: locked.category, text: locked.text)
        }

        for slot in result.resolvedMissingInputs {
            let userValue = (filledInputs[slot.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if userValue.isEmpty {
                upsertBullet(category: slot.label, text: "[\(slot.question)]")
            } else {
                upsertBullet(category: slot.label, text: formattedMissingInputValue(slot: slot, userValue: userValue))
            }
        }

        for decision in result.decisions {
            let selectedID = selections[decision.id] ?? decision.defaultOptionId
            if selectedID == DecisionOption.customOptionID {
                let customText = (customInputs[decision.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if customText.isEmpty {
                    upsertBullet(category: decision.category, text: "[\(decision.question)]")
                } else {
                    upsertBullet(category: decision.category, text: normalizeFragment(customText))
                }
                continue
            }
            guard let option = decision.options.first(where: { $0.id == selectedID }) ?? decision.options.first else {
                continue
            }
            let fragment = normalizeFragment(option.promptFragment)
            guard !fragment.isEmpty else { continue }
            upsertBullet(category: decision.category, text: fragment)
        }

        let bullets = orderedEntries.map { "- \($0.category): \($0.text)" }
        if !bullets.isEmpty {
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append(contentsOf: bullets)
        }

        return lines.joined(separator: "\n")
    }

    private static func formattedMissingInputValue(slot: MissingInputSlot, userValue: String) -> String {
        var prefix = slot.promptPrefix.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedLabel = slot.label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let cleanedPrefixLower = prefix.trimmingCharacters(in: CharacterSet(charactersIn: ":")).lowercased()
        if !normalizedLabel.isEmpty && cleanedPrefixLower == normalizedLabel {
            prefix = ""
        }

        let combined: String
        if !prefix.isEmpty && !userValue.lowercased().hasPrefix(prefix.lowercased()) {
            combined = "\(prefix) \(userValue)"
        } else {
            combined = userValue
        }
        return normalizeFragment(combined)
    }

    private static func ensureSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let last = trimmed.last
        if last == "." || last == "!" || last == "?" {
            return trimmed
        }
        return trimmed + "."
    }

    private static func normalizeFragment(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "" }
        let capitalized = String(first).uppercased() + trimmed.dropFirst()
        if capitalized.hasSuffix(".") || capitalized.hasSuffix("!") || capitalized.hasSuffix("?") {
            return capitalized
        }
        return capitalized + "."
    }
}
