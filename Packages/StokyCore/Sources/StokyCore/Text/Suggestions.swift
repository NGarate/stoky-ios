import Foundation

/// Which of the values a household already uses to offer for what has been
/// typed (`foldText` and `matchingOptions` in `src/components/ui/combobox.tsx`).
public enum Suggestions {
    /// The list scrolls, and typing narrows the rest in.
    static let limit = 50

    /// "Café" finds "cafe", and "LECHE" finds "Leche". Also for matching the
    /// chosen text back to a record, the way the list did.
    public static func fold(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.decomposedStringWithCanonicalMapping.unicodeScalars.filter { !$0.properties.isDiacritic })
        return String(scalars).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// In the order given. Two spellings of one value are one suggestion, the first.
    public static func matching(_ options: [String], typed: String) -> [String] {
        let needle = fold(typed)
        var seen: Set<String> = []
        var matches: [String] = []
        for option in options {
            let key = fold(option)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            if needle.isEmpty || key.contains(needle) { matches.append(option) }
            if matches.count == limit { break }
        }
        return matches
    }
}
