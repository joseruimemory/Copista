import CoreGraphics
import XCTest
@testable import CopistaKit

/// The other page painted as mat before the dewarper sees a page (FoldMask: the full-page tables of
/// «A Horta Familiar» came out as trapezoids, the corner at the spine pulled in).
final class FoldMaskTests: XCTestCase {
    private func pixel(_ image: PixelImage, _ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        let o = (y * image.width + x) * 4
        return (image.data[o], image.data[o + 1], image.data[o + 2])
    }

    /// A crop of a left page: 12 columns of mat on the outer side, paper up to the crop's other edge.
    private func leftCrop(width: Int = 240, height: Int = 120, mat: UInt8 = 25) -> PixelImage {
        var image = TestImages.gray(width: width, height: height, value: 228)
        TestImages.fill(&image, CGRect(x: 0, y: 0, width: 12, height: height), value: mat)
        return image
    }

    func testLeftPageIsPaintedFromTheFoldOnWithTheMatOfItsOuterSide() {
        let crop = leftCrop()
        // The crop's top left corner at (1000, 500) in the photograph, the fold at x = 1200 there.
        let fold = (top: CGPoint(x: 1200, y: 400), bottom: CGPoint(x: 1200, y: 800))
        let seen = FoldMask.masked(crop, side: .left, fold: fold, origin: CGPoint(x: 1000, y: 500))
        XCTAssertEqual(seen.width, crop.width)
        XCTAssertEqual(seen.height, crop.height)
        for y in [0, 60, 119] {
            XCTAssertTrue(pixel(seen, 199, y) == (228, 228, 228), "the page before the fold stays")
            XCTAssertTrue(pixel(seen, 200, y) == (25, 25, 25), "the crease and the other page are mat")
            XCTAssertTrue(pixel(seen, 239, y) == (25, 25, 25))
            XCTAssertTrue(pixel(seen, 5, y) == (25, 25, 25), "the mat stays")
        }
    }

    func testRightPageFollowsASlantedFold() {
        // A right page: the mat on its right, the fold slanted 20 px over the crop's 200 rows.
        var crop = TestImages.gray(width: 200, height: 200, value: 230)
        TestImages.fill(&crop, CGRect(x: 188, y: 0, width: 12, height: 200), value: 30)
        let fold = (top: CGPoint(x: 10, y: 0), bottom: CGPoint(x: 30, y: 200))
        let seen = FoldMask.masked(crop, side: .right, fold: fold, origin: .zero)
        // Row 100: the fold at x = 20; the crease's column and all left of it go with the other page.
        XCTAssertTrue(pixel(seen, 20, 100) == (30, 30, 30))
        XCTAssertTrue(pixel(seen, 0, 100) == (30, 30, 30))
        XCTAssertTrue(pixel(seen, 21, 100) == (230, 230, 230))
        // Row 0: the fold at x = 10.
        XCTAssertTrue(pixel(seen, 10, 0) == (30, 30, 30))
        XCTAssertTrue(pixel(seen, 11, 0) == (230, 230, 230))
        XCTAssertTrue(pixel(seen, 25, 0) == (230, 230, 230))
    }

    func testNoMatInSightGivesTheScannersMat() {
        // The page reaches the photograph's edge: no dark column to sample.
        let crop = TestImages.gray(width: 100, height: 50, value: 220)
        let fold = (top: CGPoint(x: 80, y: 0), bottom: CGPoint(x: 80, y: 50))
        let seen = FoldMask.masked(crop, side: .left, fold: fold, origin: .zero)
        let mat = FoldMask.defaultMat
        XCTAssertTrue(pixel(seen, 90, 25) == mat)
        XCTAssertTrue(pixel(seen, 79, 25) == (220, 220, 220))
    }

    func testAFoldOutsideTheCropChangesNothing() {
        let crop = leftCrop()
        let far = (top: CGPoint(x: 5000, y: 0), bottom: CGPoint(x: 5000, y: 3000))
        XCTAssertEqual(FoldMask.masked(crop, side: .left, fold: far, origin: .zero).data, crop.data)
        XCTAssertEqual(FoldMask.masked(crop, side: .single, fold: far, origin: .zero).data, crop.data)
    }

    /// Through the pipeline: the dewarper is shown each page with the other one painted over, on the fold the
    /// layout found.
    func testThePipelineShowsTheDewarperEachPageWithoutTheOther() throws {
        final class Recorder: PageDewarping, @unchecked Sendable {
            let identifier = "recorder"
            var seen: [PixelImage] = []
            func dewarp(_ page: PixelImage) throws -> PixelImage { seen.append(page); return page }
        }
        let recorder = Recorder()
        let photo = TestImages.openBook(paper: CGRect(x: 200, y: 150, width: 1200, height: 900), gutterX: 800)
        var settings = PipelineSettings()
        settings.correctLight = false
        settings.trimBorders = false
        let made = CapturePipeline(dewarper: recorder, settings: settings).makePages(from: photo, mode: .spread)
        XCTAssertEqual(made.pages.count, 2)
        XCTAssertEqual(recorder.seen.count, 2)
        let layout = try XCTUnwrap(made.layout)
        let gutter = try XCTUnwrap(layout.gutterX)
        let crops = try XCTUnwrap(layout.pageCrops(imageWidth: photo.width, imageHeight: photo.height))
        // The left page: from the fold to the crop's right edge, mat; just before it, the page (paper or its shadow).
        let left = recorder.seen[0], right = recorder.seen[1]
        let foldInLeft = Int(gutter.rounded() - crops.left.minX)
        let y = left.height / 2
        XCTAssertLessThan(Int(pixel(left, foldInLeft, y).1), 40)
        XCTAssertLessThan(Int(pixel(left, left.width - 1, y).1), 40)
        XCTAssertGreaterThan(Int(pixel(left, foldInLeft - 30, y).1), 150)
        let foldInRight = Int(gutter.rounded() - crops.right.minX)
        XCTAssertLessThan(Int(pixel(right, 0, y).1), 40)
        XCTAssertLessThan(Int(pixel(right, foldInRight, y).1), 40)
        XCTAssertGreaterThan(Int(pixel(right, foldInRight + 30, y).1), 150)
    }
}
