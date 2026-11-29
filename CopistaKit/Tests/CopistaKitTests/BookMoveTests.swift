import CoreGraphics
import XCTest
@testable import CopistaKit

/// Moving captures: dragged among the others in the strip (within the captures of their role, the covers staying
/// first and last), and to another book, where the other book is written first and nothing is ever deleted.
final class BookMoveTests: XCTestCase {
    private var library: URL!
    /// Stands in for the Trash: the tests never put anything in the user's.
    private var trash: URL!
    private let pipeline = CapturePipeline(dewarper: nil)

    override func setUp() {
        library = TestImages.temporaryFolder()
        trash = library.appendingPathComponent("trash", isDirectory: true)
        try? FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: library)
    }

    private func discard(_ url: URL) throws -> URL {
        let to = trash.appendingPathComponent(url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: to)
        return to
    }

    private func add(_ book: Book, value: UInt8, role: PageRole = .page, spread: Bool = false) throws -> CaptureRecord {
        if spread {
            let photo = TestImages.openBook(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 820)
            return try pipeline.add(photo: photo, to: book, mode: .spread, role: role)
        }
        return try pipeline.add(photo: TestImages.gray(width: 64, height: 48, value: value), to: book, mode: .raw, role: role)
    }

    private func exists(_ book: Book, _ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: book.url(for: relative).path)
    }

    // MARK: - In the strip

    func testMovingWithinTheRunKeepsTheCoversAtTheEnds() throws {
        let book = try Book.create(title: "Order", in: library, application: "tests")
        let a = try add(book, value: 10)
        let back = try add(book, value: 20, role: .backCover)
        let c = try add(book, value: 30)
        let front = try add(book, value: 40, role: .frontCover)
        let d = try add(book, value: 50)
        func strip() -> [String] { book.manifest.orderedPages.map(\.capture.id) }
        XCTAssertEqual(strip(), [front.id, a.id, c.id, d.id, back.id])
        XCTAssertEqual(book.manifest.run(of: c.id).map(\.id), [a.id, c.id, d.id])

        // The last page dragged to the front of the pages: still after the cover.
        let was = try book.moveCapture(id: d.id, toRunPosition: 0)
        XCTAssertEqual(was, 4)
        XCTAssertEqual(strip(), [front.id, d.id, a.id, c.id, back.id])
        // Beyond the end of the pages: the last page, still before the back cover.
        try book.moveCapture(id: d.id, toRunPosition: 99)
        XCTAssertEqual(strip(), [front.id, a.id, c.id, d.id, back.id])
        // A cover alone in its run does not move.
        try book.moveCapture(id: front.id, toRunPosition: 2)
        XCTAssertEqual(strip(), [front.id, a.id, c.id, d.id, back.id])
        // The order is written to book.json.
        try book.moveCapture(id: a.id, toRunPosition: 1)
        XCTAssertEqual(try Book.manifestOnDisk(book.folder).orderedPages.map(\.capture.id), [front.id, c.id, a.id, d.id, back.id])
    }

    func testAMoveIsUndoneByItsFormerIndex() throws {
        let book = try Book.create(title: "Undo", in: library, application: "tests")
        for value in [10, 20, 30, 40] as [UInt8] { _ = try add(book, value: value) }
        _ = try add(book, value: 50, role: .backCover)
        let before = book.manifest.captures.map(\.id)
        let was = try book.moveCapture(id: "c0002", toRunPosition: 3)
        XCTAssertEqual(book.manifest.captures.map(\.id), ["c0001", "c0003", "c0004", "c0002", "c0005"])
        try book.moveCapture(id: "c0002", to: was)
        XCTAssertEqual(book.manifest.captures.map(\.id), before)
    }

    func testBothPagesOfASpreadTravelTogether() throws {
        let book = try Book.create(title: "Spread", in: library, application: "tests")
        _ = try add(book, value: 10)
        let spread = try add(book, value: 0, spread: true)
        _ = try add(book, value: 30)
        try book.moveCapture(id: spread.id, toRunPosition: 0)
        XCTAssertEqual(book.manifest.orderedPages.map(\.page.id), ["c0002-L", "c0002-R", "c0001", "c0003"])
    }

    // MARK: - To another book

    func testTransferCopiesIntoTheOtherBookAndThenTakesOutOfThisOne() throws {
        let source = try Book.create(title: "Wrong", in: library, application: "tests")
        let target = try Book.create(title: "Right", in: library, application: "tests")
        _ = try add(source, value: 10)
        let spread = try add(source, value: 0, spread: true)
        _ = try add(source, value: 30)
        _ = try add(target, value: 90)
        _ = try target.reserveCaptureID()  // c0002 used and gone: the next is c0003
        let sourceBytes = try ([spread.original] + spread.pages.map(\.file)).map { try Data(contentsOf: source.url(for: $0)) }

        let transfer = try Book.transferCapture(id: spread.id, from: source, to: target, discard: discard)

        XCTAssertEqual(transfer.formerID, "c0002")
        XCTAssertEqual(transfer.formerIndex, 1)
        let moved = transfer.record
        XCTAssertEqual(moved.id, "c0003")
        XCTAssertEqual(moved.original, "originals/c0003.\((spread.original as NSString).pathExtension)")
        XCTAssertEqual(moved.pages.map(\.id), ["c0003-L", "c0003-R"])
        XCTAssertEqual(moved.pages.map(\.file), ["pages/c0003-L.jpg", "pages/c0003-R.jpg"])
        XCTAssertEqual(moved.layout, spread.layout)
        XCTAssertEqual(moved.date, spread.date)
        let targetBytes = try ([moved.original] + moved.pages.map(\.file)).map { try Data(contentsOf: target.url(for: $0)) }
        XCTAssertEqual(targetBytes, sourceBytes)

        // At the end of the target, on disk; out of the source, on disk, its files gone from it.
        let reopenedTarget = try Book.manifestOnDisk(target.folder)
        XCTAssertEqual(reopenedTarget.captures.map(\.id), ["c0001", "c0003"])
        XCTAssertEqual(reopenedTarget.nextCaptureNumber, 4)
        XCTAssertEqual(try Book.manifestOnDisk(source.folder).captures.map(\.id), ["c0001", "c0003"])
        for file in [spread.original] + spread.pages.map(\.file) { XCTAssertFalse(exists(source, file), file) }
        // The source's files went to the Trash in one folder, named after the capture and the other book.
        let gone = try XCTUnwrap(transfer.formerFiles)
        XCTAssertEqual(gone.deletingLastPathComponent().standardizedFileURL, trash.standardizedFileURL)
        XCTAssertTrue(gone.lastPathComponent.hasPrefix("c0002-moved-to-right-"), gone.lastPathComponent)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: gone.path).sorted(),
                       ["c0002-L.jpg", "c0002-R.jpg", (spread.original as NSString).lastPathComponent].sorted())
    }

    func testTransferKeepsTheExtrasRoleAndName() throws {
        let source = try Book.create(title: "From", in: library, application: "tests")
        let target = try Book.create(title: "To", in: library, application: "tests")
        let outside = library.appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        func picture(_ name: String) throws -> URL {
            let url = outside.appendingPathComponent(name)
            try ImageFiles.write(TestImages.gray(width: 40, height: 30, value: 200), to: url, format: .jpeg(quality: 0.9))
            return url
        }
        let record = try pipeline.addExternal(original: try picture("o.jpg"), pages: [(try picture("p.jpg"), .single)],
                                              extras: [try picture("extra.jpg")], engine: "external", to: source, mode: .single,
                                              role: .backCover, notes: ["external-note"])
        try source.setName("Lombada", forCapture: record.id)
        _ = try add(source, value: 10)

        let moved = try Book.transferCapture(id: record.id, from: source, to: target, discard: discard).record
        XCTAssertEqual(moved.id, "c0001")
        XCTAssertEqual(moved.extras, ["originals/c0001-extra.jpg"])
        XCTAssertEqual(moved.role, .backCover)
        XCTAssertEqual(moved.name, "Lombada")
        XCTAssertEqual(moved.notes, ["external-note"])
        XCTAssertEqual(moved.engine, "external")
        for file in [moved.original] + (moved.extras ?? []) + moved.pages.map(\.file) { XCTAssertTrue(exists(target, file), file) }
        XCTAssertFalse(exists(source, record.extras![0]))
    }

    /// When the target cannot take the capture (here a file already where a copy would go), the source is left as it
    /// was, and the copies made so far go to the target's `replaced/`: nothing is deleted, nothing is overwritten.
    func testAFailedTransferLeavesTheSourceUntouched() throws {
        let source = try Book.create(title: "Source", in: library, application: "tests")
        let target = try Book.create(title: "Target", in: library, application: "tests")
        let spread = try add(source, value: 0, spread: true)
        _ = try add(target, value: 90)
        let squatter = target.url(for: "pages/c0002-R.jpg")
        try Data("not mine".utf8).write(to: squatter)
        let sourceManifest = try Data(contentsOf: source.url(for: Book.manifestName))

        XCTAssertThrowsError(try Book.transferCapture(id: spread.id, from: source, to: target, discard: discard)) { error in
            guard case BookError.fileInTheWay(file: "pages/c0002-R.jpg", book: "Target") = error else { return XCTFail("\(error)") }
        }

        XCTAssertEqual(try Data(contentsOf: source.url(for: Book.manifestName)), sourceManifest)
        XCTAssertEqual(source.manifest.captures.map(\.id), [spread.id])
        for file in [spread.original] + spread.pages.map(\.file) { XCTAssertTrue(exists(source, file), file) }
        XCTAssertEqual(try Book.manifestOnDisk(target.folder).captures.map(\.id), ["c0001"])
        XCTAssertEqual(try Data(contentsOf: squatter), Data("not mine".utf8))
        XCTAssertFalse(exists(target, "pages/c0002-L.jpg"))
        let replaced = try FileManager.default.subpathsOfDirectory(atPath: target.url(for: Book.replacedFolder).path)
        XCTAssertTrue(replaced.contains { $0.hasSuffix("/c0002-L.jpg") }, "\(replaced)")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)
    }

    func testAMissingFileStopsTheTransferBeforeAnythingChanges() throws {
        let source = try Book.create(title: "Source", in: library, application: "tests")
        let target = try Book.create(title: "Target", in: library, application: "tests")
        let spread = try add(source, value: 0, spread: true)
        try FileManager.default.moveItem(at: source.url(for: spread.pages[1].file), to: library.appendingPathComponent("aside.jpg"))
        XCTAssertThrowsError(try Book.transferCapture(id: spread.id, from: source, to: target, discard: discard))
        XCTAssertEqual(try Book.manifestOnDisk(source.folder).captures.map(\.id), [spread.id])
        XCTAssertTrue(try Book.manifestOnDisk(target.folder).captures.isEmpty)
        XCTAssertTrue(exists(source, spread.original))
    }

    /// The file of the other book in the way of a copy is said with its name and the book's title, for the app to say in
    /// its own words (it was once an English sentence inside the Portuguese one).
    func testAFileInTheWayIsNamed() throws {
        let source = try Book.create(title: "Source", in: library, application: "tests")
        let target = try Book.create(title: "Colisão", in: library, application: "tests")
        let record = try add(source, value: 10)
        try Data("left here".utf8).write(to: target.url(for: "originals/c0001.jpg"))
        XCTAssertThrowsError(try Book.transferCapture(id: record.id, from: source, to: target, discard: discard)) { error in
            guard case BookError.fileInTheWay(let file, let book) = error else { return XCTFail("\(error)") }
            XCTAssertEqual(file, "originals/c0001.jpg")
            XCTAssertEqual(book, "Colisão")
        }
        XCTAssertEqual(source.manifest.captures.map(\.id), [record.id])
    }

    func testATransferIntoTheSameBookIsRefused() throws {
        let book = try Book.create(title: "Same", in: library, application: "tests")
        let record = try add(book, value: 10)
        let again = try Book.open(book.folder)
        XCTAssertThrowsError(try Book.transferCapture(id: record.id, from: book, to: again, discard: discard)) { error in
            guard case BookError.sameBook = error else { return XCTFail("\(error)") }
        }
        XCTAssertThrowsError(try Book.transferCapture(id: "c0099", from: book, to: try Book.create(title: "Other", in: library, application: "tests"), discard: discard))
        XCTAssertEqual(book.manifest.captures.map(\.id), [record.id])
    }

    /// Undoing a move to another book is moving it back and putting it in its former place: the same pages, in the
    /// same order, under a new identifier (identifiers are never reused).
    func testMovingBackRestoresThePagesAndTheirPlace() throws {
        let source = try Book.create(title: "There", in: library, application: "tests")
        let target = try Book.create(title: "Here", in: library, application: "tests")
        _ = try add(source, value: 10)
        let spread = try add(source, value: 0, spread: true)
        _ = try add(source, value: 30)
        let pagesBefore = try source.manifest.orderedPages.map { try Data(contentsOf: source.url(for: $0.page.file)) }

        let there = try Book.transferCapture(id: spread.id, from: source, to: target, discard: discard)
        let back = try Book.transferCapture(id: there.record.id, from: target, to: source, discard: discard)
        try source.moveCapture(id: back.record.id, to: there.formerIndex)

        XCTAssertEqual(source.manifest.captures.map(\.id), ["c0001", "c0004", "c0003"])
        XCTAssertEqual(try source.manifest.orderedPages.map { try Data(contentsOf: source.url(for: $0.page.file)) }, pagesBefore)
        XCTAssertTrue(target.manifest.captures.isEmpty)
    }
}
