import CoreGraphics
import XCTest
@testable import CopistaKit

final class PageLayoutDetectorTests: XCTestCase {
    func testFindsPaperAndGutterAndIgnoresRuler() throws {
        let paper = CGRect(x: 300, y: 200, width: 1000, height: 800)
        let image = TestImages.openBook(paper: paper, gutterX: 820)
        let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: true))
        XCTAssertEqual(layout.paper.minX, paper.minX, accuracy: 4)
        XCTAssertEqual(layout.paper.maxX, paper.maxX, accuracy: 4)
        // the ruler sits above the paper: it must not stretch the paper upwards
        XCTAssertEqual(layout.paper.minY, paper.minY, accuracy: 4)
        XCTAssertEqual(layout.paper.maxY, paper.maxY, accuracy: 4)
        XCTAssertEqual(try XCTUnwrap(layout.gutterX), 820, accuracy: 3)
        // nor the pages: it covers about half of each, in the middle of the book
        for page in [try XCTUnwrap(layout.leftPage), try XCTUnwrap(layout.rightPage)] {
            XCTAssertEqual(page.minY, paper.minY, accuracy: 4)
            XCTAssertEqual(page.maxY, paper.maxY, accuracy: 4)
        }
    }

    /// A cover with a ruler laid against its top, on the mat, the picture's edge cutting the ruler («O Lavrador na
    /// Grande Alemanha» on the scanner, with a ruler wider than it, once came out as a tilted open book in two strips,
    /// the box being the ruler's; the Bilal cover, with a ruler narrower than it, kept the ruler on top).
    /// Wider or narrower, straight or turned with the cover, the ruler is not paper.
    func testRulerAgainstACoverIsNotPaper() throws {
        let cover = CGRect(x: 560, y: 90, width: 480, height: 680)
        for (name, ruler) in [("wider", CGRect(x: 440, y: 0, width: 720, height: 90)),
                              ("narrower", CGRect(x: 600, y: 0, width: 400, height: 90))] {
            for degrees in [0.0, 1.2, -3.0] {
                var image = TestImages.gray(width: 1600, height: 1200, value: 20)
                TestImages.fill(&image, ruler, value: 200)
                TestImages.fill(&image, cover, value: 225)
                TestImages.fill(&image, cover.insetBy(dx: 60, dy: 120), value: 70)   // a dark drawing on the cover
                if degrees != 0 { image = try XCTUnwrap(image.rotated(byDegrees: degrees)) }
                let what = "\(name) ruler, cover turned \(degrees)°"
                let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: true), what)
                XCTAssertEqual(CaptureMode.automatic(for: layout), .single, what)
                XCTAssertEqual(layout.tiltDegrees ?? 0, degrees, accuracy: 0.3, what)
                // The corners the single page is cut along: the cover's, turned with it.
                let centre = CGPoint(x: 800, y: 600)
                let expected = Quad(rect: cover).mapped { $0.turned(byDegrees: degrees, about: centre) }
                for (found, wanted) in zip(layout.corners.points, expected.points) {
                    XCTAssertLessThan(hypot(found.x - wanted.x, found.y - wanted.y), 8, what)
                }
            }
        }
    }

    /// Page 21 of the Cartilha: a photograph printed on the right page, with a dark frame, whose edge
    /// lies inside the search window and fills the middle half of the height, next to a soft fold that shades only the
    /// left page. The mean over the middle half took the frame; the fold is the valley that runs the whole height.
    func testFoldWinsOverTheEdgeOfAPrintedPicture() throws {
        let paper = CGRect(x: 300, y: 200, width: 1000, height: 800)
        var image = TestImages.gray(width: 1600, height: 1200, value: 20)
        TestImages.fill(&image, paper, value: 225)
        // the left page bends down into the fold: darker towards it, then the crease
        for k in 0..<40 {
            TestImages.fill(&image, CGRect(x: 760 + k, y: 200, width: 1, height: 800), value: UInt8(225 - 2 * k))
        }
        TestImages.fill(&image, CGRect(x: 800, y: 200, width: 2, height: 800), value: 120)
        // the photograph: 56 % to 90 % of the width, three fifths of the height, a black frame 6 px wide
        let picture = CGRect(x: 860, y: 360, width: 340, height: 480)
        TestImages.fill(&image, picture, value: 40)
        TestImages.fill(&image, picture.insetBy(dx: 6, dy: 6), value: 110)
        let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: true))
        XCTAssertEqual(try XCTUnwrap(layout.gutterX), 800, accuracy: 3)
    }

    /// A page printed black inside its margins (the edge of the black, dark from top to bottom on one side, once pulled
    /// the fold 159 px to it, and the right page lost 150 px). The fold has paper on both sides; the edge of the black
    /// does not. Printed black up to the fold itself, the fold is still found.
    func testPagePrintedBlackDoesNotPullTheFold() throws {
        let paper = CGRect(x: 300, y: 200, width: 1000, height: 800)
        // Up to the fold, the crease is the black's edge, a few pixels off.
        for (name, black, accuracy) in [("inside its margins", CGRect(x: 860, y: 260, width: 380, height: 680), 3.0),
                                        ("up to the fold", CGRect(x: 823, y: 260, width: 417, height: 680), 10.0)] {
            var image = TestImages.openBook(paper: paper, gutterX: 820)
            TestImages.fill(&image, black, value: 24)
            let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: true), name)
            XCTAssertEqual(try XCTUnwrap(layout.gutterX, name), 820, accuracy: accuracy, name)
            XCTAssertEqual(try XCTUnwrap(layout.rightPage, name).maxX, paper.maxX, accuracy: 4, name)
        }
    }

    /// The inside back cover of the Cartilha: the cover sheet is larger than the block of leaves and
    /// sticks out above and below it, more at its outer corner. The book's box stays the block's; the right page
    /// takes the whole cover, the left page only its leaves, and the crops follow them.
    func testCoverLargerThanTheBlockIsCutWhole() throws {
        let block = CGRect(x: 300, y: 250, width: 1000, height: 700)
        var image = TestImages.gray(width: 1600, height: 1200, value: 20)
        TestImages.fill(&image, block, value: 225)
        // the cover: from the fold at x 800 to its outer edge at 1300, its top rising 60 px and its bottom falling
        // 40 px towards the outer edge (on the Cartilha, 112 and 77 px over a block 2037 px high)
        for x in 800..<1300 {
            let t = Double(x - 800) / 500
            let top = 250 - 60 * t, bottom = 950 + 40 * t
            TestImages.fill(&image, CGRect(x: Double(x), y: top, width: 1, height: bottom - top), value: 215)
        }
        TestImages.fill(&image, CGRect(x: 799, y: 250, width: 3, height: 700), value: 90)   // the crease
        let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: true))
        XCTAssertEqual(try XCTUnwrap(layout.gutterX), 800, accuracy: 3)
        XCTAssertEqual(layout.paper.minY, block.minY, accuracy: 4)
        XCTAssertEqual(layout.paper.maxY, block.maxY, accuracy: 4)
        let left = try XCTUnwrap(layout.leftPage), right = try XCTUnwrap(layout.rightPage)
        XCTAssertEqual(left.minY, block.minY, accuracy: 4)
        XCTAssertEqual(left.maxY, block.maxY, accuracy: 4)
        XCTAssertEqual(left.minX, block.minX, accuracy: 4)
        XCTAssertEqual(right.minY, 190, accuracy: 6)
        XCTAssertEqual(right.maxY, 990, accuracy: 6)
        XCTAssertEqual(right.maxX, block.maxX, accuracy: 4)
        let crops = try XCTUnwrap(layout.pageCrops(imageWidth: 1600, imageHeight: 1200, margin: 40))
        XCTAssertEqual(crops.right.minY, 150, accuracy: 6)
        XCTAssertEqual(crops.right.maxY, 1030, accuracy: 6)
        XCTAssertEqual(crops.left.minY, 210, accuracy: 4)
        XCTAssertEqual(crops.left.maxY, 990, accuracy: 4)
    }

    func testNarrowFoldWinsOverDenseText() throws {
        // A dark block of text right next to the window centre, and a thin fold elsewhere in the window.
        let paper = CGRect(x: 200, y: 150, width: 1200, height: 900)
        var image = TestImages.openBook(paper: paper, gutterX: 860)
        TestImages.fill(&image, CGRect(x: 700, y: 300, width: 90, height: 600), value: 90)
        let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: true))
        XCTAssertEqual(try XCTUnwrap(layout.gutterX), 860, accuracy: 3)
    }

    func testEmptyMatHasNoPaper() {
        var image = TestImages.gray(width: 800, height: 600, value: 25)
        // a little texture, as on a real mat
        for i in stride(from: 0, to: image.data.count, by: 52) { image.data[i] = 35 }
        XCTAssertNil(PageLayoutDetector.detect(in: image, expectGutter: true))
    }

    /// The empty mat (Vision once made a page of it): no page in any mode, the photograph only noted as
    /// «no book found». Not an empty mat: a small book on it, or a sheet filling the picture.
    func testEmptyMatGivesNoPage() throws {
        var mat = TestImages.gray(width: 1600, height: 1200, value: 14)
        // The lamp's light on it, and a pocket knife at its edge.
        TestImages.fill(&mat, CGRect(x: 400, y: 200, width: 800, height: 800), value: 24)
        TestImages.fill(&mat, CGRect(x: 600, y: 400, width: 400, height: 400), value: 32)
        TestImages.fill(&mat, CGRect(x: 0, y: 500, width: 60, height: 110), value: 130)
        XCTAssertTrue(PageLayoutDetector.showsEmptyMat(mat))
        let pipeline = CapturePipeline(dewarper: nil)
        for mode in [CaptureMode.auto, .single, .spread] {
            // Taken by Auto: no page. Taken by hand: never thrown away, the photograph kept whole.
            let made = pipeline.makePages(from: mat, mode: mode, byAuto: true)
            XCTAssertTrue(made.pages.isEmpty, "\(mode)")
            XCTAssertEqual(made.notes, ["page-not-found"], "\(mode)")
            let byHand = pipeline.makePages(from: mat, mode: mode)
            XCTAssertEqual(byHand.pages.count, 1, "\(mode)")
            XCTAssertEqual(byHand.pages.first?.image.width, mat.width, "\(mode)")
            XCTAssertEqual(byHand.notes, ["page-not-found"], "\(mode)")
        }
        var small = mat
        TestImages.fill(&small, CGRect(x: 700, y: 520, width: 260, height: 180), value: 220)
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(small))
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(TestImages.gray(width: 1600, height: 1200, value: 210)))
        // A real photograph of the empty mat: the Cartilha's cover painted out, with the lamp's light and the knife.
        let real = RealPhotos.path("mesa-vazia.jpg")
        guard FileManager.default.fileExists(atPath: real) else { throw XCTSkip("not here: \(real)") }
        let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: real))
        XCTAssertTrue(PageLayoutDetector.showsEmptyMat(photo))
        XCTAssertTrue(pipeline.makePages(from: photo, mode: .auto, byAuto: true).pages.isEmpty)
    }

    func testTheLampsLightOnTheLiftedMatIsNotPaper() throws {
        let mat = TestImages.liftedMat()
        XCTAssertTrue(PageLayoutDetector.showsEmptyMat(mat))
        let pipeline = CapturePipeline(dewarper: nil)
        XCTAssertTrue(pipeline.makePages(from: mat, mode: .auto, byAuto: true).pages.isEmpty)
        // By hand, the photograph kept whole.
        let byHand = pipeline.makePages(from: mat, mode: .auto)
        XCTAssertEqual(byHand.pages.count, 1)
        XCTAssertEqual(byHand.notes, ["page-not-found"])
        // And on the analysis frame of the live view.
        let frame = FrameSampler.sample(mat, targetWidth: 320)
        XCTAssertTrue(PageLayoutDetector.showsEmptyMat(inGray: GrayImage(width: frame.width, height: frame.height, data: frame.pixels)))
        // A real frame of the lifted mat, when the photographs are here (`RealPhotos`).
        let real = RealPhotos.path("mesa/vazia-real.jpg")
        guard FileManager.default.fileExists(atPath: real) else { throw XCTSkip("not here: \(real)") }
        let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: real))
        XCTAssertTrue(PageLayoutDetector.showsEmptyMat(photo))
        XCTAssertTrue(pipeline.makePages(from: photo, mode: .auto, byAuto: true).pages.isEmpty)
    }

    /// What is not the empty mat, though the paper's usual search may miss it: a black cover lying in the lamp's light
    /// (it sends back 1.35 times the mat's light; one region with the band at first, then found above it, with its sharp
    /// edge), a black cover at a book's exposure (22 levels over the mat), and a booklet of 5 × 7 cm (2 % of the picture).
    /// A hand alone is not a book: its outline is no box.
    func testDarkCoversAndBookletsAreBooksAndAHandIsNot() throws {
        let cover = CGRect(x: 560, y: 260, width: 480, height: 660)
        var lit = TestImages.liftedMat()
        for y in Int(cover.minY)..<Int(cover.maxY) {
            for x in Int(cover.minX)..<Int(cover.maxX) {
                let i = (y * lit.width + x) * 4
                for c in 0..<3 { lit.data[i + c] = UInt8(min(255, Double(lit.data[i + c]) * 1.35)) }
            }
        }
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(lit))

        var dark = TestImages.gray(width: 1600, height: 1200, value: 15)
        TestImages.fill(&dark, cover, value: 37)
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(dark))

        var booklet = TestImages.gray(width: 1600, height: 1200, value: 15)
        TestImages.fill(&booklet, CGRect(x: 700, y: 480, width: 170, height: 230), value: 215)
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(booklet))

        var hand = TestImages.gray(width: 1600, height: 1200, value: 15)
        // An arm from the bottom edge, slanting to a palm: a capsule.
        for y in 500..<1200 {
            for x in 600..<1000 {
                let t = max(0, min(1, (Double(y) - 600) / 600))
                let cx = 760 + 120 * (1 - t), r = 60 + 30 * (1 - t)
                guard abs(Double(x) - cx) < r || hypot(Double(x) - 880, Double(y) - 600) < 95 else { continue }
                let i = (y * hand.width + x) * 4
                hand.data[i] = 120; hand.data[i + 1] = 152; hand.data[i + 2] = 206
            }
        }
        XCTAssertTrue(PageLayoutDetector.showsEmptyMat(hand))

        // A very dark cover in the lamp's light: one soft region with the light at first, but its own sides, a little
        // way from the region's, are sharp. A real cover darkened so, when the photographs are here (`RealPhotos`).
        let real = RealPhotos.path("mesa/preta-horta01.jpg")
        guard FileManager.default.fileExists(atPath: real) else { throw XCTSkip("not here: \(real)") }
        let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: real))
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(photo))
        let frame = FrameSampler.sample(photo, targetWidth: 320)
        XCTAssertFalse(PageLayoutDetector.showsEmptyMat(inGray: GrayImage(width: frame.width, height: frame.height, data: frame.pixels)))
        XCTAssertEqual(CapturePipeline(dewarper: nil).makePages(from: photo, mode: .auto, byAuto: true).pages.count, 1)
    }

    func testPageCropsKeepMarginAndOverlapTheFold() throws {
        let layout = PageLayout(paper: CGRect(x: 100, y: 100, width: 800, height: 600), gutterX: 500)
        let crops = try XCTUnwrap(layout.pageCrops(imageWidth: 1000, imageHeight: 800, margin: 40))
        XCTAssertEqual(crops.left.minX, 60)
        XCTAssertEqual(crops.left.maxX, 520)
        XCTAssertEqual(crops.right.minX, 480)
        XCTAssertEqual(crops.right.maxX, 940)
        XCTAssertEqual(crops.left.minY, 60)
        XCTAssertEqual(crops.left.maxY, 740)
        // with its own paper, each page is cut to it
        var own = layout
        own.rightPage = CGRect(x: 500, y: 70, width: 420, height: 650)
        let ownCrops = try XCTUnwrap(own.pageCrops(imageWidth: 1000, imageHeight: 800, margin: 40))
        XCTAssertEqual(ownCrops.left, crops.left)
        XCTAssertEqual(ownCrops.right, CGRect(x: 480, y: 30, width: 480, height: 730))
    }

    func testOtsuSeparatesTwoLevels() {
        var image = TestImages.gray(width: 100, height: 100, value: 30)
        TestImages.fill(&image, CGRect(x: 0, y: 0, width: 50, height: 100), value: 220)
        let t = PageLayoutDetector.otsuThreshold(image.gray())
        XCTAssertGreaterThanOrEqual(t, 30)
        XCTAssertLessThan(t, 220)
    }
}

