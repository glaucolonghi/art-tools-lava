import XCTest
@testable import LavaStudio

final class EngineTests: XCTestCase {
    private func gradient(_ w: Int = 64, _ h: Int = 48) -> PixelImage {
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            rgba[i] = UInt8(x * 255 / (w - 1)); rgba[i + 1] = UInt8(y * 255 / (h - 1)); rgba[i + 2] = 90
        } }
        return PixelImage(width: w, height: h, rgba: rgba)
    }

    func testNotanIsTwoValues() {
        let r = NotanEngine.render(gradient(), NotanSettings())
        XCTAssertTrue(Set(stride(from: 0, to: r.image.rgba.count, by: 4).map { r.image.rgba[$0] }).isSubset(of: [0, 255]))
        XCTAssertGreaterThan(r.dark, 0); XCTAssertLessThan(r.dark, 1)
    }

    func testRedesignsRender() {
        for design in NotanDesign.allCases {
            var s = NotanSettings(); s.design = design
            let r = NotanEngine.render(gradient(), s)
            XCTAssertEqual(r.image.rgba.count, 64 * 48 * 4)
        }
    }

    func testMunsellValueEnds() {
        XCTAssertEqual(ColorScience.munsellValue([255, 255, 255]), 10, accuracy: 0.15)
        XCTAssertEqual(ColorScience.munsellValue([0, 0, 0]), 0, accuracy: 0.05)
    }

    func testBreakdownCoverageSumsTo100() {
        let b = ColorEngine.breakdown(gradient(), count: 6)
        XCTAssertLessThanOrEqual(b.groups.count, 6)
        XCTAssertEqual(b.groups.reduce(0) { $0 + $1.coverage }, 100, accuracy: 0.01)
    }

    func testValueSteps() {
        let (_, bands) = ColorEngine.valueSteps(gradient(), steps: 4, blur: 1)
        XCTAssertEqual(bands.count, 4)
        XCTAssertEqual(bands.reduce(0) { $0 + $1.coverage }, 100, accuracy: 0.01)
    }

    func testSimplifyKeepsSize() {
        for mode in ColorEngine.SimplifyMode.allCases {
            let out = ColorEngine.simplify(gradient(), mode: mode, amount: 10, colors: 4)
            XCTAssertEqual(out.rgba.count, 64 * 48 * 4)
        }
    }

    func testPaintMixerFindsRecipe() {
        let recipe = PaintMixer.shared.recipe(for: [214, 165, 125], owned: PaintMixer.defaultOwned)
        XCTAssertNotNil(recipe)
        XCTAssertLessThan(recipe?.deltaE ?? 99, 10)
    }

    func testMunsellReferenceLoads() {
        XCTAssertNotNil(MunsellReference.shared?.nearest([128, 128, 128]))
    }
}
