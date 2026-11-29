import CoreGraphics
import XCTest
@testable import CopistaKit

/// The automatic mode: an open book when the paper lies wider than tall with the fold in its middle, one page
/// otherwise; and the name given to a capture, which names its files on export to a folder.
final class AutomaticModeTests: XCTestCase {
    func testDecisionFromThePaperAndTheFold() {
        let wide = CGRect(x: 100, y: 100, width: 1400, height: 1000)
        XCTAssertEqual(CaptureMode.automatic(paper: wide, gutterX: 800), .spread)
        XCTAssertEqual(CaptureMode.automatic(paper: wide, gutterX: nil), .single, "no fold: a sheet lying sideways")
        XCTAssertEqual(CaptureMode.automatic(paper: wide, gutterX: 1350), .single, "a fold far from the middle is no fold")
        let tall = CGRect(x: 400, y: 100, width: 700, height: 1000)
        XCTAssertEqual(CaptureMode.automatic(paper: tall, gutterX: 750), .single, "a cover stands taller than wide")
        XCTAssertEqual(CaptureMode.automatic(for: nil), .single, "no paper found")
    }

    func testOpenBookAndSheetPhotographs() {
        let pipeline = CapturePipeline(dewarper: nil)
        let book = TestImages.openBook(paper: CGRect(x: 150, y: 150, width: 1300, height: 900), gutterX: 800)
        XCTAssertEqual(pipeline.resolve(.auto, for: book), .spread)
        var sheet = TestImages.gray(width: 1600, height: 1200, value: 20)
        TestImages.fill(&sheet, CGRect(x: 520, y: 120, width: 560, height: 960), value: 225)
        XCTAssertEqual(pipeline.resolve(.auto, for: sheet), .single)
        XCTAssertEqual(pipeline.resolve(.raw, for: book), .raw, "a manual mode is kept as it is")
    }

    func testCaptureRecordsTheModeUsedAndNamesItsFiles() throws {
        let folder = TestImages.temporaryFolder()
        let book = try Book.create(title: "Cartilha", in: folder, application: "test")
        let pipeline = CapturePipeline(dewarper: nil)
        let spread = try pipeline.add(photo: TestImages.openBook(paper: CGRect(x: 150, y: 150, width: 1300, height: 900),
                                                                 gutterX: 800), to: book, mode: .auto)
        XCTAssertEqual(spread.mode, .spread, "the capture records the mode used, not the automatic one")
        XCTAssertEqual(spread.pages.count, 2)
        var sheet = TestImages.gray(width: 1600, height: 1200, value: 20)
        TestImages.fill(&sheet, CGRect(x: 520, y: 120, width: 560, height: 960), value: 225)
        let named = try pipeline.add(photo: sheet, to: book, mode: .auto)
        XCTAssertEqual(named.mode, .single)
        try book.setName("  Folha solta ", forCapture: named.id)
        XCTAssertEqual(book.manifest.captures.last?.name, "Folha solta")

        let out = folder.appendingPathComponent("export")
        let files = try BookExporter.exportFolder(book: book, to: out).map(\.lastPathComponent)
        XCTAssertEqual(files.count, 3)
        XCTAssertTrue(files[0].hasPrefix("cartilha-0001."), files[0])
        XCTAssertTrue(files[1].hasPrefix("cartilha-0002."), files[1])
        XCTAssertTrue(files[2].hasPrefix("cartilha-folha-solta."), files[2])
        XCTAssertThrowsError(try BookExporter.exportFolder(book: book, to: out), "an export never overwrites")

        try book.setName(" ", forCapture: named.id)
        XCTAssertNil(book.manifest.captures.last?.name, "a blank name takes the name away")
    }
}
