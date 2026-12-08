import XCTest
@testable import CopistaKit

/// Glass weights are not paper: «O Lavrador na Grande-Alemanha», held flat with glass weights, came out turned 4° to
/// 9° (34° once), its folds 17 to 370 px off, and eleven pages cut. On the real photographs (`RealPhotos`), read only;
/// skipped without them. The folds were read by hand on the crease, zoomed.
final class GlassWeightTests: XCTestCase {
    static let scan = RealPhotos.folder("o-lavrador-na-grande-alemanha/originals")

    /// The capture, the crease read by hand at two heights (y, x, y, x).
    static let creases: [(String, [Double])] = [
        ("c0014", [873, 2503, 2192, 2517]), ("c0018", [880, 2476, 2200, 2476]), ("c0023", [880, 2427, 2199, 2427]),
        ("c0025", [881, 2390, 2213, 2379]), ("c0026", [869, 2386, 2209, 2370]), ("c0027", [900, 2381, 2223, 2370]),
    ]

    func testTheFoldIsTheCreaseAndTheBookIsNotTurned() throws {
        for (id, c) in Self.creases {
            let path = Self.scan + id + ".jpg"
            guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("not here: \(path)") }
            let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
            let made = CapturePipeline(dewarper: nil).makePages(from: photo, mode: .spread)
            let layout = try XCTUnwrap(made.layout, id)
            XCTAssertLessThan(abs(made.straightened ?? 0), 1.5, "\(id): turned \(made.straightened ?? 0)°")
            let fold = try XCTUnwrap(layout.drawn(straightenedBy: made.straightened, width: photo.width, height: photo.height).fold)
            let y = (c[0] + c[2]) / 2
            func x(_ a: CGPoint, _ b: CGPoint) -> Double { a.x + (b.x - a.x) * (y - a.y) / (b.y - a.y) }
            let truth = c[1] + (c[3] - c[1]) * (y - c[0]) / (c[2] - c[0])
            XCTAssertEqual(x(fold.top, fold.bottom), truth, accuracy: 15, id)
            XCTAssertEqual(made.pages.count, 2, id)
        }
    }

    /// The glass on the sides is not paper: the book's box stays within the book (its side lines, 40 px).
    func testTheBoxIsTheBookNotTheGlass() throws {
        let path = Self.scan + "c0025.jpg"
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("not here: \(path)") }
        let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
        let layout = try XCTUnwrap(PageLayoutDetector.detect(in: photo, expectGutter: true))
        // By hand: the book from x 799–810 to 3788–3827; the glasses reach 380 px beyond each side.
        XCTAssertEqual(layout.paper.minX, 805, accuracy: 40)
        XCTAssertEqual(layout.paper.maxX, 3810, accuracy: 40)
        XCTAssertLessThan(abs(layout.tiltDegrees ?? 0), 1.5)
    }

    /// Two glass weights standing on the page edges are not a ruler's ends. Their rims join the book's region on both
    /// sides of its middle rows, and the sides measured there by least squares lay outside the book: the book's own
    /// rows above or below the glasses were then «off both sides», straight, and under a fifth of the height, and were
    /// taken off as a ruler (c0032 of «Cultura do Tomateiro», an open book under two glasses: the top 42 rows of the
    /// analysis picture, page numbers and first line, gone from the cut). The book's box stays the book's, whatever
    /// the heights of the glasses (on this picture, 18 of 192 such scenes lost 46 to 114 px at the top or the bottom).
    func testTheBookBesideTwoGlassesIsNotARuler() throws {
        let paper = CGRect(x: 400, y: 480, width: 780, height: 580)
        // (the left glass's centre, the right one's, the radius as a fraction of the width): the first four lost the
        // top or the bottom; the last two were found whole before, and stay so.
        let scenes: [(Double, Double, Double)] = [(760, 840, 0.08), (840, 760, 0.07), (720, 760, 0.08), (760, 920, 0.08),
                                                  (770, 770, 0.08), (800, 800, 0.1)]
        for (left, right, radius) in scenes {
            let image = Self.bookUnderTwoGlasses(paper: paper, glassesAt: (left, right), radius: radius)
            let found = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: false), "\(left), \(right)")
            let box = found.corners.points
            XCTAssertEqual(box.map(\.y).min()!, paper.minY, accuracy: 12, "\(left), \(right), \(radius): the top")
            XCTAssertEqual(box.map(\.y).max()!, paper.maxY, accuracy: 12, "\(left), \(right), \(radius): the bottom")
            XCTAssertEqual(box.map(\.x).min()!, paper.minX, accuracy: 12, "\(left), \(right), \(radius): the left side")
            XCTAssertEqual(box.map(\.x).max()!, paper.maxX, accuracy: 12, "\(left), \(right), \(radius): the right side")
        }
        // Turned a little, as a book laid by hand lies (c0033 and c0036 lay at 0.3° and 0.2°): the outline is then
        // found along the book's sides, on the region with the glasses and without them, and the smaller kept; on the
        // region with them, the turned rows' ends are centred on the book, negative on its left, and the glasses were
        // not seen standing out: the book's rows above them went as a ruler again (45 to 112 px).
        let turnedScenes: [(Double, Double, Double, Double)] = [(0.3, 760, 840, 0.08), (-0.4, 840, 760, 0.07),
                                                                (0.7, 720, 760, 0.08), (1.2, 760, 920, 0.08), (0.5, 770, 770, 0.08)]
        for (degrees, left, right, radius) in turnedScenes {
            let what = "\(left), \(right), \(radius), turned \(degrees)°"
            let image = try XCTUnwrap(Self.bookUnderTwoGlasses(paper: paper, glassesAt: (left, right), radius: radius)
                .rotated(byDegrees: degrees))
            let found = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: false), what)
            let expected = Quad(rect: paper).mapped { $0.turned(byDegrees: degrees, about: CGPoint(x: 800, y: 600)) }
            for (corner, wanted) in zip(found.corners.points, expected.points) {
                XCTAssertLessThan(hypot(corner.x - wanted.x, corner.y - wanted.y), 12, what)
            }
        }
    }

    /// An open book on the black mat (bright paper, lines of text, the fold), and a glass weight on each side, standing
    /// on the page edge at the height given: a bright rim, the mat seen through it beside the book, the page under it.
    static func bookUnderTwoGlasses(paper: CGRect, glassesAt heights: (Double, Double), radius: Double) -> PixelImage {
        let w = 1600, h = 1200
        var image = TestImages.gray(width: w, height: h, value: 20)
        TestImages.fill(&image, paper, value: 225)
        let fold = Int(paper.midX)
        var y = Int(paper.minY) + 40
        while y < Int(paper.maxY) - 40 {
            TestImages.fill(&image, CGRect(x: Int(paper.minX) + 40, y: y, width: fold - 80 - Int(paper.minX), height: 6), value: 60)
            TestImages.fill(&image, CGRect(x: fold + 40, y: y, width: Int(paper.maxX) - 80 - fold, height: 6), value: 60)
            y += 18
        }
        TestImages.fill(&image, CGRect(x: fold - 4, y: Int(paper.minY), width: 8, height: Int(paper.height)), value: 110)
        let r = radius * Double(w)
        for (cx, cy) in [(paper.minX - 0.4 * r, heights.0), (paper.maxX + 0.4 * r, heights.1)] {
            for y in max(0, Int(cy - r))...min(h - 1, Int(cy + r)) {
                for x in max(0, Int(cx - r))...min(w - 1, Int(cx + r)) {
                    let d = hypot(Double(x) - cx, Double(y) - cy)
                    guard d <= r else { continue }
                    let i = (y * w + x) * 4
                    let rim = d > 0.75 * r || d < 0.15 * r
                    // Inside the rim, the mat beside the book shows through, a little lighter; the page stays.
                    guard rim || image.data[i] == 20 else { continue }
                    let value: UInt8 = rim ? 235 : 60
                    image.data[i] = value; image.data[i + 1] = value; image.data[i + 2] = value
                }
            }
        }
        return image
    }
}
