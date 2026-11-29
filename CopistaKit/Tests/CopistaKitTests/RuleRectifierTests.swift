import CoreGraphics
import XCTest
@testable import CopistaKit

/// The flattened page squared by its printed rules (RuleRectifier), on drawn tables with known
/// distortions.
final class RuleRectifierTests: XCTestCase {
    /// Draws a straight dark line `width` pixels thick from `a` to `b`.
    private func line(_ image: inout PixelImage, _ a: CGPoint, _ b: CGPoint, width: Double = 4, value: UInt8 = 30) {
        let r = width / 2
        let x0 = max(0, Int(min(a.x, b.x) - r - 1)), x1 = min(image.width - 1, Int(max(a.x, b.x) + r + 1))
        let y0 = max(0, Int(min(a.y, b.y) - r - 1)), y1 = min(image.height - 1, Int(max(a.y, b.y) + r + 1))
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), len2 = dx * dx + dy * dy
        for y in y0...y1 {
            for x in x0...x1 {
                let px = Double(x) + 0.5 - Double(a.x), py = Double(y) + 0.5 - Double(a.y)
                let t = max(0, min(1, (px * dx + py * dy) / len2))
                guard hypot(px - t * dx, py - t * dy) <= r else { continue }
                let o = (y * image.width + x) * 4
                image.data[o] = value; image.data[o + 1] = value; image.data[o + 2] = value
            }
        }
    }

    /// A page with a ruled table (`columns` × `rows` cells between x 200–1000 and y 220–1420 on the printed page),
    /// printed through `distortion` (a map from the printed page to the picture; lines stay lines under a
    /// projective one), and some "text" in the cells' first row.
    private func tablePage(columns: Int = 5, rows: Int = 12, distortion: (CGPoint) -> CGPoint = { $0 }) -> PixelImage {
        var page = TestImages.gray(width: 1200, height: 1640, value: 236)
        let left = 200.0, right = 1000.0, top = 220.0, bottom = 1420.0
        for i in 0...columns {
            let x = left + (right - left) * Double(i) / Double(columns)
            line(&page, distortion(CGPoint(x: x, y: top)), distortion(CGPoint(x: x, y: bottom)))
        }
        for j in 0...rows {
            let y = top + (bottom - top) * Double(j) / Double(rows)
            line(&page, distortion(CGPoint(x: left, y: y)), distortion(CGPoint(x: right, y: y)))
        }
        // short strokes of "letters" (shorter than a band, they are no rules)
        for k in 0..<30 {
            let p = distortion(CGPoint(x: left + 20 + Double(k) * 25, y: top + 40))
            line(&page, p, CGPoint(x: p.x, y: p.y + 18), width: 3)
        }
        return page
    }

    /// The largest lean between rules of one family, and how far the two families are from square, in degrees.
    private func squareness(_ page: PixelImage) -> (vertical: Double, horizontal: Double, square: Double) {
        let v = RuleRectifier.rules(in: page, vertical: true, minimumSpan: 0.5)
        let h = RuleRectifier.rules(in: page, vertical: false, minimumSpan: 0.5)
        guard v.count >= 2, h.count >= 2 else { return (.infinity, .infinity, .infinity) }
        let va = v.map(\.degrees), ha = h.map(\.degrees)
        let mean = { (a: [Double]) in a.reduce(0, +) / Double(a.count) }
        // A vertical rule turned clockwise leans its bottom to the left (negative), a horizontal one its right end
        // down (positive): square, the two cancel.
        return (va.max()! - va.min()!, ha.max()! - ha.min()!, abs(mean(va) + mean(ha)))
    }

    func testHomographyMapsTheFourCorners() throws {
        let from = [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 100), CGPoint(x: 0, y: 100)]
        let to = [CGPoint(x: 3, y: 2), CGPoint(x: 104, y: -1), CGPoint(x: 120, y: 130), CGPoint(x: -2, y: 101)]
        let h = try XCTUnwrap(Homography(from: from, to: to))
        for (a, b) in zip(from, to) {
            let p = h.apply(a)
            XCTAssertEqual(Double(p.x), Double(b.x), accuracy: 1e-6)
            XCTAssertEqual(Double(p.y), Double(b.y), accuracy: 1e-6)
        }
    }

    func testFindsTheRulesOfATable() {
        let page = tablePage()
        XCTAssertEqual(RuleRectifier.rules(in: page, vertical: true, minimumSpan: 0.5).count, 6)
        XCTAssertEqual(RuleRectifier.rules(in: page, vertical: false, minimumSpan: 0.5).count, 13)
    }

    /// The table of p. 42 of «A Horta Familiar» as it came out before 0.2.2: the corner at the spine pulled down and
    /// out, about 2°. Squared, every rule is within 0.25° of square.
    func testATrapezoidTableIsSquared() throws {
        let from = [CGPoint(x: 200, y: 220), CGPoint(x: 1000, y: 220), CGPoint(x: 1000, y: 1420), CGPoint(x: 200, y: 1420)]
        let to = [CGPoint(x: 200, y: 222), CGPoint(x: 1000, y: 212), CGPoint(x: 1035, y: 1450), CGPoint(x: 199, y: 1420)]
        let distortion = try XCTUnwrap(Homography(from: from, to: to))
        let page = tablePage(distortion: distortion.apply)
        let before = squareness(page)
        XCTAssertGreaterThan(before.vertical, 1.5)
        XCTAssertGreaterThan(before.horizontal, 1.5)
        let correction = try XCTUnwrap(RuleRectifier.correction(for: page))
        XCTAssertGreaterThan(correction.worstBefore, 1)
        XCTAssertLessThanOrEqual(correction.worstAfter, 0.1)
        let squared = RuleRectifier.rectify(page)
        XCTAssertEqual(squared.width, page.width)
        XCTAssertEqual(squared.height, page.height)
        let after = squareness(squared)
        XCTAssertLessThan(after.vertical, 0.25, "vertical rules \(after.vertical)°")
        XCTAssertLessThan(after.horizontal, 0.25, "horizontal rules \(after.horizontal)°")
        XCTAssertLessThan(after.square, 0.25)
        // No dark wedge comes in at the corners: the page's edges are paper.
        for (x, y) in [(0, 0), (1199, 0), (1199, 1639), (0, 1639)] {
            XCTAssertGreaterThan(squared.data[(y * squared.width + x) * 4 + 1], 200)
        }
    }

    /// A table turned on the page as a whole (printed turned, as on p. 44) is square already: it is left turned, and
    /// the page untouched.
    func testATurnedSquareTableIsLeftAlone() {
        let angle = 1.3 * Double.pi / 180, c = CGPoint(x: 600, y: 820)
        let turn: (CGPoint) -> CGPoint = { p in
            let dx = Double(p.x - c.x), dy = Double(p.y - c.y)
            return CGPoint(x: Double(c.x) + dx * cos(angle) - dy * sin(angle), y: Double(c.y) + dx * sin(angle) + dy * cos(angle))
        }
        let page = tablePage(distortion: turn)
        XCTAssertNil(RuleRectifier.correction(for: page))
        XCTAssertEqual(RuleRectifier.rectify(page).data, page.data)
    }

    func testAPageWithoutRulesIsGivenBackAsItIs() {
        var page = TestImages.gray(width: 1000, height: 1400, value: 235)
        for y in stride(from: 150, to: 1250, by: 40) {
            TestImages.fill(&page, CGRect(x: 120, y: y, width: 760, height: 14), value: 50)
        }
        XCTAssertNil(RuleRectifier.correction(for: page))
        XCTAssertEqual(RuleRectifier.rectify(page).data, page.data)
    }

    /// Rules that no single perspective squares (the inner ones leaning against the frame, as a curve would leave
    /// them): the page is left as it is.
    func testRulesThatDisagreeAreNotTrusted() {
        var page = TestImages.gray(width: 1200, height: 1640, value: 236)
        // A frame pulled at the bottom right (1.6° and 1.4°).
        line(&page, CGPoint(x: 200, y: 220), CGPoint(x: 1000, y: 220))
        line(&page, CGPoint(x: 200, y: 1420), CGPoint(x: 1030, y: 1450))
        line(&page, CGPoint(x: 200, y: 220), CGPoint(x: 200, y: 1420))
        line(&page, CGPoint(x: 1000, y: 220), CGPoint(x: 1030, y: 1450))
        // Inner rules leaning the other way.
        for x in [400.0, 600.0, 800.0] { line(&page, CGPoint(x: x + 20, y: 220), CGPoint(x: x - 20, y: 1430)) }
        for y in [500.0, 800.0, 1100.0] { line(&page, CGPoint(x: 200, y: y + 15), CGPoint(x: 1010, y: y - 15)) }
        XCTAssertNil(RuleRectifier.correction(for: page))
        XCTAssertEqual(RuleRectifier.rectify(page).data, page.data)
    }

    /// Two long rules of each kind and nothing more (a plain box): nothing to check the frame against, left alone.
    func testABareFrameIsNotEnough() {
        var page = TestImages.gray(width: 1200, height: 1640, value: 236)
        line(&page, CGPoint(x: 200, y: 220), CGPoint(x: 1000, y: 210))
        line(&page, CGPoint(x: 200, y: 1420), CGPoint(x: 1030, y: 1450))
        line(&page, CGPoint(x: 200, y: 220), CGPoint(x: 200, y: 1420))
        line(&page, CGPoint(x: 1000, y: 210), CGPoint(x: 1030, y: 1450))
        XCTAssertNil(RuleRectifier.correction(for: page))
    }
}
