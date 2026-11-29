import XCTest
@testable import CopistaKit

/// The covers nobody marked (`BookManifest.assumedCovers`): left unmarked, they came out as pages. In a scan that is
/// clearly a book, the first picture of one page is the front cover and the last the back cover; never in scans that
/// are not books, and never against what was marked. The strip, the export and the warning of skipped pages agree.
final class CoverRoleTests: XCTestCase {
    /// A book from its shapes, one letter a capture, c0001 first: `s` one page, `d` an open book, `r` as it is.
    private func book(_ shapes: String) -> BookManifest {
        var manifest = BookManifest(title: "Covers", application: "tests")
        for (i, shape) in shapes.enumerated() {
            let id = String(format: "c%04d", i + 1)
            let mode: CaptureMode = shape == "d" ? .spread : shape == "r" ? .raw : .single
            let sides: [PageSide] = mode == .spread ? [.left, .right] : [.single]
            manifest.captures.append(CaptureRecord(
                id: id, date: Date(), mode: mode, role: .page, engine: "none", original: "originals/\(id).jpg",
                originalWidth: 10, originalHeight: 10,
                pages: sides.map { side in
                    let suffix = side == .left ? "-L" : side == .right ? "-R" : ""
                    return PageRecord(id: id + suffix, file: "pages/\(id)\(suffix).jpg", side: side, width: 6, height: 8)
                }))
        }
        manifest.nextCaptureNumber = shapes.count + 1
        return manifest
    }

    private func id(_ n: Int) -> String { String(format: "c%04d", n) }

    private func assumed(_ manifest: BookManifest) -> [String?] {
        let covers = manifest.assumedCovers
        return [covers.front, covers.back]
    }

    /// The covers of the strip in its order, one per capture: what the export, the strip and the walk go by.
    private func strip(_ manifest: BookManifest) -> [String] {
        StripLayout.groups(manifest).map { group in
            group.role == .frontCover ? "F:\(group.id)" : group.role == .backCover ? "B:\(group.id)" : group.id
        }
    }

    // MARK: - Books

    func testABookPhotographedOpenHasItsCoversAssumed() {
        // The shape of «A Horta Familiar»: the cover, 34 open books, the back cover, none marked.
        let manifest = book("s" + String(repeating: "d", count: 34) + "s")
        XCTAssertEqual(assumed(manifest), [id(1), id(36)])
        XCTAssertEqual(manifest.role(of: id(1)), .frontCover)
        XCTAssertEqual(manifest.role(of: id(36)), .backCover)
        XCTAssertEqual(manifest.role(of: id(2)), .page)
        XCTAssertTrue(manifest.roleIsAssumed(id(1)))
        XCTAssertFalse(manifest.roleIsAssumed(id(2)))
        // Nothing written: the roles given stay pages.
        XCTAssertTrue(manifest.captures.allSatisfy { $0.role == .page && $0.roleSetByHand == nil })
        // The pages placed by it: the cover first, the back cover last, the pages between.
        let ordered = manifest.orderedPages
        XCTAssertEqual(ordered.first?.role, .frontCover)
        XCTAssertEqual(ordered.last?.role, .backCover)
        XCTAssertEqual(ordered.filter { $0.role == .page }.count, 68)
        // The run of the pages in the strip leaves the covers out.
        XCTAssertEqual(manifest.run(of: id(10)).map(\.id), (2...35).map(id))
        XCTAssertEqual(manifest.run(of: id(1)).map(\.id), [id(1)])
        // The warning of skipped pages walks them as covers.
        let walked = SkippedPages.Capture.of(manifest)
        XCTAssertEqual(walked.filter(\.cover).map(\.id), [id(1), id(36)])
    }

    func testWhileTheBookIsPhotographed() {
        // One picture at a time, as they come.
        XCTAssertEqual(assumed(book("s")), [nil, nil])
        XCTAssertEqual(assumed(book("sd")), [id(1), nil])
        XCTAssertEqual(assumed(book("sdd")), [id(1), nil])
        // A picture of one page after the open books is the back cover, for now…
        XCTAssertEqual(assumed(book("sdds")), [id(1), id(4)])
        // …and a page again when the next open book comes (a plate).
        XCTAssertEqual(assumed(book("sddsd")), [id(1), nil])
        XCTAssertEqual(book("sddsd").role(of: id(4)), .page)
        // A title page alone after the cover: assumed only once the open books are most of what follows.
        XCTAssertEqual(assumed(book("ssd")), [nil, nil])
        XCTAssertEqual(assumed(book("ssdd")), [id(1), nil])
    }

