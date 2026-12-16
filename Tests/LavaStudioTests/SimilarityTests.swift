import XCTest
@testable import LavaStudio

final class SimilarityTests: XCTestCase {
    private func unit(_ v: [Float]) -> Similarity.Vector { Similarity.normalized(v)! }

    func testDistance() {
        let a = unit([1, 0, 0]), b = unit([0, 1, 0])
        XCTAssertEqual(Similarity.distance(a, a), 0, accuracy: 1e-6)
        XCTAssertEqual(Similarity.distance(a, b), Float(2).squareRoot(), accuracy: 1e-5)
        XCTAssertEqual(Similarity.distance(a, unit([1, 0])), .infinity)
        XCTAssertNil(Similarity.normalized([0, 0, 0]))
    }

    func testSettingScale() throws {
        XCTAssertNil(Similarity.threshold(for: 0))
        let tight = try XCTUnwrap(Similarity.threshold(for: 1))
        let loose = try XCTUnwrap(Similarity.threshold(for: 100))
        XCTAssertLessThan(tight, loose)
        XCTAssertEqual(Similarity.setting(for: try XCTUnwrap(Similarity.threshold(for: 40))), 40, accuracy: 0.01)
    }

    func testNoChaining() {
        // a–b and b–c are close, a–c is not: with a kept first, only b goes; c is compared with a, not b.
        let a = unit([1, 0]), b = unit([1, 0.2]), c = unit([1, 0.42]), far = unit([0, 1])
        let threshold = Similarity.distance(a, b) * 1.05
        XCTAssertGreaterThan(Similarity.distance(a, c), threshold)
        let result = Similarity.assign([a, b, c, far], bestFirst: [0, 1, 2, 3], threshold: threshold)
        XCTAssertEqual(result, [1: 0])
    }

    func testBestCopyIsKept() {
        let a = unit([1, 0]), b = unit([1, 0.05])
        XCTAssertEqual(Similarity.assign([a, b], bestFirst: [1, 0], threshold: 0.2), [0: 1])
    }

    func testMatchesTheClosestKeptCopy() {
        let a = unit([1, 0]), b = unit([0.8, 0.6]), c = unit([0.85, 0.5])
        // c is within reach of both kept copies a and b, and goes with the nearer one, b.
        XCTAssertEqual(Similarity.assign([a, b, c], bestFirst: [0, 1, 2], threshold: 0.6), [2: 1])
    }
}
