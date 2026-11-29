import CoreGraphics
import XCTest
@testable import CopistaKit

/// The leaves fanned out beyond a page's outer edge, painted as mat before the dewarper sees the page (LeafFan:
/// p. 66 of «A Horta Familiar» came out with its outer margin leaning 1.8°).
final class LeafFanTests: XCTestCase {
    /// A crop of a left page as on p. 66: mat on the outer 40 columns, then `fan` columns of brighter leaves (with the
    /// thin edges of three of them), then the page itself, darker, with lines of text from x = 520; the page's edge
    /// slanted by `slant` px over the height. A right page is the same picture mirrored.
    private func crop(fan: Int, slant: Double = 0, side: PageSide = .left) -> PixelImage {
        let w = 1600, h = 2000
        var image = TestImages.gray(width: w, height: h, value: 196)
        TestImages.fill(&image, CGRect(x: 0, y: 0, width: 40, height: h), value: 24)
        for y in 0..<h {
            let edge = 40 + fan + Int((slant * Double(y) / Double(h)).rounded())
            for x in 40..<edge {
                let o = (y * w + x) * 4
                let v: UInt8 = [60, 61, 90].contains(x - 40) ? 180 : 224
                image.data[o] = v; image.data[o + 1] = v; image.data[o + 2] = v
            }
        }
        for y in stride(from: 200, to: 1800, by: 46) {
            TestImages.fill(&image, CGRect(x: 520, y: y, width: 900, height: 16), value: 40)
        }
        guard side == .right else { return image }
        var mirrored = image
        for y in 0..<h { for x in 0..<w {
            let s = (y * w + (w - 1 - x)) * 4, d = (y * w + x) * 4
            for c in 0..<3 { mirrored.data[d + c] = image.data[s + c] }
        } }
        return mirrored
    }

    private func luma(_ image: PixelImage, _ x: Int, _ y: Int) -> Int { Int(image.data[(y * image.width + x) * 4 + 1]) }

    func testAWideFanIsFoundAndPaintedOver() throws {
        let page = crop(fan: 200, slant: -20)
        let edge = try XCTUnwrap(LeafFan.topLeafEdge(in: page, side: .left))
        // The page's edge runs from x = 240 at the top to 220 at the bottom.
        XCTAssertEqual(edge.x(at: 0), 240, accuracy: 3)
        XCTAssertEqual(edge.x(at: 2000), 220, accuracy: 3)
        XCTAssertEqual(edge.fanWidth, 190, accuracy: 6)
        let seen = LeafFan.masked(page, side: .left)
        XCTAssertLessThan(luma(seen, 150, 1000), 40, "the fanned leaves are mat")
        XCTAssertLessThan(luma(seen, 225, 1000), 40)
        XCTAssertEqual(luma(seen, 240, 1000), 196, "the page stays")
        XCTAssertEqual(luma(seen, 700, 1000), 196)
    }

    func testARightPageIsReadFromItsRightSide() throws {
        let page = crop(fan: 160, side: .right)
        let edge = try XCTUnwrap(LeafFan.topLeafEdge(in: page, side: .right))
        XCTAssertEqual(edge.x(at: 1000), Double(1599 - 200), accuracy: 3)
        let seen = LeafFan.masked(page, side: .right)
        XCTAssertLessThan(luma(seen, 1500, 1000), 40)
        XCTAssertEqual(luma(seen, 1300, 1000), 196)
    }

    /// The ordinary fore-edge of a book (a few leaves within 25 px): left as it is, the same bytes.
    func testANarrowStackOfLeavesIsLeftAlone() {
        let page = crop(fan: 24)
        XCTAssertNil(LeafFan.topLeafEdge(in: page, side: .left))
        XCTAssertEqual(LeafFan.masked(page, side: .left).data, page.data)
    }

    func testAPlainPageIsLeftAlone() {
        var page = TestImages.gray(width: 1600, height: 2000, value: 200)
        TestImages.fill(&page, CGRect(x: 0, y: 0, width: 40, height: 2000), value: 24)
        for y in stride(from: 200, to: 1800, by: 46) { TestImages.fill(&page, CGRect(x: 300, y: y, width: 1000, height: 16), value: 40) }
        XCTAssertNil(LeafFan.topLeafEdge(in: page, side: .left))
        XCTAssertNil(LeafFan.topLeafEdge(in: page, side: .single))
        XCTAssertEqual(LeafFan.masked(page, side: .left).data, page.data)
    }
}