    func testAPlateInTheMiddleStaysAPage() {
        let manifest = book("sddsdds")
        XCTAssertEqual(assumed(manifest), [id(1), id(7)])
        XCTAssertEqual(manifest.role(of: id(4)), .page)
        XCTAssertEqual(strip(manifest), ["F:c0001", "c0002", "c0003", "c0004", "c0005", "c0006", "B:c0007"])
    }

    func testABookWhoseLastCaptureIsAnOpenBook() {
        XCTAssertEqual(assumed(book("sddd")), [id(1), nil])
        XCTAssertEqual(assumed(book("ddds")), [nil, id(4)])
        XCTAssertEqual(assumed(book("dddd")), [nil, nil])
    }

    // MARK: - Scans that are not books

    func testScansThatAreNotBooksAssumeNothing() {
        // Loose sheets, documents, photographs, a booklet photographed page by page: no open book at all.
        XCTAssertEqual(assumed(book("ssssssss")), [nil, nil])
        XCTAssertEqual(assumed(book("ss")), [nil, nil])
        // A booklet page by page with one fold-out photographed open: not clearly a book.
        XCTAssertEqual(assumed(book("sssssdssss")), [nil, nil])
        XCTAssertEqual(assumed(book("ssdss")), [nil, nil])
        // A photograph kept as it is is no cover.
        XCTAssertEqual(assumed(book("rddr")), [nil, nil])
        XCTAssertEqual(book("ssssssss").orderedPages.filter { $0.role != .page }.count, 0)
    }

    func testABookOfOneCapture() {
        XCTAssertEqual(assumed(book("s")), [nil, nil])
        XCTAssertEqual(assumed(book("d")), [nil, nil])
        XCTAssertEqual(book("s").role(of: id(1)), .page)
    }

    // MARK: - What was marked

    func testCoversMarkedByHandAreNeverOverridden() {
        // Both covers marked: nothing is assumed, the marks are the roles.
        var manifest = book("s" + String(repeating: "d", count: 16) + "s")
        manifest.captures[0].role = .frontCover
        manifest.captures[17].role = .backCover
        XCTAssertEqual(assumed(manifest), [nil, nil])
        XCTAssertEqual(manifest.role(of: id(1)), .frontCover)
        XCTAssertEqual(manifest.role(of: id(18)), .backCover)
        // A front cover marked on another picture: nothing is assumed in the book any more.
        var elsewhere = book("sdsdds")
        elsewhere.captures[2].role = .frontCover
        elsewhere.captures[2].roleSetByHand = true
        XCTAssertEqual(assumed(elsewhere), [nil, nil])
        XCTAssertEqual(strip(elsewhere), ["F:c0003", "c0001", "c0002", "c0004", "c0005", "c0006"])
    }

    func testAFirstPictureMarkedAsAPageByHand() {
        var manifest = book("sddds")
        manifest.captures[0].roleSetByHand = true
        XCTAssertEqual(assumed(manifest), [nil, id(5)])
        XCTAssertEqual(manifest.role(of: id(1)), .page)
        // And nothing slides onto the next picture.
        XCTAssertEqual(strip(manifest), ["c0001", "c0002", "c0003", "c0004", "B:c0005"])
    }

    func testAnyCoverMarkedByHandStopsEveryAssumption() {
        // Never in a book where covers were marked by hand. The back cover photographed, then a forgotten open book:
        // once the back cover is marked, the front cover is no longer assumed either.
        var manifest = book("sdddsd")
        XCTAssertEqual(assumed(manifest), [id(1), nil])
        manifest.captures[4].role = .backCover
        manifest.captures[4].roleSetByHand = true
        XCTAssertEqual(assumed(manifest), [nil, nil])
        XCTAssertEqual(strip(manifest), ["c0001", "c0002", "c0003", "c0004", "c0006", "B:c0005"])
    }

