import XCTest
@testable import CopistaKit

/// The scans' folder watched: a scan added, renamed or taken away in the Finder is told,
/// once for a burst; the open scan's folder tells where it went.
final class FolderWatchTests: XCTestCase {
    private var library: URL!
    private let queue = DispatchQueue(label: "folder-watch-tests")

    override func setUp() { library = TestImages.temporaryFolder() }
    override func tearDown() { try? FileManager.default.removeItem(at: library) }

    /// Counts the notices, and waits for the next one.
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        let told = DispatchSemaphore(value: 0)
        var count: Int { lock.withLock { n } }
        func tell() { lock.withLock { n += 1 }; told.signal() }
    }

    private func watch(_ folder: URL, _ events: DispatchSource.FileSystemEvent, _ counter: Counter) -> FolderWatch? {
        FolderWatch(folder, events: events, settle: 0.1, queue: queue) { counter.tell() }
    }

    func testAScanAddedRenamedAndTakenAwayIsTold() throws {
        let counter = Counter()
        let w = try XCTUnwrap(watch(library, [.write, .rename, .delete, .link], counter))
        let fm = FileManager.default
        let book = try Book.create(title: "Nova", in: library, application: "tests")
        XCTAssertEqual(counter.told.wait(timeout: .now() + 3), .success, "created")
        let renamed = library.appendingPathComponent("outro-nome")
        try fm.moveItem(at: book.folder, to: renamed)
        XCTAssertEqual(counter.told.wait(timeout: .now() + 3), .success, "renamed")
        let outside = TestImages.temporaryFolder().appendingPathComponent("fora")
        try fm.moveItem(at: renamed, to: outside)
        XCTAssertEqual(counter.told.wait(timeout: .now() + 3), .success, "taken away")
        XCTAssertEqual(Library.books(in: library).count, 0)
        w.cancel()
    }

    func testWritingInsideAScanIsNotTold() throws {
        let book = try Book.create(title: "Quieta", in: library, application: "tests")
        let counter = Counter()
        let w = try XCTUnwrap(watch(library, [.write, .rename, .delete, .link], counter))
        _ = try CapturePipeline(dewarper: nil).add(photo: TestImages.gray(width: 64, height: 48, value: 90), to: book, mode: .raw)
        try book.setName("lombada", forCapture: "c0001")
        XCTAssertEqual(counter.told.wait(timeout: .now() + 1), .timedOut)
        XCTAssertEqual(counter.count, 0)
        w.cancel()
    }

    func testABurstIsToldOnce() throws {
        let counter = Counter()
        let w = try XCTUnwrap(FolderWatch(library, events: [.write], settle: 0.4, queue: queue) { counter.tell() })
        for i in 0..<5 { try FileManager.default.createDirectory(at: library.appendingPathComponent("p\(i)"), withIntermediateDirectories: false) }
        XCTAssertEqual(counter.told.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(counter.told.wait(timeout: .now() + 1), .timedOut)
        XCTAssertEqual(counter.count, 1)
        w.cancel()
    }

    func testTheOpenScanSaysWhereItWent() throws {
        let fm = FileManager.default
        let book = try Book.create(title: "Aberta", in: library, application: "tests")
        let counter = Counter()
        let w = try XCTUnwrap(watch(book.folder, [.rename, .delete], counter))
        XCTAssertNil(ScanWhereabouts.of(book.folder, now: w.currentPath, library: library), "still there")
        let renamed = library.appendingPathComponent("aberta-com-outro-nome")
        try fm.moveItem(at: book.folder, to: renamed)
        XCTAssertEqual(counter.told.wait(timeout: .now() + 3), .success)
        guard case .renamed(let now)? = ScanWhereabouts.of(book.folder, now: w.currentPath, library: library) else {
            return XCTFail("renamed in the library")
        }
        XCTAssertEqual(now.resolvingSymlinksInPath().path, renamed.resolvingSymlinksInPath().path)
        let away = TestImages.temporaryFolder().appendingPathComponent("noutro-sitio")
        try fm.moveItem(at: renamed, to: away)
        XCTAssertEqual(counter.told.wait(timeout: .now() + 3), .success)
        XCTAssertEqual(ScanWhereabouts.of(book.folder, now: w.currentPath, library: library), .gone)
        // A write to the book as it was opened fails, and does not make the folder again.
        XCTAssertThrowsError(try book.setName("tarde", forCapture: "c0001"))
        XCTAssertFalse(fm.fileExists(atPath: book.folder.path))
        w.cancel()
    }
}
