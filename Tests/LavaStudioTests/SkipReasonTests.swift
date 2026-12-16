import XCTest
@testable import LavaStudio

final class SkipReasonTests: XCTestCase {
    private func item(_ tags: [String]) -> RefItem {
        RefItem(path: "/tmp/x.jpg", folderID: UUID(), size: 1, modified: 0, category: .skip, tags: tags)
    }

    func testReasonComesFromTags() {
        XCTAssertEqual(item(["Duplicate"]).skipReason, .duplicate)
        XCTAssertEqual(item(["Back view"]).skipReason, .backView)
        XCTAssertEqual(item(["Back view?"]).skipReason, .backView)
        XCTAssertEqual(item([]).skipReason, .other)
        XCTAssertEqual(item(["Artwork"]).skipReason, .other)
    }
}
