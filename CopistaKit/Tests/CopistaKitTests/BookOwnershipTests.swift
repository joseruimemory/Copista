import XCTest
@testable import CopistaKit

/// One object per book folder, and no write from an older copy of `book.json` ever drops a capture: a scan clicked in
/// the library while a page moved into it was once opened as a second object, whose next write left the moved page out
/// of the book, its files orphaned.
final class BookOwnershipTests: XCTestCase {
    private var library: URL!
    private let pipeline = CapturePipeline(dewarper: nil)

    override func setUp() { library = TestImages.temporaryFolder() }
    override func tearDown() { try? FileManager.default.removeItem(at: library) }

    private func add(_ book: Book, value: UInt8) throws -> CaptureRecord {
        try pipeline.add(photo: TestImages.gray(width: 64, height: 48, value: value), to: book, mode: .raw)
    }

    /// What another program writes: `book.json` changed on disk behind the book's back.
    private func writeBehind(_ folder: URL, _ change: (inout BookManifest) -> Void) throws {
        var manifest = try Book.manifestOnDisk(folder)
        change(&manifest)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(manifest).write(to: folder.appendingPathComponent(Book.manifestName), options: .atomic)
    }

    func testOpeningAFolderGivesTheBookAlreadyOpen() throws {
        let book = try Book.create(title: "Uma", in: library, application: "tests")
        XCTAssertTrue(try Book.open(book.folder) === book)
        // However the folder is written.
        let other = URL(fileURLWithPath: book.folder.path + "/./", isDirectory: true)
        XCTAssertTrue(try Book.open(other) === book)
        XCTAssertTrue(Library.books(in: library).count == 1)
        XCTAssertTrue(try Book.open(book.folder) === book)
    }

    /// A capture moved into a book while the window opens that book again, then a name given there, in the kit.
    /// The book opened again is the same object, and the moved capture stays in `book.json`.
    func testABookOpenedAgainDuringAMoveKeepsTheMovedCapture() throws {
        let source = try Book.create(title: "Cartilha", in: library, application: "tests")
        let target = try Book.create(title: "Destino", in: library, application: "tests")
        _ = try add(source, value: 10)
        let moving = try add(source, value: 20)
        let first = try add(target, value: 30)
        let clicked = try Book.open(target.folder)  // the click in the library, before the move is made
        let moved = try Book.transferCapture(id: moving.id, from: source, to: target, discard: { $0 })
        try clicked.setName("verificacao", forCapture: first.id)
        let onDisk = try Book.manifestOnDisk(target.folder)
        XCTAssertEqual(onDisk.captures.map(\.id), [first.id, moved.record.id])
        XCTAssertEqual(onDisk.captures.first?.name, "verificacao")
        // The source clicked again: the capture does not come back with its next write.
        let sourceClicked = try Book.open(source.folder)
        try sourceClicked.setName("lombada", forCapture: "c0001")
        XCTAssertEqual(try Book.manifestOnDisk(source.folder).captures.map(\.id), ["c0001"])
    }

    /// Another program (or an older copy anywhere) wrote `book.json`: the next change is made on what it wrote.
    func testAChangeIsMadeOnTheFileAsItIsNow() throws {
        let book = try Book.create(title: "Partilhada", in: library, application: "tests")
        let a = try add(book, value: 10)
        let b = try add(book, value: 20)
        // Someone else adds a capture, and takes one out.
        var added = a
        added.id = "c0007"
        try writeBehind(book.folder) { manifest in
            manifest.captures.append(added)
            manifest.captures.removeAll { $0.id == b.id }
            manifest.nextCaptureNumber = 8
        }
        try book.setRole(.frontCover, forCapture: a.id)
        let onDisk = try Book.manifestOnDisk(book.folder)
        XCTAssertEqual(onDisk.captures.map(\.id), [a.id, "c0007"], "what they added is kept, what they took out stays out")
        XCTAssertEqual(onDisk.captures.first?.role, .frontCover)
        XCTAssertEqual(book.manifest.captures.map(\.id), [a.id, "c0007"])
        // And the numbers go on from theirs.
        XCTAssertEqual(try book.reserveCaptureID(), "c0008")
        // A change to a capture they took out is refused, and writes nothing.
        let before = try Data(contentsOf: book.folder.appendingPathComponent(Book.manifestName))
        XCTAssertThrowsError(try book.setName("x", forCapture: b.id))
        XCTAssertEqual(try Data(contentsOf: book.folder.appendingPathComponent(Book.manifestName)), before)
    }