final class GridRemapTests: XCTestCase {
    func testIdentityGridReproducesTheImage() {
        let image = TestImages.checkerboard(width: 120, height: 90, square: 10)
        let grid = WarpGrid.identity(rows: 45, cols: 31)
        let out = GridRemap.remap(image, through: grid, outputWidth: 120, outputHeight: 90)
        var maxDifference = 0
        for i in stride(from: 0, to: image.data.count, by: 4) {
            maxDifference = max(maxDifference, abs(Int(out.data[i]) - Int(image.data[i])))
        }
        XCTAssertLessThanOrEqual(maxDifference, 1)
    }

    func testIdentityGridNaturalSizeIsTheSourceSize() {
        let size = GridRemap.naturalSize(of: .identity(rows: 45, cols: 31), sourceWidth: 1700, sourceHeight: 2500)
        XCTAssertEqual(size.width, 1700, accuracy: 1)
        XCTAssertEqual(size.height, 2500, accuracy: 1)
    }

    func testBicubicMatchesBilinearOnFlatAreas() {
        let image = TestImages.gray(width: 60, height: 40, value: 128)
        let grid = WarpGrid.identity(rows: 5, cols: 5)
        let a = GridRemap.remap(image, through: grid, outputWidth: 97, outputHeight: 61, interpolation: .bilinear)
        let b = GridRemap.remap(image, through: grid, outputWidth: 97, outputHeight: 61, interpolation: .bicubic)
        XCTAssertEqual(a.data, b.data)
    }

