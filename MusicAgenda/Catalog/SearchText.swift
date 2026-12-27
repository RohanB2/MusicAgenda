import Foundation

/// Text comparison that forgives the things people don't type: accents, punctuation, "the", small misspellings.
nonisolated enum SearchText {
    static func tokens(_ string: String) -> [String] {
        let folded = string
            .replacingOccurrences(of: "$", with: "s")
            .replacingOccurrences(of: "&", with: " and ")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        var tokens: [String] = []
        var current = ""
        for character in folded {
            if character.isLetter || character.isNumber {
                current.append(character)
            } else if character == "'" || character == "’" || character == "." {
                continue // "don't" -> "dont", "m.A.A.d" -> "maad"
            } else if !current.isEmpty {
                tokens.append(current)
                current = ""
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens.map { $0.lowercased() }
    }

    /// Tokens without filler words, unless that would leave nothing (as with the band "The The").
    static func significantTokens(_ string: String) -> [String] {
        let all = tokens(string)
        let kept = all.filter { $0 != "the" && $0 != "and" }
        return kept.isEmpty ? all : kept
    }

    /// How well a typed word matches a real one, from 0 to 1.
    static func similarity(typed: String, actual: String) -> Double {
        if typed == actual { return 1 }
        if typed.count >= 2, actual.hasPrefix(typed) { return 0.9 }
        let allowed = typed.count >= 7 ? 2 : typed.count >= 4 ? 1 : 0
        guard allowed > 0, abs(typed.count - actual.count) <= allowed else { return 0 }
        let distance = editDistance(Array(typed), Array(actual))
        return distance <= allowed ? 0.85 - 0.1 * Double(distance) : 0
    }

    static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var beforePrevious: [Int] = []
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var row = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count {
                row[j] = min(previous[j] + 1, row[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                // Swapped neighbours ("kendirck") count as one mistake.
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { row[j] = min(row[j], beforePrevious[j - 2] + 1) }
            }
            beforePrevious = previous
            previous = row
        }
        return previous[b.count]
    }

    private static let editionWords: Set<String> = [
        "deluxe", "edition", "remaster", "remastered", "expanded", "anniversary", "bonus", "explicit",
        "clean", "mix", "mono", "stereo", "extended", "complete", "collectors", "reissue",
    ]

    /// The title with release type, features and edition notes removed, so "Abbey Road (Remastered)" is "Abbey Road".
    /// Names that mark a different recording, such as "(Taylor's Version)", are kept.
    static func baseTitle(_ title: String) -> String {
        var result = title
        for suffix in [" - Single", " - EP"] where result.hasSuffix(suffix) { result.removeLast(suffix.count) }
        let pattern = #/\s*[\(\[][^\(\)\[\]]*[\)\]]/#
        for match in result.matches(of: pattern).reversed() {
            let words = Set(tokens(String(match.output)))
            let isFeature = !words.isDisjoint(with: ["feat", "ft", "featuring", "with"])
            if isFeature || !words.isDisjoint(with: editionWords) { result.removeSubrange(match.range) }
        }
        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? title : trimmed
    }
}
