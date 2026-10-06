import XCTest
import StokyAPI
@testable import StokyCore

final class RatingTests: XCTestCase {
    func testNoGradeIsNoData() {
        XCTAssertEqual(Rating.compute(from: nil), .noData)
        XCTAssertEqual(Rating.compute(from: ["nutriscore_grade": "unknown"]), .noData)
        XCTAssertEqual(Rating.compute(from: ["nutriscore_grade": "not-applicable"]), .notApplicable)
    }

    func testCleanOrganicAIsAPerfectScore() {
        let rating = Rating.compute(from: [
            "nutriscore_grade": "A", "additives_n": 0, "labels_tags": ["en:organic", "es:ecologico"],
        ])
        guard case .rated(let score, let word, let breakdown) = rating else { return XCTFail("\(rating)") }
        XCTAssertEqual(score, 100)
        XCTAssertEqual(word, .excellent)
        XCTAssertEqual(breakdown.additivePoints, 30)
        XCTAssertTrue(breakdown.isOrganic)
    }

    func testWorstAdditiveDecidesThePoints() {
        let rating = Rating.compute(from: [
            "nutriscore_grade": "c", "additives_tags": ["en:e330", "en:e150d", "en:e322i", "en:e330"],
        ])
        guard case .rated(let score, let word, let breakdown) = rating else { return XCTFail("\(rating)") }
        XCTAssertEqual(breakdown.additives.map(\.tag), ["e150d", "e330", "e322"], "worst first, duplicates folded, e322i → e322")
        XCTAssertEqual(breakdown.worstAdditive, .moderate)
        XCTAssertEqual(score, 30 + 10)
        XCTAssertEqual(word, .poor)
    }

    func testUnknownAdditiveCountIsLimited() {
        let rating = Rating.compute(from: ["nutriscore_grade": "e"])
        guard case .rated(let score, let word, _) = rating else { return XCTFail("\(rating)") }
        XCTAssertEqual(score, 20)
        XCTAssertEqual(word, .bad)
    }

    func testTagNormalisation() {
        XCTAssertEqual(Rating.normaliseAdditiveTag("en:E150d"), "e150d")
        XCTAssertEqual(Rating.normaliseAdditiveTag("e322i"), "e322")
        XCTAssertEqual(Rating.normaliseAdditiveTag("e999x"), "e999")
        XCTAssertNil(Rating.normaliseAdditiveTag("sugar"))
    }
}
