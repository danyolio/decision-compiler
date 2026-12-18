import Foundation

enum SensitiveTextFilter {
    /// Returns `true` when clipboard/pasted text looks like an API key, token, secret,
    /// password, bare URL, or file path rather than a natural-language prompt.
    static func isSensitiveOrNonPrompt(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        // Known secret / token prefixes
        let prefixPatterns = [
            "AIza[0-9A-Za-z\\-_]{20,}",
            "AQ\\.[A-Za-z0-9._\\-]{20,}",
            "sk-[A-Za-z0-9\\-_]{16,}",
            "(pk|rk)_(live|test)_[0-9A-Za-z]{12,}",
            "whsec_[0-9A-Za-z]{12,}",
            "(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}",
            "github_pat_[A-Za-z0-9_]{20,}",
            "AKIA[0-9A-Z]{16}",
            "xox[baprs]-[0-9A-Za-z\\-]{10,}",
            "eyJ[A-Za-z0-9_\\-]{8,}\\.[A-Za-z0-9_\\-]{8,}\\.[A-Za-z0-9_\\-]{8,}"
        ]

        for pattern in prefixPatterns {
            if trimmed.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }

        // PEM private key blocks or env-var secret assignments
        if trimmed.contains("-----BEGIN") && trimmed.contains("PRIVATE KEY") {
            return true
        }

        if trimmed.range(
            of: "(?i)\\b(api_key|apikey|secret|token|password|private_key|bearer)\\s*[:=]\\s*\\S{8,}",
            options: .regularExpression
        ) != nil {
            return true
        }

        // Single unbroken token/URL/path with no whitespace
        let hasWhitespace = trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil
        if !hasWhitespace {
            let lower = trimmed.lowercased()
            if lower.hasPrefix("http://") || lower.hasPrefix("https://") || trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") {
                return true
            }

            if trimmed.count >= 20 {
                let hasLetters = trimmed.rangeOfCharacter(from: .letters) != nil
                let hasDigits = trimmed.rangeOfCharacter(from: .decimalDigits) != nil
                let symbolSet = CharacterSet(charactersIn: "-_+/=.")
                let hasSymbols = trimmed.rangeOfCharacter(from: symbolSet) != nil
                let classes = [hasLetters, hasDigits, hasSymbols].filter { $0 }.count
                if classes >= 2 {
                    return true
                }
            }
        }

        return false
    }

    /// Background auto-popup in Auto mode requires at least two natural-language words
    /// and must never look like a secret, key, token, URL, or file path.
    static func isEligibleForBackgroundAutoPopup(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 1500,
              !isSensitiveOrNonPrompt(trimmed) else {
            return false
        }
        return trimmed.split(whereSeparator: \.isWhitespace).count >= 2
    }
}
