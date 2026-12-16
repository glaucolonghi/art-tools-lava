import XCTest
@testable import LavaStudio

final class HeadTurnTests: XCTestCase {
    private func evidence(yaw: Double? = nil, features: Bool = false, ears: Bool = false,
                          upper: Bool = false, tallest: Double = 0) -> Tagger.HeadEvidence {
        Tagger.HeadEvidence(faceYaw: yaw, faceFeatures: features, ears: ears, upperBody: upper, tallestHuman: tallest)
    }

    func testFaceYawGivesTheTurn() throws {
        XCTAssertEqual(try XCTUnwrap(Tagger.headTurn(evidence(yaw: 0))), 0, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(Tagger.headTurn(evidence(yaw: -.pi / 4))), 45, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(Tagger.headTurn(evidence(yaw: .pi / 2))), 90, accuracy: 0.01)
        XCTAssertEqual(Tagger.headTurn(evidence(yaw: 2.5)), 90)
    }

    func testNoFaceTurnsFurtherTheLessWeSee() {
        XCTAssertEqual(Tagger.headTurn(evidence(features: true)), 90)
        XCTAssertEqual(Tagger.headTurn(evidence(features: true, ears: true)), 90)
        var both = evidence(features: true)
        both.bothEyes = true
        XCTAssertEqual(Tagger.headTurn(both), 40)
        both.bothEars = true
        XCTAssertEqual(Tagger.headTurn(both), 15)
        XCTAssertEqual(Tagger.headTurn(evidence(ears: true, upper: true)), 135)
        XCTAssertEqual(Tagger.headTurn(evidence(upper: true)), 180)
        XCTAssertEqual(Tagger.headTurn(evidence(tallest: 0.6)), 180)
        XCTAssertNil(Tagger.headTurn(evidence(tallest: 0.2)))
    }

    func testBackViewSetting() {
        XCTAssertTrue(Tagger.isBackView(headTurn: 180, personSubject: true, fullBody: false, from: 120))
        XCTAssertTrue(Tagger.isBackView(headTurn: 135, personSubject: true, fullBody: false, from: 120))
        XCTAssertFalse(Tagger.isBackView(headTurn: 135, personSubject: true, fullBody: false, from: 150))
        XCTAssertFalse(Tagger.isBackView(headTurn: 90, personSubject: true, fullBody: false, from: 120))
        XCTAssertTrue(Tagger.isBackView(headTurn: 90, personSubject: true, fullBody: false, from: 90))
        // Off, a full figure, or a person who isn't the subject: never.
        XCTAssertFalse(Tagger.isBackView(headTurn: 180, personSubject: true, fullBody: false, from: 190))
        XCTAssertFalse(Tagger.isBackView(headTurn: 180, personSubject: true, fullBody: true, from: 120))
        XCTAssertFalse(Tagger.isBackView(headTurn: 180, personSubject: false, fullBody: false, from: 120))
        XCTAssertFalse(Tagger.isBackView(headTurn: nil, personSubject: true, fullBody: false, from: 90))
    }

    func testTurnTags() {
        XCTAssertEqual(Tagger.turnTag(5), "Front")
        XCTAssertEqual(Tagger.turnTag(30), "Three-quarter")
        XCTAssertEqual(Tagger.turnTag(50), "Three-quarter")
        XCTAssertEqual(Tagger.turnTag(60), "Profile")
        XCTAssertEqual(Tagger.turnTag(90), "Profile")
        XCTAssertEqual(Tagger.turnTag(135), "Lost profile")
        XCTAssertEqual(Tagger.turnTag(180), "Back of head")
    }
}
