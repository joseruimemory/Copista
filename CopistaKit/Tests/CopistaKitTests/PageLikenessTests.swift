import CoreGraphics
import XCTest
@testable import CopistaKit

/// Whether two page files show the same page (`PageMatch.samePage`), and the comparisons kept for a book from one
/// picture to the next (`PageLikeness`). A page taken again turned by 3°, or cut again around a glass weight, was once
/// taken for another page; and every picture compared again every page since the first.
final class PageLikenessTests: XCTestCase {
    /// A page file of plain text, the page filling it: its lines at the same heights on every page, as in a printed
    /// book, and its words wherever `seed` puts them.
    private func textPage(_ seed: UInt64, width: Int = 720, height: Int = 1008) -> PixelImage {
        var image = TestImages.gray(width: width, height: height, value: 225)
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
        for line in 0..<44 {
            let y = 80 + line * 19
            var x = 70
            while x < width - 90 {
                let word = 16 + next(50)
                for letter in stride(from: 0, to: word, by: 5) where next(5) != 0 {
                    TestImages.fill(&image, CGRect(x: x + letter, y: y + next(2), width: 3, height: 9 + next(4)), value: 35)
                }
                x += word + 9 + next(8)
            }
        }
        return image
    }

    private func picture(_ image: PixelImage) throws -> PageMatch.PagePicture {
        PageMatch.PagePicture(try XCTUnwrap(PageMatch.pageFrame(try XCTUnwrap(image.makeCGImage()))))
    }

    /// The same page turned by up to 3° is still itself; another page of text, with its lines at the same heights, is not.
    func testAPageTurnedByThreeDegreesIsStillItself() throws {
        let page = textPage(1)
        let a = try picture(page)
        XCTAssertEqual(PageMatch.samePage(a, try picture(textPage(2))), false)
        for degrees in [2.0, -2.5, 3.0, -3.0] {
            let turned = try picture(try XCTUnwrap(page.rotated(byDegrees: degrees)))
            let s = try XCTUnwrap(PageMatch.pageSimilarity(a, turned))
            XCTAssertGreaterThanOrEqual(s, PageMatch.samePageAt, "turned by \(degrees)°")
            // The tiles on their own, as before: the edges of the letters no longer meet.
            let alone = try XCTUnwrap(PageMatch.oneWay(a, turned, fewest: 12, laid: false))
            XCTAssertLessThan(alone, s, "turned by \(degrees)°")
        }
    }

    /// The turn, scale and shift most tiles agree on is found, whatever the few that went astray.
    func testTheTurnTheTilesAgreeOnIsFound() throws {
        let turn = 2.5 * Double.pi / 180, scale = 1.05
        let truth = PageMatch.Affine(a: scale * cos(turn), b: -scale * sin(turn), tx: 6, c: scale * sin(turn), d: scale * cos(turn), ty: -4)
        var moves: [PageMatch.Affine.Move] = []
        for k in 0..<30 {
            let x = Double(30 + (k % 6) * 50), y = Double(40 + (k / 6) * 90)
            var to = truth.apply(x, y)
            if k % 5 == 0 { to.x += 25; to.y -= 31 }  // astray
            moves.append(PageMatch.Affine.Move(x: x, y: y, toX: to.x, toY: to.y, score: k % 5 == 0 ? 0.9 : 0.5))
        }
        let found = try XCTUnwrap(PageMatch.Affine.agreed(by: moves, within: 3))
        for (x, y) in [(0.0, 0.0), (360.0, 504.0), (180.0, 250.0)] {
            let p = found.apply(x, y), q = truth.apply(x, y)
            XCTAssertEqual(p.x, q.x, accuracy: 0.5)
            XCTAssertEqual(p.y, q.y, accuracy: 0.5)
        }
        // A turn of 20° is no page photographed again.
        let far = PageMatch.Affine(a: cos(0.35), b: -sin(0.35), tx: 0, c: sin(0.35), d: cos(0.35), ty: 0)
        XCTAssertFalse(far.plausible)
    }