    func testPointsOutsideTheSourceAreBlack() {
        let image = TestImages.gray(width: 20, height: 20, value: 200)
        // every node points far to the left of the image
        let grid = WarpGrid(rows: 2, cols: 2, x: [-3, -3, -3, -3], y: [-1, -1, 1, 1])
        let out = GridRemap.remap(image, through: grid, outputWidth: 10, outputHeight: 10)
        XCTAssertTrue(stride(from: 0, to: out.data.count, by: 4).allSatisfy { out.data[$0] == 0 })
    }
}

final class QualityTests: XCTestCase {
    func testSharpImageScoresHigherThanBlurred() throws {
        let sharp = TestImages.checkerboard(width: 200, height: 200, square: 4)
        let blurred = try XCTUnwrap(sharp.resized(width: 25, height: 25)?.resized(width: 200, height: 200))
        XCTAssertGreaterThan(Quality.sharpness(of: sharp), 4 * Quality.sharpness(of: blurred))
    }

    func testGlareCountsBurntPixels() {
        var image = TestImages.gray(width: 100, height: 100, value: 180)
        TestImages.fill(&image, CGRect(x: 0, y: 0, width: 10, height: 100), value: 255)
        XCTAssertEqual(Quality.glare(of: image), 0.1, accuracy: 0.0001)
    }
}

