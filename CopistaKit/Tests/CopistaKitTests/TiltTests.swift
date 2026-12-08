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

    // MARK: - A cover turned far from straight, and the lamp's light beside it

    private let coverCentre = CGPoint(x: 800, y: 600)
    private let coverSize = CGSize(width: 480, height: 740)

    /// A cover lying on `image`, turned by `degrees` (clockwise on the picture) about `centre`: its pixels painted, and
    /// its four corners. With `lowerHalf`, its lower half at that level (a cover printed darker below).
    private func layCover(on image: inout PixelImage, centre: CGPoint, size: CGSize, degrees: Double,
                          value: UInt8 = 170, lowerHalf: UInt8? = nil) -> Quad {
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        let reach = Int(hypot(size.width, size.height) / 2) + 2
        for y in max(0, Int(centre.y) - reach)..<min(image.height, Int(centre.y) + reach) {
            for x in max(0, Int(centre.x) - reach)..<min(image.width, Int(centre.x) + reach) {
                // The pixel's centre, turned back.
                let dx = Double(x) + 0.5 - centre.x, dy = Double(y) + 0.5 - centre.y
                let down = -dx * s + dy * c
                guard abs(dx * c + dy * s) <= size.width / 2, abs(down) <= size.height / 2 else { continue }
                let level = down > 0 ? lowerHalf ?? value : value
                let i = (y * image.width + x) * 4
                image.data[i] = level; image.data[i + 1] = level; image.data[i + 2] = level
            }
        }
        let box = CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height)
        return Quad(rect: box).mapped { $0.turned(byDegrees: degrees, about: centre) }
    }

    /// The mat with a lamp's light on it, as a lamp beside the scanner lights it: a soft band from the top of the
    /// picture down, fading, and lighter where the cover's top lies than the level the mat is first cut at (the mat at
    /// 20, the band to 55; with a cover at 170, that level is 42). `light`: how far over the mat the band rises.
    private func matUnderTheLamp(width w: Int = 1600, height h: Int = 1200, bandAt middle: Double,
                                 light: Double = 35) -> PixelImage {
        var image = PixelImage(width: w, height: h)
        for y in 0..<h {
            for x in 0..<w {
                let u = (Double(x) - middle) / 330
                let level = UInt8(20 + light * exp(-u * u) * (1 - 0.6 * Double(y) / Double(h)))
                let i = (y * w + x) * 4
                image.data[i] = level; image.data[i + 1] = level; image.data[i + 2] = level; image.data[i + 3] = 255
            }
        }
        return image
    }

    /// What the live view and the cut make of a cover of `coverSize` lying on `image` along `truth`, tilted by `degrees`.
    private func assertCoverIsFound(on image: PixelImage, truth: Quad, degrees: Double, file: StaticString = #filePath,
                                    line: UInt = #line) throws {
        // The photograph: a book, its tilt, its outline (within 4 pixels of the picture it is searched on).
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(image), "\(degrees)°: the empty mat", file: file, line: line)
        let found = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: false), "\(degrees)°", file: file, line: line)
        XCTAssertEqual(found.tiltDegrees ?? 0, degrees, accuracy: 0.3, "\(degrees)°: the tilt", file: file, line: line)
        assertClose(found.corners.points, truth.points, within: 8, "photograph, \(degrees)°", file: file, line: line)
        // Live: the analysis picture (320 wide, 5 pixels of the frame each), as FrameHub finds it.
        let analysis = FrameSampler.sample(image)
        let gray = GrayImage(width: analysis.width, height: analysis.height, data: analysis.pixels)
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(inGray: gray), "live, \(degrees)°: the empty mat", file: file, line: line)
        let live = try XCTUnwrap(PageLayoutDetector.detect(inGray: gray, expectGutter: true), "live, \(degrees)°", file: file, line: line)
        let f = Double(image.width) / Double(analysis.width)
        assertClose(live.corners.points.map { CGPoint(x: $0.x * f, y: $0.y * f) }, truth.points, within: 2.5 * f,
                    "live, \(degrees)°", file: file, line: line)
        // A single page in the automatic mode, the app's, and the cover's size.
        let pipeline = CapturePipeline(dewarper: nil)
        XCTAssertEqual(pipeline.resolve(.auto, for: image), .single, "\(degrees)°: the mode", file: file, line: line)
        let made = pipeline.makePages(from: image, mode: .auto)
        XCTAssertEqual(made.notes, [], "\(degrees)°", file: file, line: line)
        let page = try XCTUnwrap(made.pages.first?.image, "\(degrees)°", file: file, line: line)
        XCTAssertEqual(Double(page.width), coverSize.width, accuracy: 12, "\(degrees)°: the page's width", file: file, line: line)
        XCTAssertEqual(Double(page.height), coverSize.height, accuracy: 12, "\(degrees)°: the page's height", file: file, line: line)
    }

    /// A cover turned far from straight is found, along its own sides. No row of its upright box is covered to three
    /// quarters, so the box lost every row, or kept a strip: a cover lying at 20° was «the empty mat» (nothing outlined,
    /// and the photograph kept whole), and at 20° and 45° a strip was taken for an open book and cut in two.
    func testACoverTurnedFarFromStraightIsFound() throws {
        for degrees in [17.0, 20, -25, 30, 40, -44] {
            var image = TestImages.gray(width: 1600, height: 1200, value: 20)
            let truth = layCover(on: &image, centre: coverCentre, size: coverSize, degrees: degrees)
            try assertCoverIsFound(on: image, truth: truth, degrees: degrees)
        }
    }

    /// The lamp's light on the mat is no part of a tilted cover. It joins the cover's region at the level the mat is
    /// first cut at, and whole rows take it off a cover lying straight only: on a tilted one the outline kept a wedge
    /// of lit mat above the top edge and the band bent the tilt (the live outline of a cover lying at 3.7° was drawn at
    /// 2.2°, a corner 55 px off; the cut was 26 px off at 5°, 85 px at 20°). The cover is found above that light.
    func testTheLampsLightIsNoPartOfATiltedCover() throws {
        for degrees in [0.0, 2, 3.7, -5, 10, -15, 20, -30] {
            var image = matUnderTheLamp(bandAt: coverCentre.x - 60)
            let truth = layCover(on: &image, centre: coverCentre, size: coverSize, degrees: degrees)
            try assertCoverIsFound(on: image, truth: truth, degrees: degrees)
        }
    }

    /// The darker half of a cover is not the lamp's light. Beside a strong lamp, the level at which the light is gone
    /// is above the cover's darker lower half too, and what is left there is its lighter half alone, with sharp sides:
    /// it would pass for the whole cover, and the cover be cut in half. The darker half ends in a straight edge of its
    /// own, parallel to the lighter half's side, and the cover stays whole (`onlyLight`).
    func testTheDarkerHalfOfACoverIsNotTheLampsLight() throws {
        let scenes: [(lowerHalf: UInt8, light: Double, degrees: Double)] = [(75, 60, 0), (75, 60, 5), (75, 60, 20), (62, 35, 20)]
        for scene in scenes {
            var image = matUnderTheLamp(bandAt: coverCentre.x - 60, light: scene.light)
            _ = layCover(on: &image, centre: coverCentre, size: coverSize, degrees: scene.degrees, lowerHalf: scene.lowerHalf)
            let found = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: false), "\(scene)")
            XCTAssertGreaterThan(found.corners.height, 0.9 * coverSize.height, "\(scene): the photograph")
            let analysis = FrameSampler.sample(image)
            let gray = GrayImage(width: analysis.width, height: analysis.height, data: analysis.pixels)
            let live = try XCTUnwrap(PageLayoutDetector.detect(inGray: gray, expectGutter: true), "live, \(scene)")
            let f = Double(image.width) / Double(analysis.width)
            XCTAssertGreaterThan(live.corners.height * f, 0.9 * coverSize.height, "\(scene): live")
        }
    }
}
