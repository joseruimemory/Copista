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
}