final class ScaleCalibrationTests: XCTestCase {
    func testA4SheetGivesItsScale() throws {
        // An A4 sheet photographed at exactly 257 pixels per inch.
        let pxPerMM = 257.0 / 25.4
        let quad = Quad(rect: CGRect(x: 100, y: 100, width: 210 * pxPerMM, height: 297 * pxPerMM))
        let m = try XCTUnwrap(ScaleCalibration.measure(quad: quad, sheet: .a4))
        XCTAssertEqual(m.dpi, 257, accuracy: 0.01)
        XCTAssertEqual(m.keystoneDegrees, 0, accuracy: 0.001)
    }

    func testWrongProportionsAreRejected() {
        let quad = Quad(rect: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        XCTAssertNil(ScaleCalibration.measure(quad: quad, sheet: .a4))
    }
}

final class BorderTrimTests: XCTestCase {
    func testRemovesDarkSliversOnTheEdges() {
        // a page with 8 dark rows at the bottom and 13 dark columns on the right, as Vision sometimes leaves
        var page = TestImages.gray(width: 600, height: 800, value: 200)
        TestImages.fill(&page, CGRect(x: 0, y: 792, width: 600, height: 8), value: 15)
        TestImages.fill(&page, CGRect(x: 587, y: 0, width: 13, height: 800), value: 15)
        let rect = BorderTrim.keepRect(for: page)
        XCTAssertEqual(rect.minX, 0)
        XCTAssertEqual(rect.minY, 0)
        // the dark lines plus one transition line
        XCTAssertEqual(rect.maxX, 600 - 14)
        XCTAssertEqual(rect.maxY, 800 - 9)
    }

