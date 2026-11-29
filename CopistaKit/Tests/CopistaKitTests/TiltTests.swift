import CoreGraphics
import XCTest
@testable import CopistaKit

/// A book lying tilted: the tilt is measured from the paper, and an open book is turned straight before it is cut.
final class TiltTests: XCTestCase {
    private let paper = CGRect(x: 250, y: 200, width: 1100, height: 800)

    func testTiltIsMeasuredFromThePaper() throws {
        let straight = TestImages.openBook(paper: paper, gutterX: 800)
        let level = try XCTUnwrap(PageLayoutDetector.detect(in: straight, expectGutter: true)?.tiltDegrees)
        XCTAssertEqual(level, 0, accuracy: 0.2)
        for degrees in [3.0, -2.5, 10, -14] {
            let tilted = try XCTUnwrap(straight.rotated(byDegrees: degrees))
            let tilt = try XCTUnwrap(PageLayoutDetector.detect(in: tilted, expectGutter: true)?.tiltDegrees)
            XCTAssertEqual(tilt, degrees, accuracy: 0.3, "turned \(degrees)°")
        }
    }

    func testOpenBookIsStraightenedBeforeItIsCut() throws {
        let pipeline = CapturePipeline(dewarper: nil)
        let straight = TestImages.openBook(paper: paper, gutterX: 800)
        let tilted = try XCTUnwrap(straight.rotated(byDegrees: 3))
        let level = pipeline.makePages(from: straight, mode: .spread)
        let turned = pipeline.makePages(from: tilted, mode: .spread)
        XCTAssertNil(level.straightened, "a straight book is cut as it lies")
        XCTAssertEqual(try XCTUnwrap(turned.straightened), 3, accuracy: 0.3)
        XCTAssertEqual(turned.pages.count, 2)
        // The pages come out the size of the straight book's, within a few per cent.
        for (a, b) in zip(level.pages, turned.pages) {
            XCTAssertEqual(Double(b.image.width), Double(a.image.width), accuracy: Double(a.image.width) * 0.04)
            XCTAssertEqual(Double(b.image.height), Double(a.image.height), accuracy: Double(a.image.height) * 0.04)
        }
        XCTAssertEqual(pipeline.resolve(.auto, for: tilted), .spread, "the automatic mode still sees an open book")
    }

    /// The outline drawn on the live picture follows the paper as it lies, showing its tilt: its corners and its fold
    /// are where those of the straight book go when the picture is turned, +3° and −3°, so the sign of the angle is
    /// checked too. Found as the live view finds it, on the small
    /// analysis picture, and as a photograph is cut, at full size.
    func testOutlineFollowsTheTilt() throws {
        let straight = TestImages.openBook(paper: paper, gutterX: 800)
        let centre = CGPoint(x: 800, y: 600)
        for degrees in [3.0, -3.0] {
            let tilted = try XCTUnwrap(straight.rotated(byDegrees: degrees))
            let truth = Quad(rect: paper).mapped { $0.turned(byDegrees: degrees, about: centre) }
            let foldTruth = [CGPoint(x: 800, y: paper.minY), CGPoint(x: 800, y: paper.maxY)]
                .map { $0.turned(byDegrees: degrees, about: centre) }

            // Live: the analysis picture (320 wide, 5 pixels of the frame each), as FrameHub finds it.
            let analysis = FrameSampler.sample(tilted)
            let gray = GrayImage(width: analysis.width, height: analysis.height, data: analysis.pixels)
            let live = try XCTUnwrap(PageLayoutDetector.detect(inGray: gray, expectGutter: true))
            let f = Double(tilted.width) / Double(analysis.width)
            let liveCorners = try XCTUnwrap(live.outline, "a tilted book has an outline").scaled(x: f, y: f)
            assertClose(liveCorners.points, truth.points, within: 2.5 * f, "live, \(degrees)°")
            let liveFold = try XCTUnwrap(live.fold)
            assertClose([liveFold.top, liveFold.bottom].map { CGPoint(x: $0.x * f, y: $0.y * f) }, foldTruth,
                        within: 3 * f, "live fold, \(degrees)°")

            // A photograph: at full size.
            let found = try XCTUnwrap(PageLayoutDetector.detect(in: tilted, expectGutter: true))
            assertClose(try XCTUnwrap(found.outline).points, truth.points, within: 6, "photograph, \(degrees)°")
        }
        let level = try XCTUnwrap(PageLayoutDetector.detect(in: straight, expectGutter: true))
        XCTAssertNil(level.outline, "a straight book is its box")
    }

    /// The inspector draws the cut on the photograph as it was taken; an open book was cut from the photograph turned
    /// straight, so its outline is turned back onto the original.
    func testInspectorOutlineIsTurnedBackOntoThePhotograph() throws {
        let straight = TestImages.openBook(paper: paper, gutterX: 800)
        let centre = CGPoint(x: 800, y: 600)
        for degrees in [3.0, -3.0] {
            let tilted = try XCTUnwrap(straight.rotated(byDegrees: degrees))
            let made = CapturePipeline(dewarper: nil).makePages(from: tilted, mode: .spread)
            let layout = try XCTUnwrap(made.layout)
            let drawn = layout.drawn(straightenedBy: made.straightened, width: tilted.width, height: tilted.height)
            let truth = Quad(rect: paper).mapped { $0.turned(byDegrees: degrees, about: centre) }
            assertClose(drawn.corners.points, truth.points, within: 8, "corners, \(degrees)°")
            let fold = try XCTUnwrap(drawn.fold)
            assertClose([fold.top, fold.bottom],
                        [CGPoint(x: 800, y: paper.minY), CGPoint(x: 800, y: paper.maxY)].map { $0.turned(byDegrees: degrees, about: centre) },
                        within: 8, "fold, \(degrees)°")
        }
    }

    private func assertClose(_ found: [CGPoint], _ expected: [CGPoint], within tolerance: Double, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(found.count, expected.count, message, file: file, line: line)
        for (i, (a, b)) in zip(found, expected).enumerated() {
            XCTAssertLessThanOrEqual(hypot(a.x - b.x, a.y - b.y), tolerance,
                                     "\(message): point \(i) at \(a), expected \(b)", file: file, line: line)
        }
    }

    func testBeyondFifteenDegreesTheBookIsNotTurned() throws {
        let tilted = try XCTUnwrap(TestImages.openBook(paper: paper, gutterX: 800).rotated(byDegrees: 20))
        let tilt = try XCTUnwrap(PageLayoutDetector.detect(in: tilted, expectGutter: true)?.tiltDegrees)
        XCTAssertGreaterThan(abs(tilt), CapturePipeline.straighteningLimit, "measured as too tilted")
        XCTAssertNil(CapturePipeline(dewarper: nil).makePages(from: tilted, mode: .spread).straightened)
    }
}
