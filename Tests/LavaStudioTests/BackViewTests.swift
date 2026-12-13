import XCTest
@testable import LavaStudio

final class BackViewTests: XCTestCase {
    private func evidence(faces: Int = 0, upper: Bool = true, faceFeatures: Bool = false, fullBody: Bool = false,
                          tallest: Double = 0.6, other: Bool = false) -> Tagger.BackViewEvidence {
        .init(faceCount: faces, upperBody: upper, faceFeatures: faceFeatures, fullBody: fullBody, tallestHuman: tallest, otherSubject: other)
    }

    func testBackOfHeadIsSkipped() {
        XCTAssertEqual(Tagger.backView(evidence()), 0.75)
    }

    func testWeakEvidenceNeedsALook() {
        XCTAssertEqual(Tagger.backView(evidence(upper: false, tallest: 0.5)), 0.6)
        XCTAssertNil(Tagger.backView(evidence(upper: false, tallest: 0.3)))
    }

    func testAnyFaceKeepsIt() {
        XCTAssertNil(Tagger.backView(evidence(faces: 1)))
        XCTAssertNil(Tagger.backView(evidence(faceFeatures: true)))
    }

    func testFullFigureFromBehindStaysFigure() {
        XCTAssertNil(Tagger.backView(evidence(fullBody: true)))
    }

    func testLandscapeOrAnimalIsNotABackView() {
        XCTAssertNil(Tagger.backView(evidence(other: true)))
    }
}
