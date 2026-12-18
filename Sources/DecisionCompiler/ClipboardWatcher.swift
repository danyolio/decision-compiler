import AppKit
import Foundation

@MainActor
final class ClipboardWatcher {
    private var pollTask: Task<Void, Never>?
    private var lastObservedChangeCount: Int
    private var lastInternalChangeCount: Int = -1
    private var lastConsumedChangeCount: Int = -1
    private var latestExternalText: String?
    private var latestExternalDate: Date?
    private var previousClipboardText: String?

    var onExternalClipboardChange: ((String, Int) -> Void)?

    init() {
        let pasteboard = NSPasteboard.general
        self.lastObservedChangeCount = pasteboard.changeCount
        self.previousClipboardText = pasteboard.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { break }
                self?.pollPasteboard()
            }
        }
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
    }

    func pollPasteboard() {
        let pasteboard = NSPasteboard.general
        let currentCount = pasteboard.changeCount
        guard currentCount != lastObservedChangeCount else { return }

        lastObservedChangeCount = currentCount
        guard currentCount != lastInternalChangeCount else { return }

        guard let raw = pasteboard.string(forType: .string) else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 && trimmed.count <= 2000 else { return }

        // If OpenWhispr (or another tool) temporarily replaced the clipboard and just restored
        // the prior text within 2.5s, ignore the restore event so we don't trigger on stale text.
        if let prev = previousClipboardText,
           trimmed == prev,
           let lastDate = latestExternalDate,
           Date().timeIntervalSince(lastDate) <= 2.5 {
            previousClipboardText = trimmed
            lastConsumedChangeCount = currentCount
            return
        }

        previousClipboardText = latestExternalText ?? previousClipboardText
        latestExternalText = trimmed
        latestExternalDate = Date()
        onExternalClipboardChange?(trimmed, currentCount)
    }

    /// Marks clipboard writes performed by Decision Compiler itself so we never re-ingest our own output.
    func writeInternal(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let newCount = pasteboard.changeCount
        lastInternalChangeCount = newCount
        lastObservedChangeCount = newCount
        lastConsumedChangeCount = newCount
        previousClipboardText = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func freshUnconsumedText(maxAge: TimeInterval = 30) -> (text: String, changeCount: Int)? {
        pollPasteboard()

        guard lastObservedChangeCount != lastInternalChangeCount,
              lastObservedChangeCount != lastConsumedChangeCount,
              let text = latestExternalText,
              let capturedAt = latestExternalDate,
              Date().timeIntervalSince(capturedAt) <= maxAge else {
            return nil
        }

        return (text, lastObservedChangeCount)
    }

    func currentClipboardText() -> (text: String, changeCount: Int)? {
        let pasteboard = NSPasteboard.general
        let currentCount = pasteboard.changeCount
        guard currentCount != lastInternalChangeCount,
              let raw = pasteboard.string(forType: .string) else {
            return nil
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else { return nil }
        return (trimmed, currentCount)
    }

    func markConsumed(changeCount: Int) {
        lastConsumedChangeCount = changeCount
    }

    func isConsumed(changeCount: Int) -> Bool {
        lastConsumedChangeCount == changeCount
    }
}