    func testLeavesCleanPagesAlone() {
        var page = TestImages.gray(width: 300, height: 400, value: 210)
        // a dark picture printed against the edge, over half of its height
        TestImages.fill(&page, CGRect(x: 0, y: 100, width: 100, height: 200), value: 30)
        XCTAssertEqual(BorderTrim.keepRect(for: page), CGRect(x: 0, y: 0, width: 300, height: 400))
    }

    func testRemovesAThinShadowLine() {
        var page = TestImages.gray(width: 400, height: 500, value: 150)
        // one dark-ish line along the top, where the cover met a ruler, partly bright
        TestImages.fill(&page, CGRect(x: 0, y: 0, width: 220, height: 1), value: 40)
        TestImages.fill(&page, CGRect(x: 220, y: 0, width: 180, height: 1), value: 100)
        XCTAssertEqual(BorderTrim.keepRect(for: page).minY, 2)
    }

    func testNeverCutsMoreThanTheLimit() {
        var page = TestImages.gray(width: 200, height: 200, value: 200)
        TestImages.fill(&page, CGRect(x: 0, y: 0, width: 60, height: 200), value: 10)
        let rect = BorderTrim.keepRect(for: page, maxFraction: 0.03)
        XCTAssertEqual(rect.minX, 6)
    }

