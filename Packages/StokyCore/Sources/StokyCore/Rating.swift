import Foundation
import StokyAPI

/// `stoky/src/lib/rating.ts`: the product rating the web computes from the
/// Open Food Facts payload stored on the product. The server never computes
/// it, so the app has to, and has to agree with the web to the point.
public enum Rating: Equatable, Sendable {
    case rated(score: Int, word: Word, breakdown: Breakdown)
    case noData
    case notApplicable

    public enum Word: String, Sendable { case excellent, good, poor, bad }

    public enum AdditiveRisk: String, Sendable, Comparable {
        case none, limited, moderate, high

        static let order: [AdditiveRisk] = [.none, .limited, .moderate, .high]
        public static func < (lhs: AdditiveRisk, rhs: AdditiveRisk) -> Bool {
            order.firstIndex(of: lhs)! < order.firstIndex(of: rhs)!
        }
    }

    public struct RatedAdditive: Equatable, Sendable {
        public var tag: String
        public var risk: AdditiveRisk
    }

    public struct Breakdown: Equatable, Sendable {
        public var grade: String
        public var nutritionalPoints: Int      // of 60
        public var additives: [RatedAdditive]  // worst first
        public var worstAdditive: AdditiveRisk?
        public var additivePoints: Int         // of 30
        public var isOrganic: Bool
        public var organicPoints: Int          // of 10
    }

    static let additiveRisk: [String: AdditiveRisk] = [
        "e102": .high, "e104": .high, "e110": .high, "e122": .high, "e124": .high,
        "e129": .high, "e171": .high, "e249": .high, "e250": .high, "e251": .high,
        "e252": .high,
        "e150d": .moderate, "e320": .moderate, "e321": .moderate, "e407": .moderate,
        "e621": .moderate, "e951": .moderate,
        "e300": .none, "e306": .none, "e307": .none, "e308": .none, "e322": .none,
        "e330": .none, "e410": .none, "e412": .none, "e415": .none, "e440": .none,
    ]

    static let nutriscorePoints: [String: Int] = ["a": 60, "b": 45, "c": 30, "d": 15, "e": 0]
    static let additivePoints: [AdditiveRisk: Int] = [.none: 25, .limited: 20, .moderate: 10, .high: 0]

    /// `en:e150d` → `e150d`; `e322i` → `e322`; a letter suffix is kept only
    /// when the table knows the lettered code.
    public static func normaliseAdditiveTag(_ tag: String) -> String? {
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        let pattern = /^(?:[a-zA-Z]{2}:)?([eE]\d+)([a-zA-Z]?)/
        guard let match = trimmed.firstMatch(of: pattern) else { return nil }
        let base = String(match.1).lowercased()
        let lettered = base + String(match.2).lowercased()
        return additiveRisk[lettered] != nil ? lettered : base
    }

    public static func compute(from off: JSONValue?) -> Rating {
        let grade = off?["nutriscore_grade"]?.stringValue?.trimmingCharacters(in: .whitespaces).lowercased()
        if grade == "not-applicable" { return .notApplicable }
        guard let grade, let nutritional = nutriscorePoints[grade] else { return .noData }

        var seen = Set<String>()
        var tags: [String] = []
        if case .array(let raw)? = off?["additives_tags"] {
            for value in raw.compactMap(\.stringValue) {
                if let tag = normaliseAdditiveTag(value), !seen.contains(tag) {
                    seen.insert(tag)
                    tags.append(tag)
                }
            }
        }
        let rated = tags
            .map { RatedAdditive(tag: $0, risk: additiveRisk[$0] ?? .limited) }
            .sorted { $0.risk > $1.risk }

        let worst: AdditiveRisk?
        let additive: Int
        if let first = rated.first {
            worst = first.risk
            additive = additivePoints[first.risk]!
        } else if off?["additives_n"]?.numberValue == 0 {
            worst = nil
            additive = 30
        } else {
            worst = nil
            additive = additivePoints[.limited]!
        }

        let labels: [String] = {
            if case .array(let raw)? = off?["labels_tags"] { return raw.compactMap(\.stringValue) }
            return []
        }()
        let organic = labels.contains { $0.hasPrefix("en:") && $0.contains("organic") }
        let organicPoints = organic ? 10 : 0

        let score = nutritional + additive + organicPoints
        let word: Word = score >= 75 ? .excellent : score >= 50 ? .good : score >= 25 ? .poor : .bad

        return .rated(score: score, word: word, breakdown: Breakdown(
            grade: grade, nutritionalPoints: nutritional, additives: rated, worstAdditive: worst,
            additivePoints: additive, isOrganic: organic, organicPoints: organicPoints))
    }
}