    func testANamedPictureIsNeverACover() {
        var manifest = book("sddds")
        manifest.captures[4].name = "lombada"
        XCTAssertEqual(assumed(manifest), [id(1), nil])
    }

    // MARK: - Moving in the strip

    func testAMoveInTheStripNeverChangesTheAssumedCovers() throws {
        var manifest = book("sddsdds")
        // The plate to the front of the pages, and an open book to their end: the covers stay.
        manifest.captures = try XCTUnwrap(manifest.capturesMoving(id(4), toRunPosition: 0))
        XCTAssertEqual(manifest.captures.map(\.id), [id(1), id(4), id(2), id(3), id(5), id(6), id(7)])
        XCTAssertEqual(assumed(manifest), [id(1), id(7)])
        manifest.captures = try XCTUnwrap(manifest.capturesMoving(id(2), toRunPosition: 99))
        XCTAssertEqual(manifest.captures.map(\.id), [id(1), id(4), id(3), id(5), id(6), id(2), id(7)])
        XCTAssertEqual(assumed(manifest), [id(1), id(7)])
        // An assumed cover is alone in its run: it does not move.
        XCTAssertEqual(manifest.capturesMoving(id(1), toRunPosition: 3)?.map(\.id), manifest.captures.map(\.id))
    }

    // MARK: - On disk

    private var library: URL!

    override func setUp() { library = TestImages.temporaryFolder() }
    override func tearDown() { try? FileManager.default.removeItem(at: library) }

    /// A book on disk shaped as `shapes`, with grey page files.
    private func bookOnDisk(_ shapes: String) throws -> Book {
        let book = try Book.create(title: "Horta", in: library, application: "tests")
        for record in self.book(shapes).captures {
            for page in record.pages {
                try ImageFiles.write(TestImages.gray(width: 6, height: 8, value: 200), to: book.url(for: page.file),
                                     format: .jpeg(quality: 0.9))
            }
            try book.append(record)
        }
        return book
    }

    func testOldBooksReadAsTheyAreAndAMarkIsWritten() throws {
        let book = try bookOnDisk("sddds")
        // What the earlier versions wrote: roles only, no mark by hand.
        let text = try String(contentsOf: book.folder.appendingPathComponent(Book.manifestName), encoding: .utf8)
        XCTAssertFalse(text.contains("roleSetByHand"))
        let onDisk = try Book.manifestOnDisk(book.folder)
        XCTAssertEqual(assumed(onDisk), [id(1), id(5)])
        XCTAssertTrue(onDisk.captures.allSatisfy { $0.role == .page })
        // Marked by hand in the inspector: written, and it wins.
        try book.setRole(.page, forCapture: id(1))
        let marked = try Book.manifestOnDisk(book.folder)
        XCTAssertEqual(marked.captures[0].roleSetByHand, true)
        XCTAssertEqual(marked.captures[0].role, .page)
        XCTAssertEqual(assumed(marked), [nil, id(5)])
        XCTAssertEqual(marked.captures[4].roleSetByHand, nil)
    }

    func testTheExportNamesTheAssumedCovers() throws {
        let book = try bookOnDisk("sdds")
        let files = try BookExporter.exportFolder(book: book, to: library.appendingPathComponent("export"))
        XCTAssertEqual(files.map(\.lastPathComponent),
                       ["horta-cover.jpg", "horta-0001.jpg", "horta-0002.jpg", "horta-0003.jpg", "horta-0004.jpg",
                        "horta-back-cover.jpg"])
        // A scan of loose sheets: every picture a numbered page.
        let sheets = try Book.create(title: "Folhas", in: library, application: "tests")
        for record in self.book("sss").captures {
            try ImageFiles.write(TestImages.gray(width: 6, height: 8, value: 200), to: sheets.url(for: record.pages[0].file),
                                 format: .jpeg(quality: 0.9))
            try sheets.append(record)
        }
        XCTAssertEqual(try BookExporter.exportFolder(book: sheets, to: library.appendingPathComponent("export-folhas")).map(\.lastPathComponent),
                       ["folhas-0001.jpg", "folhas-0002.jpg", "folhas-0003.jpg"])
    }
}