    /// The inside back cover of the Cartilha: print a few pixels from the fold, with specks of the
    /// crease along the edge. On a right page the edge at the fold (its left one) keeps the print; the outer edge is
    /// cleaned as before, and a crease alone is still taken off.
    func testPrintAtTheFoldIsKept() {
        var page = TestImages.gray(width: 600, height: 800, value: 200)
        for y in stride(from: 0, to: 800, by: 40) {
            TestImages.fill(&page, CGRect(x: 0, y: y, width: 2, height: 3), value: 30)        // the crease, in specks
            TestImages.fill(&page, CGRect(x: 2, y: y + 8, width: 30, height: 20), value: 40) // the first letters
        }
        TestImages.fill(&page, CGRect(x: 597, y: 0, width: 3, height: 40), value: 15)          // mat on the outer edge
        let right = BorderTrim.cleanRect(for: page, maxFraction: 0.05, fold: .right)
        XCTAssertEqual(right.minX, 0)
        XCTAssertLessThan(right.maxX, 597)
        // as a single page, the same edge is cut into the print
        XCTAssertGreaterThan(BorderTrim.cleanRect(for: page, maxFraction: 0.05).minX, 4)
        // the crease without the print next to it
        var crease = TestImages.gray(width: 600, height: 800, value: 200)
        for y in stride(from: 0, to: 800, by: 40) { TestImages.fill(&crease, CGRect(x: 0, y: y, width: 2, height: 3), value: 30) }
        XCTAssertEqual(BorderTrim.cleanRect(for: crease, maxFraction: 0.05, fold: .right).minX, 3)
    }