    /// Each pair of page files is compared once for the book, the answer kept on the disk between launches, and
    /// compared again only when one of the pages is made again.
    func testEachPairIsComparedOnceAndKeptBetweenLaunches() throws {
        let folder = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("pages"), withIntermediateDirectories: true)
        let page = textPage(3)
        try ImageFiles.write(page, to: folder.appendingPathComponent("pages/c0001.png"), format: .png)
        try ImageFiles.write(try XCTUnwrap(page.rotated(byDegrees: 1.5)), to: folder.appendingPathComponent("pages/c0002.png"), format: .png)
        try ImageFiles.write(textPage(4), to: folder.appendingPathComponent("pages/c0003.png"), format: .png)
        var manifest = BookManifest(title: "t", application: "test")
        for k in 1...3 {
            let id = String(format: "c%04d", k)
            manifest.captures.append(CaptureRecord(
                id: id, date: Date(), mode: .single, role: .page, engine: "none", original: "originals/\(id).jpg",
                originalWidth: 1, originalHeight: 1,
                pages: [PageRecord(id: id, file: "pages/\(id).png", side: .single, width: 720, height: 1008, sharpness: 10)]))
        }
        let store = folder.appendingPathComponent("caches/likeness-teste.json")
        let first = PageLikeness(store: store)
        var same = first.samePage(in: manifest, folder: folder)
        XCTAssertEqual(same("c0002", 0, "c0001", 0), true)
        XCTAssertEqual(same("c0003", 0, "c0001", 0), false)
        XCTAssertEqual(same("c0001", 0, "c0002", 0), true)
        XCTAssertEqual(first.compared, 2)
        XCTAssertEqual(first.read, 3)
        first.save(keeping: manifest)
        // The next launch: nothing compared or read again.
        let second = PageLikeness(store: store)
        same = second.samePage(in: manifest, folder: folder)
        XCTAssertEqual(same("c0001", 0, "c0003", 0), false)
        XCTAssertEqual(same("c0002", 0, "c0001", 0), true)
        XCTAssertEqual(second.compared, 0)
        XCTAssertEqual(second.read, 0)
        // Page c0002 made again (another cut): compared again, from its new file.
        try ImageFiles.write(textPage(5), to: folder.appendingPathComponent("pages/c0002.png"), format: .png)
        manifest.captures[1].pages[0].sharpness = 11
        same = second.samePage(in: manifest, folder: folder)
        XCTAssertEqual(same("c0002", 0, "c0001", 0), false)
        XCTAssertEqual(second.compared, 1)
        // A capture put away, and a page made again: only the answer about the pages as they are now is kept.
        manifest.captures.remove(at: 2)
        second.save(keeping: manifest)
        let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: store)) as? [String: Any]
        XCTAssertEqual((kept?["answers"] as? [String: Any])?.count, 1)
    }

    /// A book has an identity of its own from the start, read back the same from its file; an older book without one
    /// gets one when asked, written to its file, without changing the date it was last changed.
    func testABookKeepsItsIdentity() throws {
        let library = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: library) }
        let book = try Book.create(title: "Um", in: library, application: "test")
        let id = try XCTUnwrap(book.manifest.id)
        XCTAssertEqual(try Book.manifestOnDisk(book.folder).id, id)
        let other = try Book.create(title: "Um", in: library, application: "test")
        XCTAssertNotEqual(other.manifest.id, id, "two books made in the same second")
        let caches = library.appendingPathComponent("caches")
        XCTAssertEqual(PageLikeness.store(for: book.manifest, in: caches), PageLikeness.store(for: try Book.manifestOnDisk(book.folder), in: caches))
        // An older book: no identity in its file.
        let url = other.folder.appendingPathComponent(Book.manifestName)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["id"] = nil
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let old = try Book.open(other.folder)
        XCTAssertNil(old.manifest.id)
        let modified = old.manifest.modified
        let given = try old.identity()
        XCTAssertEqual(try Book.manifestOnDisk(other.folder).id, given)
        XCTAssertEqual(try old.identity(), given)
        XCTAssertEqual(old.manifest.modified, modified)
    }

    /// Long straight rules go, at a slant too; the words between them stay.
    func testRulesAreRemovedAndTheWordsStay() throws {
        var image = TestImages.gray(width: 720, height: 1008, value: 225)
        for k in 0..<12 { TestImages.fill(&image, CGRect(x: 60, y: 80 + k * 70, width: 600, height: 3), value: 30) }  // rows
        for x in [60, 330, 657] { TestImages.fill(&image, CGRect(x: x, y: 80, width: 3, height: 773), value: 30) }  // columns, clear of the words
        for k in 0..<11 { for j in 0..<6 { TestImages.fill(&image, CGRect(x: 90 + j * 90, y: 100 + k * 70, width: 40, height: 22), value: 30) } }
        let frame = try XCTUnwrap(PageMatch.pageFrame(try XCTUnwrap(image.makeCGImage())))
        func dark(_ f: AnalysisFrame, _ xs: Range<Int>, _ ys: Range<Int>) -> Int {
            var n = 0
            for y in ys { for x in xs where f.pixels[y * f.width + x] < 150 { n += 1 } }
            return n
        }
        for degrees in [0.0, 3.0] {
            let turned = degrees == 0 ? frame : try XCTUnwrap(PageMatch.pageFrame(try XCTUnwrap(image.rotated(byDegrees: degrees)?.makeCGImage())))
            let clean = PageMatch.withoutRules(turned)
            // A stretch of a row rule between two columns, away from the words: gone.
            XCTAssertLessThan(dark(clean, 160..<190, 37..<45), dark(turned, 160..<190, 37..<45) / 4, "rows, \(degrees)°")
            // A stretch of a column rule between two rows of words: gone.
            XCTAssertLessThan(dark(clean, 158..<174, 64..<74), max(1, dark(turned, 158..<174, 64..<74) / 4), "columns, \(degrees)°")
            // The words: kept.
            XCTAssertGreaterThan(dark(clean, 40..<330, 45..<430), dark(turned, 40..<330, 45..<430) / 2, "words, \(degrees)°")
        }
        // A page of text has nothing to remove.
        let text = try XCTUnwrap(PageMatch.pageFrame(try XCTUnwrap(textPage(7).makeCGImage())))
        XCTAssertEqual(PageMatch.withoutRules(text), text)
    }

    /// The caches of books not opened for long go, and then the least recently opened until all fit; the one in use stays.
    func testTheCachesAreTrimmed() throws {
        let caches = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: caches) }
        let fm = FileManager.default
        let now = Date()
        func make(_ name: String, days: Double, bytes: Int) throws -> URL {
            let json = caches.appendingPathComponent("likeness-\(name).json")
            try Data("{\"version\":\(PageLikeness.version),\"answers\":{}}".utf8).write(to: json)
            let folder = json.deletingPathExtension()
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: bytes).write(to: folder.appendingPathComponent("p.jpg"))
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-days * 86_400)], ofItemAtPath: json.path)
            return json
        }
        // A cache of another version of the comparison goes whatever its age.
        let stale = caches.appendingPathComponent("likeness-v3.json")
        try Data("{\"version\":3,\"answers\":{}}".utf8).write(to: stale)
        let ancient = try make("a", days: 400, bytes: 10), older = try make("b", days: 10, bytes: 600)
        let newer = try make("c", days: 1, bytes: 600), open = try make("d", days: 500, bytes: 10)
        let (days, cap) = (PageLikeness.unusedDays, PageLikeness.mostBytes)
        PageLikeness.unusedDays = 60; PageLikeness.mostBytes = 1000
        defer { PageLikeness.unusedDays = days; PageLikeness.mostBytes = cap }
        PageLikeness.evict(in: caches, keeping: [open], now: now)
        XCTAssertFalse(fm.fileExists(atPath: ancient.path))
        XCTAssertFalse(fm.fileExists(atPath: stale.path))
        XCTAssertFalse(fm.fileExists(atPath: older.deletingPathExtension().path), "the least recently opened, over the cap")
        XCTAssertTrue(fm.fileExists(atPath: newer.path))
        XCTAssertTrue(fm.fileExists(atPath: open.path))
    }

    /// Pages the pictures take for the same must also agree in the numbers read on them: a figure of a table read as a
    /// page number already passed, on a page that looks like the page of that number, is left in doubt, and a page
    /// missing after it is told tentatively, never silently.
    func testThePicturesAloneDoNotMakeTheSamePage() {
        typealias C = SkippedPages.Capture
        func figures(_ n: Int) -> [Int] { [100 + (n * 37) % 800, 100 + (n * 53) % 800] }
        var cs = [C(id: "capa", spread: false, cover: true, numbers: [[]])]
        for p in 1...30 where p != 21 { cs.append(C(id: "s\(p)", spread: false, numbers: [p == 20 ? [12] + figures(20) : [p] + figures(p)])) }
        let alike: SkippedPages.SamePage = { _, _, _, _ in true }  // every page of the table alike to the pictures
        let told = (1...cs.count).compactMap { SkippedPages.skipBeforeLast(in: Array(cs.prefix($0)), samePage: alike) }
        XCTAssertTrue(told.contains { $0.pages.contains(21) }, "\(told)")
        XCTAssertTrue(told.allSatisfy(\.tentative), "\(told)")
        // Taken again, reading what it read the first time: the same page, and the gap after it told exactly.
        var again = cs.filter { $0.id != "s20" }
        again.insert(C(id: "s12-de-novo", spread: false, numbers: [[12] + figures(12)]), at: again.firstIndex { $0.id == "s20" } ?? again.firstIndex { $0.id == "s22" }!)
        let same: SkippedPages.SamePage = { a, _, b, _ in a.replacingOccurrences(of: "-de-novo", with: "") == b }
        let exact = (1...again.count).compactMap { SkippedPages.skipBeforeLast(in: Array(again.prefix($0)), samePage: same) }
        XCTAssertEqual(exact.map(\.pages), [20...21], "\(exact)")
    }

    /// A book of two pages of text in `folder` (the second the first turned by 1°), for the cache tests.
    private func twoPages(in folder: URL) throws -> BookManifest {
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("pages"), withIntermediateDirectories: true)
        let page = textPage(9)
        try ImageFiles.write(page, to: folder.appendingPathComponent("pages/c0001.png"), format: .png)
        try ImageFiles.write(try XCTUnwrap(page.rotated(byDegrees: 1)), to: folder.appendingPathComponent("pages/c0002.png"), format: .png)
        var manifest = BookManifest(title: "t", application: "test")
        for k in 1...2 {
            let id = String(format: "c%04d", k)
            manifest.captures.append(CaptureRecord(
                id: id, date: Date(), mode: .single, role: .page, engine: "none", original: "originals/\(id).jpg",
                originalWidth: 1, originalHeight: 1,
                pages: [PageRecord(id: id, file: "pages/\(id).png", side: .single, width: 720, height: 1008, sharpness: 10)]))
        }
        return manifest
    }

    /// An identity in `book.json` that climbs out of the caches never becomes a path, and nothing outside the caches is
    /// written or deleted.
    func testAnIdentityThatClimbsOutIsNeverAPath() throws {
        let fm = FileManager.default
        let root = TestImages.temporaryFolder()
        defer { try? fm.removeItem(at: root) }
        let caches = root.appendingPathComponent("a/b/Likeness"), victim = root.appendingPathComponent("vitima")
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        try fm.createDirectory(at: victim, withIntermediateDirectories: true)
        try Data("importante".utf8).write(to: victim.appendingPathComponent("tese.docx"))
        let old = root.appendingPathComponent("likeness-velho.json")
        try Data("importante".utf8).write(to: old)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: old.path)
        var manifest = try twoPages(in: root.appendingPathComponent("livro"))
        for odd in ["x/../../../../vitima", "", " ", "../../fora", "a:b", "likeness-..", String(repeating: "z", count: 300)] {
            manifest.id = odd
            let store = PageLikeness.store(for: manifest, in: caches)
            XCTAssertEqual(store.deletingLastPathComponent().standardizedFileURL.path, caches.standardizedFileURL.path, odd)
            XCTAssertTrue(PageLikeness.isStoreName(store.lastPathComponent), odd)
        }
        manifest.id = "x/../../../../vitima"
        let store = PageLikeness.store(for: manifest, in: caches)
        let likeness = PageLikeness.shared(store: store)
        _ = likeness.samePage(in: manifest, folder: root.appendingPathComponent("livro"))("c0002", 0, "c0001", 0)
        likeness.save(keeping: manifest)
        manifest.captures.removeLast()  // a page put away: its small page goes, nothing else
        likeness.save(keeping: manifest)
        XCTAssertTrue(fm.fileExists(atPath: victim.appendingPathComponent("tese.docx").path))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: victim.path), ["tese.docx"])
        XCTAssertTrue(fm.fileExists(atPath: old.path))
        // A real identity is used as it is, in Foundation's spelling.
        let uuid = UUID()
        manifest.id = uuid.uuidString.lowercased()
        XCTAssertEqual(PageLikeness.store(for: manifest, in: caches).lastPathComponent, "likeness-\(uuid.uuidString).json")
    }

    /// Links are never followed, names not the cache's are never touched, folders not the cache's are never removed;
    /// and a folder of small pages that is a link is not used.
    func testTheCachesDeleteOnlyTheirOwnFiles() throws {
        let fm = FileManager.default
        let root = TestImages.temporaryFolder()
        defer { try? fm.removeItem(at: root) }
        let caches = root.appendingPathComponent("Likeness"), outside = root.appendingPathComponent("fora")
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside.appendingPathComponent("dentro"), withIntermediateDirectories: true)
        func put(_ u: URL, days: Double = 0) throws {
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: 10).write(to: u)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-days * 86_400)], ofItemAtPath: u.path)
        }
        try put(outside.appendingPathComponent("precioso.txt"))
        try put(outside.appendingPathComponent("dentro/precioso2.txt"))
        try put(outside.appendingPathComponent("alvo.json"))
        try fm.createSymbolicLink(at: caches.appendingPathComponent("likeness-sym"), withDestinationURL: outside.appendingPathComponent("dentro"))
        try put(caches.appendingPathComponent("likeness-sym.json"), days: 400)
        try fm.createSymbolicLink(at: caches.appendingPathComponent("likeness-symjson.json"), withDestinationURL: outside.appendingPathComponent("alvo.json"))
        for odd in ["likeness-.json", "likeness-..json", "likeness-.json.json", "outro.json", "likeness-x.txt", "notas/likeness-y.json"] {
            try put(caches.appendingPathComponent(odd), days: 400)
        }
        try put(caches.appendingPathComponent("likeness-ok.json"), days: 400)
        try put(caches.appendingPathComponent("likeness-ok/p.jpg"))
        try put(caches.appendingPathComponent("likeness-ok/notas.txt"))
        PageLikeness.evict(in: caches)
        func list(_ u: URL) -> [String] { (fm.enumerator(atPath: u.path)?.allObjects as? [String] ?? []).sorted() }
        XCTAssertEqual(list(outside), ["alvo.json", "dentro", "dentro/precioso2.txt", "precioso.txt"])
        XCTAssertEqual(list(caches), ["likeness-..json", "likeness-.json", "likeness-.json.json", "likeness-ok", "likeness-ok/notas.txt",
                                      "likeness-sym", "likeness-symjson.json", "likeness-x.txt", "notas", "notas/likeness-y.json", "outro.json"])
        // save() with its folder of small pages a link out of the caches: nothing written or removed there.
        try put(outside.appendingPathComponent("dentro2/foto.jpg"))
        try fm.createSymbolicLink(at: caches.appendingPathComponent("likeness-symsave"), withDestinationURL: outside.appendingPathComponent("dentro2"))
        let manifest = try twoPages(in: root.appendingPathComponent("livro"))
        let likeness = PageLikeness(store: caches.appendingPathComponent("likeness-symsave.json"))
        _ = likeness.samePage(in: manifest, folder: root.appendingPathComponent("livro"))("c0002", 0, "c0001", 0)
        likeness.save(keeping: manifest)
        XCTAssertEqual(list(outside.appendingPathComponent("dentro2")), ["foto.jpg"])
    }

    /// A small page is written only into its own folder, never through a link (the folder swapped for a link out:
    /// nothing written there), and no unfinished file is left behind.
    func testASmallPageIsNeverWrittenThroughALink() throws {
        let fm = FileManager.default
        let root = TestImages.temporaryFolder()
        defer { try? fm.removeItem(at: root) }
        let caches = root.appendingPathComponent("Likeness"), outside = root.appendingPathComponent("fora")
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        let frame = try XCTUnwrap(PageMatch.pageFrame(try XCTUnwrap(textPage(11).makeCGImage())))
        // Its own folder: written, read back, nothing else left.
        let mine = caches.appendingPathComponent("likeness-a")
        XCTAssertTrue(PageLikeness.writeSmall(frame, to: mine.appendingPathComponent("p.jpg")))
        XCTAssertNotNil(PageLikeness.readSmall(mine.appendingPathComponent("p.jpg")))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: mine.path), ["p.jpg"])
        // The folder a link out: nothing written, nothing read.
        try Data("precioso".utf8).write(to: outside.appendingPathComponent("p.jpg"))
        try fm.createSymbolicLink(at: caches.appendingPathComponent("likeness-b"), withDestinationURL: outside)
        XCTAssertFalse(PageLikeness.writeSmall(frame, to: caches.appendingPathComponent("likeness-b/q.jpg")))
        XCTAssertFalse(PageLikeness.writeSmall(frame, to: caches.appendingPathComponent("likeness-b/p.jpg")))
        XCTAssertNil(PageLikeness.readSmall(caches.appendingPathComponent("likeness-b/p.jpg")))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), ["p.jpg"])
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("p.jpg"), encoding: .utf8), "precioso")
        // A small page that is a link out, in its own folder: written over as a file of its own, the target untouched.
        try fm.createSymbolicLink(at: mine.appendingPathComponent("r.jpg"), withDestinationURL: outside.appendingPathComponent("p.jpg"))
        XCTAssertTrue(PageLikeness.writeSmall(frame, to: mine.appendingPathComponent("r.jpg")))
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("p.jpg"), encoding: .utf8), "precioso")
        XCTAssertEqual(try fm.attributesOfItem(atPath: mine.appendingPathComponent("r.jpg").path)[.type] as? FileAttributeType, .typeRegular)
        // An unfinished write left by a crash goes with the rest.
        try Data().write(to: mine.appendingPathComponent(".p.jpg.123456.tmp"))
        PageLikeness.removeOwnFolder(mine, root: caches)
        XCTAssertFalse(fm.fileExists(atPath: mine.path))
    }

    /// A capture with a layout and an outline, as the app's records have them.
    private func laidOut(_ record: CaptureRecord) -> CaptureRecord {
        var r = record
        let outline = Quad(topLeft: CGPoint(x: 101.25, y: 99.5), topRight: CGPoint(x: 3001.75, y: 103.125),
                           bottomRight: CGPoint(x: 2998.5, y: 2101.0625), bottomLeft: CGPoint(x: 98.375, y: 2097.5))
        r.layout = PageLayout(paper: CGRect(x: 100, y: 100, width: 2900.5, height: 2000.25), gutterX: 1550.125, tiltDegrees: 0.37,
                              outline: outline, leftPage: CGRect(x: 100, y: 95, width: 1450.5, height: 2010),
                              rightPage: CGRect(x: 1550.125, y: 96, width: 1450.25, height: 2008.5))
        r.quad = outline
        return r
    }

    /// The same page gives the same fingerprint every time, and after its record went through `book.json` (another
    /// launch); a different cut gives another (one page once gave five or six fingerprints in 40 calls).
    func testAPageAlwaysHasTheSameFingerprint() throws {
        let page = PageRecord(id: "c0001-L", file: "pages/c0001-L.jpg", side: .left, width: 1400, height: 2000, sharpness: 12.5)
        let capture = laidOut(CaptureRecord(id: "c0001", date: Date(), mode: .spread, role: .page, engine: "uvdoc", original: "originals/c0001.jpg",
                                            originalWidth: 5104, originalHeight: 3828, pages: [page]))
        let first = PageLikeness.fingerprint(page, of: capture)
        for _ in 0..<200 { XCTAssertEqual(PageLikeness.fingerprint(page, of: capture), first) }
        let encoder = JSONEncoder()
        let again = try JSONDecoder().decode(CaptureRecord.self, from: encoder.encode(capture))
        XCTAssertEqual(PageLikeness.fingerprint(again.pages[0], of: again), first)
        var moved = capture
        moved.layout?.gutterX = 1551
        XCTAssertNotEqual(PageLikeness.fingerprint(page, of: moved), first)
    }

    /// Pages with a layout keep their small pages through `save` and a launch: none is read again from the book.
    func testSmallPagesOfLaidOutPagesAreKept() throws {
        let folder = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        var manifest = try twoPages(in: folder)
        manifest.captures = manifest.captures.map(laidOut)
        let store = folder.appendingPathComponent("caches/likeness-teste.json")
        let first = PageLikeness(store: store)
        for c in manifest.captures { first.remember(c, folder: folder) }
        _ = first.samePage(in: manifest, folder: folder)("c0002", 0, "c0001", 0)
        first.save(keeping: manifest)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.deletingPathExtension().path).count, 2)
        let second = PageLikeness(store: store)
        _ = second.samePage(in: manifest, folder: folder)("c0001", 0, "c0002", 0)
        second.remember(manifest.captures[0], folder: folder)
        XCTAssertEqual(second.read, 0)
    }

    /// The caches' own folder a link out: nothing read from it, nothing written or removed in it; an answers' file that
    /// is a link is not read through, and is replaced by a file of its own.
    func testTheCachesFolderAndTheAnswersAreNeverFollowedThroughALink() throws {
        let fm = FileManager.default
        let root = TestImages.temporaryFolder()
        defer { try? fm.removeItem(at: root) }
        let outside = root.appendingPathComponent("fora"), linked = root.appendingPathComponent("Likeness")
        let uuid = "ABCDEF01-2345-6789-ABCD-EF0123456789"
        try fm.createDirectory(at: outside.appendingPathComponent("likeness-\(uuid)"), withIntermediateDirectories: true)
        try Data("{\"version\":\(PageLikeness.version),\"answers\":{\"x‖y\":1}}".utf8).write(to: outside.appendingPathComponent("likeness-\(uuid).json"))
        try Data("precioso".utf8).write(to: outside.appendingPathComponent("likeness-\(uuid)/pages_c0001_png.jpg"))
        try fm.createSymbolicLink(at: linked, withDestinationURL: outside)
        func list(_ u: URL) -> [String] { (fm.enumerator(atPath: u.path)?.allObjects as? [String] ?? []).sorted() }
        let before = list(outside)
        let manifest = try twoPages(in: root.appendingPathComponent("livro"))
        let likeness = PageLikeness(store: linked.appendingPathComponent("likeness-\(uuid).json"))
        for c in manifest.captures { likeness.remember(c, folder: root.appendingPathComponent("livro")) }
        _ = likeness.samePage(in: manifest, folder: root.appendingPathComponent("livro"))("c0002", 0, "c0001", 0)
        likeness.save(keeping: manifest)
        PageLikeness.mostBytes = 0
        PageLikeness.evict(in: linked)
        PageLikeness.mostBytes = 500_000_000
        XCTAssertEqual(list(outside), before)
        XCTAssertEqual(try String(contentsOf: outside.appendingPathComponent("likeness-\(uuid)/pages_c0001_png.jpg"), encoding: .utf8), "precioso")
        // The answers' file a link to a file outside that reads as answers: not read, and written over as a file.
        let caches = root.appendingPathComponent("Real")
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        let store = caches.appendingPathComponent("likeness-\(uuid).json")
        try fm.createSymbolicLink(at: store, withDestinationURL: outside.appendingPathComponent("likeness-\(uuid).json"))
        let other = PageLikeness(store: store)
        XCTAssertEqual(other.samePage(in: manifest, folder: root.appendingPathComponent("livro"))("x", 0, "y", 0), nil)
        _ = other.samePage(in: manifest, folder: root.appendingPathComponent("livro"))("c0002", 0, "c0001", 0)
        XCTAssertEqual(other.compared, 1, "the answers outside were not read")
        other.save(keeping: manifest)
        XCTAssertEqual(try fm.attributesOfItem(atPath: store.path)[.type] as? FileAttributeType, .typeRegular)
        XCTAssertEqual(list(outside), before)
        // Unfinished writes of the answers from before, ten minutes old, go.
        let leftover = caches.appendingPathComponent("likeness-\(uuid).json.sb-1a2b3c4d-XyZ123")
        try Data("x".utf8).write(to: leftover)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: leftover.path)
        PageLikeness.evict(in: caches, keeping: [store])
        XCTAssertFalse(fm.fileExists(atPath: leftover.path))
        XCTAssertTrue(fm.fileExists(atPath: store.path))
    }
}
