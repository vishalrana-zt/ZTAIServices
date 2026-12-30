import Foundation

/// Builds the full transcript from the recognizer's results. Each result covers a stretch of the
/// recording: a newer result replaces what was there for that stretch, unless it is already final.
struct TranscriptAssembler {
    private struct Entry {
        let start: TimeInterval
        let end: TimeInterval
        let text: String
        var isFinal: Bool
    }

    private var entries: [Entry] = []
    private(set) var finalizedUpTo: TimeInterval = 0
    private(set) var windowEnd: TimeInterval = 0

    mutating func apply(
        start rawStart: TimeInterval,
        end rawEnd: TimeInterval,
        finalizedUpTo rawFinalization: TimeInterval,
        text: String,
        isFinal: Bool
    ) {
        let start = max(0, rawStart)
        let end = max(start, rawEnd)
        let finalization = max(0, rawFinalization)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        finalizedUpTo = max(finalizedUpTo, finalization)
        windowEnd = max(windowEnd, end)

        entries.removeAll { existing in
            let overlaps = existing.start < end && start < existing.end
            guard overlaps else { return false }
            return !existing.isFinal || existing.end > finalization
        }
        if !trimmed.isEmpty {
            entries.append(Entry(start: start, end: end, text: trimmed, isFinal: isFinal || finalization >= end - 0.0001))
        }
        for index in entries.indices where entries[index].end <= finalization + 0.0001 {
            entries[index].isFinal = true
        }
    }

    var committedText: String { text(final: true) }
    var volatileText: String { text(final: false) }

    var fullText: String {
        [committedText, volatileText].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func text(final: Bool) -> String {
        entries
            .filter { $0.isFinal == final }
            .sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
            .map(\.text)
            .joined(separator: " ")
    }
}