    /// Opened again, a book takes what someone else wrote since.
    func testOpeningAgainReadsWhatSomeoneElseWrote() throws {
        let book = try Book.create(title: "Outra", in: library, application: "tests")
        _ = try add(book, value: 10)
        try writeBehind(book.folder) { $0.title = "Outro título" }
        XCTAssertEqual(try Book.open(book.folder).manifest.title, "Outro título")
    }

    /// A number a capture already has is never given again, even with `nextCaptureNumber` behind.
    func testANumberInUseIsNeverReserved() throws {
        let book = try Book.create(title: "Atrasada", in: library, application: "tests")
        _ = try add(book, value: 10)
        _ = try add(book, value: 20)
        try writeBehind(book.folder) { $0.nextCaptureNumber = 1 }
        XCTAssertEqual(try book.reserveCaptureID(), "c0003")
        XCTAssertEqual(try Book.manifestOnDisk(book.folder).nextCaptureNumber, 4)
    }

    /// A book whose folder went to the Trash is not made again by a late write: the write fails.
    func testAWriteNeverMakesAGoneFolderAgain() throws {
        let book = try Book.create(title: "Lixo", in: library, application: "tests")
        let record = try add(book, value: 10)
        let away = library.appendingPathComponent("away", isDirectory: true)
        try FileManager.default.moveItem(at: book.folder, to: away)
        XCTAssertThrowsError(try book.setName("tarde", forCapture: record.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.folder.path))
        XCTAssertNil(try Book.manifestOnDisk(away).captures.first?.name)
    }

    /// Changes from several threads at once, as the window and the processing queue make them: none is lost.
    func testChangesFromManyThreadsAreAllKept() throws {
        let book = try Book.create(title: "Muitas", in: library, application: "tests")
        let template = try add(book, value: 10)
        // `concurrentPerform` runs one of them on the test's main thread, which waits half a second at most for the
        // folder's lock (the window's limit): under load, that one gave up and the test failed now and then. The
        // threads here are the processing queue's, with its wait.
        let wait = Book.lockWait
        Book.lockWait = (main: wait.other, other: wait.other)
        defer { Book.lockWait = wait }
        DispatchQueue.concurrentPerform(iterations: 40) { i in
            let again = try? Book.open(book.folder)
            var record = template
            record.id = (try? (again ?? book).reserveCaptureID()) ?? "x\(i)"
            try? (again ?? book).append(record)
        }
        let onDisk = try Book.manifestOnDisk(book.folder)
        XCTAssertEqual(onDisk.captures.count, 41)
        XCTAssertEqual(Set(onDisk.captures.map(\.id)).count, 41)
    }

    // MARK: - Between processes, and the pipeline's own fields

    /// `copista-cli`, built with the tests, as the other processes.
    private var cli: URL {
        Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("copista-cli")
    }

    private func hammer(_ folder: URL, _ mode: String, _ count: Int, _ tag: String) throws -> Process {
        let p = Process()
        p.executableURL = cli
        p.arguments = ["hammer", folder.path, mode, String(count), tag]
        p.standardOutput = Pipe()
        p.standardError = FileHandle.nullDevice
        try p.run()
        return p
    }

