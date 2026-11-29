import CoreGraphics
import XCTest
@testable import CopistaKit

final class BookTests: XCTestCase {
    private var library: URL!

    override func setUp() {
        library = TestImages.temporaryFolder()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: library)
    }

    func testSlug() {
        XCTAssertEqual(Book.slug(for: "Jornal Horticolo-Agricola, 1899"), "jornal-horticolo-agricola-1899")
        XCTAssertEqual(Book.slug(for: "Terás Pão e Forragens"), "teras-pao-e-forragens")
        XCTAssertEqual(Book.slug(for: "  ???  "), "book")
    }

    func testCreateOpenAndUniqueFolders() throws {
        let a = try Book.create(title: "Le Sommeil du Monstre", in: library, application: "tests")
        let b = try Book.create(title: "Le Sommeil du Monstre", in: library, application: "tests")
        XCTAssertNotEqual(a.folder, b.folder)
        XCTAssertEqual(b.folder.lastPathComponent, "le-sommeil-du-monstre-2")
        let reopened = try Book.open(a.folder)
        XCTAssertEqual(reopened.manifest.title, "Le Sommeil du Monstre")
        XCTAssertEqual(Library.books(in: library).count, 2)
    }

    func testCaptureIDsAreNeverReused() throws {
        let book = try Book.create(title: "IDs", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.gray(width: 64, height: 48, value: 128)
        let first = try pipeline.add(photo: photo, to: book, mode: .raw)
        try book.removeCapture(id: first.id)
        let second = try pipeline.add(photo: photo, to: book, mode: .raw)
        XCTAssertEqual(first.id, "c0001")
        XCTAssertEqual(second.id, "c0002")
    }

    func testSpreadIsSplitIntoTwoPagesAndFilesExist() throws {
        let book = try Book.create(title: "Spread", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.openBook(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 820)
        let record = try pipeline.add(photo: photo, to: book, mode: .spread)
        XCTAssertEqual(record.pages.map(\.side), [.left, .right])
        XCTAssertEqual(record.engine, "none")
        for page in record.pages {
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.url(for: page.file).path))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: book.url(for: record.original).path))
        // the left page ends a little past the fold, the right one starts a little before it
        XCTAssertEqual(record.pages[0].width, 820 + 20 - 260, accuracy: 6)
    }

    /// A capture whose pages another program made: its files are copied in, a second image kept as an extra, and its
    /// warnings kept as notes; the other program's own files are left where they are.
    func testExternalCaptureCopiesFilesAndKeepsExtrasAndNotes() throws {
        let book = try Book.create(title: "External", in: library, application: "tests")
        let outside = library.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        func picture(_ name: String, _ width: Int, _ height: Int) throws -> URL {
            let url = outside.appendingPathComponent(name)
            try ImageFiles.write(TestImages.gray(width: width, height: height, value: 200), to: url, format: .jpeg(quality: 0.9))
            return url
        }
        let original = try picture("base_original.jpg", 128, 96)
        let extra = try picture("extra.jpg", 64, 48)
        let left = try picture("capture_final_left.jpg", 50, 70)
        let right = try picture("capture_final_right.jpg", 52, 70)

        let record = try CapturePipeline(dewarper: nil).addExternal(
            original: original, pages: [(left, .left), (right, .right)], extras: [extra], engine: "external",
            to: book, mode: .spread, notes: ["external-note"])

        XCTAssertEqual(record.engine, "external")
        XCTAssertEqual(record.original, "originals/c0001.jpg")
        XCTAssertEqual(record.originalWidth, 128)
        XCTAssertEqual(record.extras, ["originals/c0001-extra.jpg"])
        XCTAssertEqual(record.notes, ["external-note"])
        XCTAssertEqual(record.pages.map(\.file), ["pages/c0001-L.jpg", "pages/c0001-R.jpg"])
        XCTAssertEqual(record.pages.map(\.width), [50, 52])
        for path in [record.original] + (record.extras ?? []) + record.pages.map(\.file) {
            XCTAssertTrue(FileManager.default.fileExists(atPath: book.url(for: path).path), path)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: left.path), "the other program's files stay where they are")
        XCTAssertEqual(try Book.open(book.folder).manifest.captures.first?.notes, ["external-note"])
    }

    func testRemovingMovesFilesToReplacedAndNeverDeletes() throws {
        let book = try Book.create(title: "Remove", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let record = try pipeline.add(photo: TestImages.gray(width: 64, height: 48, value: 90), to: book, mode: .raw)
        try book.removeCapture(id: record.id)
        XCTAssertTrue(book.manifest.captures.isEmpty)
        let replaced = book.folder.appendingPathComponent(Book.replacedFolder)
        let moved = try FileManager.default.subpathsOfDirectory(atPath: replaced.path)
        XCTAssertTrue(moved.contains { $0.hasSuffix("\(record.id).jpg") && $0.contains("/") })
    }

    func testReprocessKeepsPlaceAndRetiresOldPages() throws {
        let book = try Book.create(title: "Reprocess", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.openBook(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 820)
        let a = try pipeline.add(photo: photo, to: book, mode: .raw)
        _ = try pipeline.add(photo: photo, to: book, mode: .raw)
        let again = try pipeline.reprocess(captureID: a.id, in: book, mode: .spread)
        XCTAssertEqual(book.manifest.captures.first?.id, a.id)
        XCTAssertEqual(again.pages.count, 2)
        let replaced = book.folder.appendingPathComponent(Book.replacedFolder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: replaced.path))
    }

    func testExportOrderAndNames() throws {
        let book = try Book.create(title: "Export Me", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.gray(width: 64, height: 48, value: 128)
        _ = try pipeline.add(photo: photo, to: book, mode: .raw)
        _ = try pipeline.add(photo: photo, to: book, mode: .raw, role: .backCover)
        _ = try pipeline.add(photo: photo, to: book, mode: .raw)
        _ = try pipeline.add(photo: photo, to: book, mode: .raw, role: .frontCover)
        let out = library.appendingPathComponent("export")
        let files = try BookExporter.exportFolder(book: book, to: out)
        XCTAssertEqual(files.map(\.lastPathComponent),
                       ["export-me-cover.jpg", "export-me-0001.jpg", "export-me-0002.jpg", "export-me-back-cover.jpg"])
        // exporting again into the same folder must not overwrite anything
        XCTAssertThrowsError(try BookExporter.exportFolder(book: book, to: out))
    }

    func testPDFHasOnePagePerBookPageAtTheRightSize() throws {
        let book = try Book.create(title: "PDF", in: library, application: "tests")
        try book.setDPI(300)
        let pipeline = CapturePipeline(dewarper: nil)
        // 600 x 900 pixels at 300 dpi = 2 x 3 inches = 144 x 216 points
        _ = try pipeline.add(photo: TestImages.gray(width: 600, height: 900, value: 200), to: book, mode: .raw)
        _ = try pipeline.add(photo: TestImages.gray(width: 600, height: 900, value: 100), to: book, mode: .raw)
        let url = library.appendingPathComponent("book.pdf")
        try BookExporter.exportPDF(book: book, to: url)
        let pdf = try XCTUnwrap(CGPDFDocument(url as CFURL))
        XCTAssertEqual(pdf.numberOfPages, 2)
        let box = try XCTUnwrap(pdf.page(at: 1)).getBoxRect(.mediaBox)
        XCTAssertEqual(box.width, 144, accuracy: 0.5)
        XCTAssertEqual(box.height, 216, accuracy: 0.5)
    }

    func testOriginalIsStoredUntouchedAtFullSize() throws {
        let book = try Book.create(title: "Original", in: library, application: "tests")
        var pipelineSettings = PipelineSettings()
        pipelineSettings.originalFormat = .png
        let pipeline = CapturePipeline(dewarper: nil, settings: pipelineSettings)
        let photo = TestImages.checkerboard(width: 320, height: 200, square: 8)
        let record = try pipeline.add(photo: photo, to: book, mode: .spread)
        let stored = try ImageFiles.loadPixels(book.url(for: record.original))
        XCTAssertEqual(stored.width, 320)
        XCTAssertEqual(stored.height, 200)
        XCTAssertEqual(stored.data, photo.data)
    }
}

final class ManualCutTests: XCTestCase {
    func testManualSpreadUsesTheGivenFold() throws {
        let library = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: library) }
        let book = try Book.create(title: "Manual", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.openBook(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 820)
        let record = try pipeline.add(photo: photo, to: book, mode: .spread)
        let again = try pipeline.reprocess(captureID: record.id, in: book,
                                           manual: .spread(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 700))
        XCTAssertEqual(again.manual, true)
        XCTAssertEqual(again.layout?.gutterX, 700)
        // the left page now ends near x = 700 + 20, starting at 300 - 40
        XCTAssertEqual(again.pages[0].width, 700 + 20 - 260, accuracy: 6)
    }

    func testManualRawCropsTheRectangle() throws {
        let library = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: library) }
        let book = try Book.create(title: "Raw", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let record = try pipeline.add(photo: TestImages.gray(width: 400, height: 300, value: 128), to: book, mode: .raw)
        let again = try pipeline.reprocess(captureID: record.id, in: book, manual: .raw(crop: CGRect(x: 50, y: 40, width: 200, height: 100)))
        XCTAssertEqual(again.pages.first?.width, 200)
        XCTAssertEqual(again.pages.first?.height, 100)
    }
}

final class FixedOutlineTests: XCTestCase {
    func testFixedOutlineIsUsedForNewCaptures() throws {
        let library = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: library) }
        let book = try Book.create(title: "Fixed", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.openBook(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 820)
        // the outline as the live view keeps it, in fractions of the picture (1600 x 1200)
        let live = PageLayout(paper: CGRect(x: 300.0 / 1600, y: 200.0 / 1200, width: 1000.0 / 1600, height: 800.0 / 1200),
                              gutterX: 700.0 / 1600)
        let manual = ManualGeometry.fromNormalized(live, mode: .spread, width: photo.width, height: photo.height)
        let record = try pipeline.add(photo: photo, to: book, mode: .spread, manual: manual)
        XCTAssertEqual(record.manual, true)
        XCTAssertEqual(try XCTUnwrap(record.layout?.gutterX), 700, accuracy: 0.5)
        XCTAssertEqual(record.pages.count, 2)
    }
}
