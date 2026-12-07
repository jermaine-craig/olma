import Foundation

enum TextUtil {

    static func prepareForInsertion(_ text: String) -> String {
        guard let lastChar = text.last,
              lastChar.isPunctuation else {
            return text
        }
        return text + " "
    }

    /// Counts words in a string, handling leading/trailing whitespace,
    /// multiple consecutive spaces, and newlines.
    static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    /// Collapses model segment breaks into normal spaces while keeping
    /// intentional paragraph breaks intact.
    static func normalizeTranscriptLineBreaks(_ text: String) -> String {
        let normalizedNewlines = text.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphPlaceholder = "\u{E000}"

        return normalizedNewlines
            .replacingOccurrences(of: #"\n[ \t]*\n+"#, with: paragraphPlaceholder, options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: paragraphPlaceholder, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Like `normalizeTranscriptLineBreaks`, but keeps the intentional structure
    /// rewriting modes (Email, Formatted) produce: paragraph breaks AND list-item
    /// line breaks survive, while only mid-sentence segment breaks from the
    /// transcription engine collapse to spaces. Use for full-text display, not
    /// single-line titles.
    static func normalizeTranscriptForDisplay(_ text: String) -> String {
        let normalizedNewlines = text.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphPlaceholder = "\u{E000}"
        let listPlaceholder = "\u{E001}"

        return normalizedNewlines
            // Protect paragraph breaks (a blank line between blocks).
            .replacingOccurrences(of: #"\n[ \t]*\n+"#, with: paragraphPlaceholder, options: .regularExpression)
            // Protect a line break that begins a list item ("- ", "* ", "• ",
            // "1. ", "2) ") so bullets and numbered lists keep their own lines.
            .replacingOccurrences(of: #"\n[ \t]*(?=(?:[-*•]|\d+[.)])[ \t])"#, with: listPlaceholder, options: .regularExpression)
            // Everything left is a mid-sentence segment break — collapse to a space.
            .replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: listPlaceholder, with: "\n")
            .replacingOccurrences(of: paragraphPlaceholder, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func transcriptTitle(_ text: String, maxLength: Int = 64) -> String {
        let normalized = normalizeTranscriptLineBreaks(text)
        guard !normalized.isEmpty else { return "Untitled recording" }
        guard normalized.count > maxLength else { return normalized }

        let endIndex = normalized.index(normalized.startIndex, offsetBy: maxLength)
        let prefix = String(normalized[..<endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
        let wordBoundary = prefix.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards)
        let title = wordBoundary.map { String(prefix[..<$0.lowerBound]) } ?? prefix
        return title.trimmingCharacters(in: .whitespacesAndNewlines) + "..."
    }

    /// Compact sidebar duration rounded to minutes or hours.
    /// e.g. 22s → "<1m", 88s → "1m", 92m → "2h"
    static func formatSidebarDuration(_ duration: TimeInterval) -> String {
        guard duration.isFinite, duration > 0 else { return "<1m" }

        if duration < 60 {
            return "<1m"
        }

        let minutes = Int((duration / 60).rounded())
        if minutes < 60 {
            return "\(minutes)m"
        }

        let hours = Int((duration / 3600).rounded())
        return "\(hours)h"
    }

    /// Formats a TimeInterval as a localized, human-readable duration string.
    /// Sub-second precision is truncated. Leading zero units are dropped.
    /// e.g. 65 → "1m 5s", 30 → "30s", 3661 → "1h 1m 1s"
    static func formatDuration(_ duration: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .abbreviated
        formatter.zeroFormattingBehavior = .dropLeading
        return formatter.string(from: duration) ?? "\(Int(duration))s"
    }
}