    private func lines(of p: Process) -> [String] {
        let data = (p.standardOutput as? Pipe)?.fileHandleForReading.readDataToEndOfFile() ?? Data()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    /// The hammer: three processes adding to one book at once, while a fourth takes captures out and a
    /// fifth names them. Without a lock between processes, 600 additions left 211 records, with repeated numbers, and
    /// removed captures came back. Every addition is kept, no number twice, and no removed capture comes back.
    func testSeveralProcessesWritingOneBookLoseNothing() throws {
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: cli.path), "copista-cli is built with the tests")
        let book = try Book.create(title: "Martelo", in: library, application: "tests")
        let folder = book.folder
        let adders = try (1...3).map { try hammer(folder, "append", 120, "p\($0)") }
        let remover = try hammer(folder, "remove", 60, "r")
        let namer = try hammer(folder, "rename", 60, "n")
        let reorderer = try hammer(folder, "reorder", 60, "o")
        var added: [String] = [], removed: [String] = []
        for p in adders + [remover, namer, reorderer] {
            for line in lines(of: p) {
                if line.hasPrefix("ADD ") { added.append(String(line.dropFirst(4))) }
                if line.hasPrefix("DEL ") { removed.append(String(line.dropFirst(4))) }
                if line.hasPrefix("ERRORS ") && p !== remover && p !== namer && p !== reorderer {
                    XCTAssertEqual(line, "ERRORS 0")
                }
            }
            XCTAssertEqual(p.terminationStatus, 0)
        }
        let ids = try Book.manifestOnDisk(folder).captures.map(\.id)
        XCTAssertEqual(added.count, 360)
        XCTAssertEqual(Set(added).count, 360, "a number given twice")
        XCTAssertEqual(ids.count, Set(ids).count, "a record twice")
        XCTAssertEqual(Set(added).subtracting(removed).subtracting(ids), [], "additions lost")
        XCTAssertEqual(Set(removed).intersection(ids), [], "removed captures back")
        XCTAssertEqual(ids.count, 360 - removed.count)
    }

    /// A dewarper that holds the pipeline in the middle of making the pages, until it is let go.
    private final class HeldDewarper: PageDewarping, @unchecked Sendable {
        let identifier = "held"
        let reached = DispatchSemaphore(value: 0), letGo = DispatchSemaphore(value: 0)
        private var first = true
        private let lock = NSLock()
        func dewarp(_ page: PixelImage) throws -> PixelImage {
            let wait = lock.withLock { () -> Bool in defer { first = false }; return first }
            if wait { reached.signal(); letGo.wait() }
            return page
        }
    }

    /// «Tratar de novo» while the capture is named and marked as the back cover: the pipeline once read the record,
    /// made the pages, and wrote the whole record back, with the name gone and the role «page».
    /// The name and the role stay; the pages, the layout and the engine are the new ones.
    func testMakingPagesAgainKeepsANameAndARoleGivenMeanwhile() throws {
        let book = try Book.create(title: "Refazer", in: library, application: "tests")
        let photo = TestImages.openBook(paper: CGRect(x: 200, y: 150, width: 1200, height: 900), gutterX: 800)
        let record = try CapturePipeline(dewarper: nil).add(photo: photo, to: book, mode: .spread)
        let held = HeldDewarper()
        var result: CaptureRecord?
        let done = expectation(description: "made again")
        DispatchQueue.global().async {
            result = try? CapturePipeline(dewarper: held).reprocess(captureID: record.id, in: book, mode: .spread)
            done.fulfill()
        }
        XCTAssertEqual(held.reached.wait(timeout: .now() + 30), .success, "the pipeline reaches the pages")
        try book.setName("lombada", forCapture: record.id)
        try book.setRole(.backCover, forCapture: record.id)
        held.letGo.signal()
        wait(for: [done], timeout: 30)
        let after = try XCTUnwrap(try Book.manifestOnDisk(book.folder).captures.first { $0.id == record.id })
        XCTAssertEqual(after.name, "lombada")
        XCTAssertEqual(after.role, .backCover)
        XCTAssertEqual(after.engine, "held")
        XCTAssertEqual(after.pages, result?.pages)
        XCTAssertEqual(after.pages.count, 2)
    }

    /// Making the pages again keeps the printed numbers, the one chosen and every one read, with the side they were
    /// read on (the numbers read were once dropped).
    func testMakingPagesAgainKeepsThePrintedNumbers() throws {
        let book = try Book.create(title: "Números", in: library, application: "tests")
        let photo = TestImages.openBook(paper: CGRect(x: 200, y: 150, width: 1200, height: 900), gutterX: 800)
        let record = try CapturePipeline(dewarper: nil).add(photo: photo, to: book, mode: .spread)
        try book.updateCapture(id: record.id) { now in
            for i in now.pages.indices {
                now.pages[i].printedNumber = String(40 + i)
                now.pages[i].printedCandidates = [40 + i, 4]
            }
        }
        _ = try CapturePipeline(dewarper: nil).reprocess(captureID: record.id, in: book, mode: .spread)
        let after = try XCTUnwrap(try Book.manifestOnDisk(book.folder).captures.first { $0.id == record.id })
        XCTAssertEqual(after.pages.map(\.side), [.left, .right])
        XCTAssertEqual(after.pages.map(\.printedNumber), ["40", "41"])
        XCTAssertEqual(after.pages.map(\.printedCandidates), [[40, 4], [41, 4]])
    }

    /// The same, closer to the defect: the name and the role given between the pipeline's reading of the record and
    /// its writing, by changing the book from inside the pipeline's own write of the pages (`Book.updateCapture`).
    func testUpdateCaptureChangesOnlyWhatItSets() throws {
        let book = try Book.create(title: "Campos", in: library, application: "tests")
        let record = try add(book, value: 120)
        let read = try XCTUnwrap(book.manifest.captures.first)
        try book.setName("folha solta", forCapture: record.id)
        try book.setRole(.frontCover, forCapture: record.id)
        try book.updateCapture(id: record.id) { $0.engine = "teste"; $0.layout = read.layout }
        let after = try XCTUnwrap(try Book.manifestOnDisk(book.folder).captures.first)
        XCTAssertEqual(after.name, "folha solta")
        XCTAssertEqual(after.role, .frontCover)
        XCTAssertEqual(after.engine, "teste")
    }

    /// A scan moved away (in the Finder) while a capture of it was being made again: its pages are not retired into
    /// a `replaced/` folder made again at the old place.
    func testRetiringPagesNeverMakesAGoneFolderAgain() throws {
        let book = try Book.create(title: "Movida", in: library, application: "tests")
        let record = try add(book, value: 10)
        try FileManager.default.moveItem(at: book.folder, to: library.appendingPathComponent("movida-noutro-sitio"))
        XCTAssertThrowsError(try book.retirePages(of: record))
        XCTAssertThrowsError(try CapturePipeline(dewarper: nil).reprocess(captureID: record.id, in: book))
        XCTAssertFalse(FileManager.default.fileExists(atPath: book.folder.path))
    }

    /// Another process stuck holding the scan's lock (the app once froze): a change on the main
    /// thread gives up within half a second, saying the scan is in use, and nothing changes; once the lock is let go,
    /// the change is made.
    func testAScanLockedByAnotherProcessIsSaidAndNeverFreezes() throws {
        let book = try Book.create(title: "Presa", in: library, application: "tests")
        let record = try add(book, value: 10)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        holder.arguments = ["-c", "import fcntl,os,sys,time; fd=os.open(sys.argv[1], os.O_RDONLY); fcntl.flock(fd, fcntl.LOCK_EX); print('ok', flush=True); time.sleep(3)", book.folder.path]
        let out = Pipe()
        holder.standardOutput = out
        try holder.run()
        _ = out.fileHandleForReading.availableData  // the lock is held
        XCTAssertTrue(Thread.isMainThread)
        let t0 = Date()
        XCTAssertThrowsError(try book.setName("presa", forCapture: record.id)) { error in
            guard case BookError.inUse = error else { return XCTFail("\(error)") }
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 1.0)
        XCTAssertNil(try Book.manifestOnDisk(book.folder).captures.first?.name)
        holder.waitUntilExit()
        try book.setName("solta", forCapture: record.id)
        XCTAssertEqual(try Book.manifestOnDisk(book.folder).captures.first?.name, "solta")
    }

    /// A change on another thread waiting (up to 10 s) for a process stuck with the lock never stops the window from
    /// reading the book (the window once stood still 5.96 s, the object's own lock held while waiting for the other
    /// process's).
    func testReadingTheBookNeverWaitsForAChangeWaitingForTheLock() throws {
        let book = try Book.create(title: "Leitura", in: library, application: "tests")
        let record = try add(book, value: 10)
        let holder = Process()
        holder.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        holder.arguments = ["-c", "import fcntl,os,sys,time; fd=os.open(sys.argv[1], os.O_RDONLY); fcntl.flock(fd, fcntl.LOCK_EX); print('ok', flush=True); time.sleep(2.5)", book.folder.path]
        let out = Pipe()
        holder.standardOutput = out
        try holder.run()
        _ = out.fileHandleForReading.availableData
        let done = expectation(description: "the change, once the lock is let go")
        let failed = Failed()
        DispatchQueue.global().async {
            do { try book.setName("depois", forCapture: record.id) } catch { failed.set("\(error)") }
            done.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.2)
        var longest = 0.0
        let end = Date().addingTimeInterval(1.5)
        while Date() < end {
            let t0 = Date()
            _ = book.manifest
            longest = max(longest, Date().timeIntervalSince(t0))
        }
        XCTAssertLessThan(longest, 0.05, "the window waited \(longest) s")
        wait(for: [done], timeout: 15)
        XCTAssertNil(failed.value)
        holder.waitUntilExit()
        XCTAssertEqual(try Book.manifestOnDisk(book.folder).captures.first?.name, "depois")
    }
}

private final class Failed: @unchecked Sendable {
    private let lock = NSLock()
    private var text: String?
    func set(_ t: String) { lock.withLock { text = t } }
    var value: String? { lock.withLock { text } }
}