    func testDarkPagesAreLeftAlone() {
        var page = TestImages.gray(width: 200, height: 300, value: 40)
        TestImages.fill(&page, CGRect(x: 0, y: 0, width: 5, height: 300), value: 5)
        XCTAssertEqual(BorderTrim.keepRect(for: page), CGRect(x: 0, y: 0, width: 200, height: 300))
    }
}

final class QuadRefinerTests: XCTestCase {
    /// A bright sheet, rotated by about 2 degrees, on a dark mat.
    private func sheet(corners: [CGPoint], width: Int = 900, height: Int = 700) -> PixelImage {
        var image = TestImages.gray(width: width, height: height, value: 18)
        func inside(_ x: Double, _ y: Double) -> Bool {
            var sign = 0.0
            for k in 0..<4 {
                let a = corners[k], b = corners[(k + 1) % 4]
                let cross = (Double(b.x) - Double(a.x)) * (y - Double(a.y)) - (Double(b.y) - Double(a.y)) * (x - Double(a.x))
                if sign == 0 { sign = cross } else if sign * cross < 0 { return false }
            }
            return true
        }
        for y in 0..<height {
            for x in 0..<width where inside(Double(x) + 0.5, Double(y) + 0.5) {
                let i = (y * width + x) * 4
                image.data[i] = 205; image.data[i + 1] = 205; image.data[i + 2] = 205
            }
        }
        return image
    }

    func testMovesALooseOutlineOntoThePaper() {
        let truth = [CGPoint(x: 210, y: 100), CGPoint(x: 700, y: 117), CGPoint(x: 683, y: 610), CGPoint(x: 193, y: 593)]
        let image = sheet(corners: truth)
        // an outline about 9 px too big, as Vision sometimes returns
        let loose = Quad(topLeft: CGPoint(x: 202, y: 91), topRight: CGPoint(x: 709, y: 108),
                         bottomRight: CGPoint(x: 692, y: 619), bottomLeft: CGPoint(x: 184, y: 602))
        let refined = QuadRefiner.refine(loose, in: image)
        let got = [refined.topLeft, refined.topRight, refined.bottomRight, refined.bottomLeft]
        for (g, t) in zip(got, truth) {
            // on the edge, then 1.5 px inwards: within about 3 px of the true corner
            XCTAssertLessThan(hypot(Double(g.x - t.x), Double(g.y - t.y)), 3.5, "\(g) vs \(t)")
        }
    }

    func testKeepsTheOutlineWhenThereIsNoEdge() {
        let image = TestImages.gray(width: 400, height: 300, value: 120)
        let quad = Quad(rect: CGRect(x: 50, y: 40, width: 300, height: 220))
        XCTAssertEqual(QuadRefiner.refine(quad, in: image), quad)
    }
}

final class DarkCoverTests: XCTestCase {
    /// A cover whose lower half is a dark drawing: the outline must still reach its bottom edge.
    func testDarkDrawingDoesNotCutTheCoverShort() throws {
        var image = TestImages.gray(width: 1000, height: 800, value: 20)
        let cover = CGRect(x: 300, y: 60, width: 420, height: 680)
        TestImages.fill(&image, cover, value: 190)
        TestImages.fill(&image, CGRect(x: 300, y: 380, width: 420, height: 360), value: 70)
        TestImages.fill(&image, CGRect(x: 380, y: 450, width: 200, height: 150), value: 25)   // a black patch inside
        let layout = try XCTUnwrap(PageLayoutDetector.detect(in: image, expectGutter: false))
        XCTAssertEqual(layout.paper.minY, cover.minY, accuracy: 8)
        XCTAssertEqual(layout.paper.maxY, cover.maxY, accuracy: 8)
        XCTAssertEqual(layout.paper.minX, cover.minX, accuracy: 8)
        XCTAssertEqual(layout.paper.maxX, cover.maxX, accuracy: 8)
    }
}

/// The cuts of two spreads of the Cartilha do Lavrador 87-88 and of two of the 1900 journal, on the photographs
/// themselves; skipped where the disk that holds them is not there.
final class RealSpreadTests: XCTestCase {
    private func layout(_ path: String) throws -> PageLayout {
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("not here: \(path)") }
        let made = CapturePipeline(dewarper: nil).makePages(from: try ImageFiles.loadPixels(URL(fileURLWithPath: path)),
                                                            mode: .spread)
        return try XCTUnwrap(made.layout)
    }

    private let cartilha = RealPhotos.folder("cartilha-do-lavrador-87-88/originals")
    private let journal = RealPhotos.folder("ensaio-2026-11-24")

    /// Page 21: the fold at x 2525 of the straightened photograph, not the frame of the photograph at 2641.
    func testCartilhaPage21() throws {
        let found = try layout(cartilha + "c0012.jpg")
        XCTAssertEqual(try XCTUnwrap(found.gutterX), 2525, accuracy: 6)
    }

    /// The inside back cover: the fold at 2346 (not the volume numbers at 2389), and the cover whole, from y 679 to
    /// 2905, while the block of leaves, and the left page, go from 791 to 2828.
    func testCartilhaInsideBackCover() throws {
        let found = try layout(cartilha + "c0036.jpg")
        XCTAssertEqual(try XCTUnwrap(found.gutterX), 2346, accuracy: 6)
        let left = try XCTUnwrap(found.leftPage), right = try XCTUnwrap(found.rightPage)
        XCTAssertEqual(found.paper.minY, 791, accuracy: 8)
        XCTAssertEqual(left.minY, 791, accuracy: 10)
        XCTAssertEqual(left.maxY, 2828, accuracy: 10)
        XCTAssertLessThanOrEqual(right.minY, 690)
        XCTAssertGreaterThanOrEqual(right.maxY, 2895)
    }

    /// Covers with a ruler laid against their top, with the answers read on crops at full scale:
    /// «O Lavrador na Grande Alemanha» on the scanner (a ruler wider than it; it came out as two strips of 970 × 306) and
    /// the Bilal cover (a ruler narrower than it; its top came out 214 px too high).
    func testRulersOnRealCovers() throws {
        let lavrador = RealPhotos.path("lavrador-capa-com-regua.jpg")
        for (path, answer) in [(lavrador, CGRect(x: 1823, y: 240, width: 3326 - 1823, height: 2430 - 240)),
                               (journal + "bilal-capa-luz-a-meio.png", CGRect(x: 1267, y: 214, width: 3843 - 1267, height: 3626 - 214))] {
            guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("not here: \(path)") }
            let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
            let made = CapturePipeline(dewarper: nil).makePages(from: photo, mode: .auto)
            XCTAssertEqual(made.pages.count, 1, path)
            let quad = try XCTUnwrap(made.quad, path)
            for (found, wanted) in zip(quad.points, Quad(rect: answer).points) {
                XCTAssertLessThan(hypot(found.x - wanted.x, found.y - wanted.y), 20, path)
            }
        }
    }

    /// A spread of the Cartilha with its right page printed black inside the margins, painted here: the fold
    /// where it is on the page as printed (it was pulled 159 px to the edge of the black).
    func testCartilhaWithAPagePrintedBlack() throws {
        let path = cartilha + "c0020.jpg"
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("not here: \(path)") }
        let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
        let plain = try XCTUnwrap(PageLayoutDetector.detect(in: photo, expectGutter: true))
        let fold = try XCTUnwrap(plain.gutterX), p = plain.paper
        var black = photo
        TestImages.fill(&black, CGRect(x: fold + 140, y: p.minY + 160, width: p.maxX - 140 - (fold + 140),
                                       height: p.height - 340), value: 24)
        let found = try XCTUnwrap(PageLayoutDetector.detect(in: black, expectGutter: true))
        XCTAssertEqual(try XCTUnwrap(found.gutterX), fold, accuracy: 8)
    }

    /// The same open journal under two lights: the fold found at the same place (it was 2557 and 2618), and on a
    /// third photograph the fold rather than a column of page numbers in the index (it was 2479).
    func testJournalFolds() throws {
        // The layouts first, outside `XCTUnwrap`: without the photographs, `layout` skips the test, and a skip thrown
        // inside `XCTUnwrap` would be a failure.
        let third = try layout(journal + "horticolo-agricola-posicao-3.png")
        let thirdOtherLight = try layout(journal + "horticolo-agricola-posicao-3-luz2.png")
        let second = try layout(journal + "horticolo-agricola-posicao-2.png")
        let a = try XCTUnwrap(third.gutterX)
        let b = try XCTUnwrap(thirdOtherLight.gutterX)
        XCTAssertEqual(a, b, accuracy: 4)
        XCTAssertEqual(a, 2558, accuracy: 6)
        XCTAssertEqual(try XCTUnwrap(second.gutterX), 2595, accuracy: 6)
    }
}
