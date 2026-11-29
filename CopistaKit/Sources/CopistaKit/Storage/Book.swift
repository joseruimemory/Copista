import Foundation

public enum BookError: Error, LocalizedError {
    case notABook(URL)
    case newerFormat(Int)
    case captureNotFound(String)
    case cannotCreate(String)
    /// A capture cannot be moved from a book into the same book.
    case sameBook
    /// The capture could not be copied into the other book; nothing was changed in the book it was in.
    case cannotTransfer(String)
    /// A file of the other book is where a copy of the capture would go (a file left there by hand, or by an old
    /// version): nothing is overwritten, and nothing was changed in the book the capture was in.
    case fileInTheWay(file: String, book: String)
    /// Another program holds the scan's lock (see `Book.commit`) for longer than a change may wait: nothing changed.
    case inUse(String)

    public var errorDescription: String? {
        switch self {
        case .notABook(let url): return "There is no book in \(url.path)."
        case .newerFormat(let v): return "This book was written by a newer version of Copista (format \(v))."
        case .captureNotFound(let id): return "Capture \(id) is not in this book."
        case .cannotCreate(let why): return "The book could not be created: \(why)"
        case .sameBook: return "The capture is already in this book."
        case .cannotTransfer(let why): return "The capture could not be moved to the other book: \(why)"
        case .fileInTheWay(let file, let book): return "The capture could not be moved: \(book) already has a file \(file)."
        case .inUse(let folder): return "The book \(folder) is being changed by another program; try again in a moment."
        }
    }
}

/// A book on disk: a folder with `book.json`, the untouched photographs in `originals/`, the processed pages in
/// `pages/`, and whatever was replaced or removed in `replaced/` (nothing is ever deleted).
///
/// There is one `Book` per folder in a process: `open` gives back the one already open, so the window, the
/// processing queue, a move to another book and an undo all change the same object, under its lock. Two objects of the
/// same book once existed in the app, and the older one, written after the other, dropped the photograph the other had
/// just added. As a second guard, against another program or anything that still holds an older copy,
/// every change is made on `book.json` as it is on disk at that moment: if the file changed since this object last
/// read or wrote it, its version is taken first, and the change applied to it (`commit`).
public final class Book: @unchecked Sendable {
    public static let manifestName = "book.json"
    public static let originalsFolder = "originals"
    public static let pagesFolder = "pages"
    public static let replacedFolder = "replaced"

    public let folder: URL
    private let lock = NSLock()
    private var stored: BookManifest
    /// `book.json` as this object last read or wrote it: what the file still holds, unless someone else wrote it.
    private var onDisk: Data

    /// A snapshot of the manifest.
    public var manifest: BookManifest { lock.withLock { stored } }

    private init(folder: URL, manifest: BookManifest, onDisk: Data) {
        self.folder = folder
        self.stored = manifest
        self.onDisk = onDisk
    }

    // MARK: - One object per folder

    /// The books open in this process, by folder. Weak: a book nobody holds is read again from disk when opened.
    private final class Registry: @unchecked Sendable {
        private final class Entry { weak var book: Book?; init(_ book: Book) { self.book = book } }
        private let lock = NSLock()
        private var entries: [String: Entry] = [:]

        func withLock<T>(_ body: (_ find: (URL) -> Book?, _ keep: (Book) -> Void) throws -> T) rethrows -> T {
            try lock.withLock {
                try body({ entries[Registry.key($0)]?.book }, { book in
                    entries = entries.filter { $0.value.book != nil }
                    entries[Registry.key(book.folder)] = Entry(book)
                })
            }
        }

        static func key(_ folder: URL) -> String { folder.standardizedFileURL.resolvingSymlinksInPath().path }
    }

    private static let registry = Registry()

    // MARK: - Creating and opening

    /// Creates a new book in a new folder inside `library`, named after the title.
    public static func create(title: String, in library: URL, application: String) throws -> Book {
        let fm = FileManager.default
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        let base = slug(for: title)
        var name = base, n = 2
        while fm.fileExists(atPath: library.appendingPathComponent(name).path) {
            name = "\(base)-\(n)"
            n += 1
        }
        let folder = library.appendingPathComponent(name, isDirectory: true)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            for sub in [originalsFolder, pagesFolder] {
                try fm.createDirectory(at: folder.appendingPathComponent(sub), withIntermediateDirectories: true)
            }
        } catch {
            throw BookError.cannotCreate(error.localizedDescription)
        }
        let book = Book(folder: folder, manifest: BookManifest(title: title, application: application), onDisk: Data())
        try book.commit { _ in }
        registry.withLock { _, keep in keep(book) }
        return book
    }

    /// The book in `folder`: the object already open for it in this process, brought up to date with `book.json` if
    /// someone else wrote it, or else a new one read from the file.
    public static func open(_ folder: URL) throws -> Book {
        try registry.withLock { find, keep in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(manifestName)) else {
                throw BookError.notABook(folder)
            }
            if let book = find(folder) {
                book.lock.withLock { book.adopt(data) }
                return book
            }
            let book = Book(folder: folder, manifest: try decodeManifest(data), onDisk: data)
            keep(book)
            return book
        }
    }

    /// `book.json` of `folder` as it is on disk, read without opening the book (for checks and tests).
    public static func manifestOnDisk(_ folder: URL) throws -> BookManifest {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(manifestName)) else {
            throw BookError.notABook(folder)
        }
        return try decodeManifest(data)
    }

    private static func decodeManifest(_ data: Data) throws -> BookManifest {
        let manifest = try decoder.decode(BookManifest.self, from: data)
        guard manifest.formatVersion <= BookManifest.currentFormatVersion else {
            throw BookError.newerFormat(manifest.formatVersion)
        }
        return manifest
    }

    /// A folder-safe name: lower case, no accents, words joined by hyphens.
    public static func slug(for title: String) -> String {
        let folded = title.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en"))
            .lowercased()
        var out = ""
        var lastWasHyphen = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar), scalar.isASCII {
                out.unicodeScalars.append(scalar)
                lastWasHyphen = false
            } else if !lastWasHyphen {
                out.append("-")
                lastWasHyphen = true
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        if out.count > 80 { out = String(out.prefix(80)) }
        return out.isEmpty ? "book" : out
    }

    // MARK: - Paths

    public func url(for relativePath: String) -> URL { folder.appendingPathComponent(relativePath) }

    private var manifestURL: URL { folder.appendingPathComponent(Self.manifestName) }

    // MARK: - Changing the book

    /// Reserves the identifier of the next capture ("c0001", "c0002", …). Identifiers are never reused, and never one a
    /// capture of the book already has (a `nextCaptureNumber` behind its captures, written by hand or by an old bug).
    public func reserveCaptureID() throws -> String {
        try commit { manifest in
                let used = Set(manifest.captures.map(\.id))
                var number = manifest.nextCaptureNumber
                while used.contains(String(format: "c%04d", number)) { number += 1 }
                manifest.nextCaptureNumber = number + 1
                return String(format: "c%04d", number)
            }
    }

    /// The book's identity (`BookManifest.id`), given to it now if it has none (a book made before it was kept), in
    /// `book.json`, without changing the date it was last changed.
    public func identity() throws -> String {
        if let id = manifest.id { return id }
        return try commit(touch: false) { manifest in
            if let id = manifest.id { return id }
            let id = UUID().uuidString
            manifest.id = id
            return id
        }
    }

    public func append(_ capture: CaptureRecord) throws {
        try commit { $0.captures.append(capture) }
    }

    /// Replaces the record of a capture, keeping its place in the book. Everything in it is written over, the name and
    /// the role too: to change some of its fields, `updateCapture`.
    public func update(_ capture: CaptureRecord) throws {
        try commit { manifest in
            manifest.captures[try Self.index(of: capture.id, in: manifest)] = capture
        }
    }

    /// Changes a capture's record as it is in the book now, on `book.json` as it is on disk: only the fields `change`
    /// sets move. What the pipeline makes over seconds (the pages, the layout) is written this way, so that a name or
    /// a role given meanwhile stays (otherwise «Tratar de novo» puts the role back to «page» and takes
    /// the name away, from the whole record read before the pages were made). Returns the record as written.
    @discardableResult
    public func updateCapture(id: String, _ change: (inout CaptureRecord) throws -> Void) throws -> CaptureRecord {
        try commit { manifest in
            let i = try Self.index(of: id, in: manifest)
            try change(&manifest.captures[i])
            return manifest.captures[i]
        }
    }

    /// Marks what a capture is, by hand (the inspector, the strip's menu, `copista-cli roles --set`): it is never taken
    /// for a cover it was not marked as again (`BookManifest.assumedCovers`), and a cover marked anywhere in the book
    /// stops a cover of its kind being assumed.
    public func setRole(_ role: PageRole, forCapture id: String) throws {
        try commit { manifest in
            let i = try Self.index(of: id, in: manifest)
            manifest.captures[i].role = role
            manifest.captures[i].roleSetByHand = true
        }
    }

    /// Names a capture, or takes its name away (`nil` or blank).
    public func setName(_ name: String?, forCapture id: String) throws {
        try commit { manifest in
            let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
            manifest.captures[try Self.index(of: id, in: manifest)].name = trimmed?.isEmpty == false ? trimmed : nil
        }
    }

    /// Moves a capture to another position in reading order.
    public func moveCapture(id: String, to newIndex: Int) throws {
        try commit { manifest in
            let record = manifest.captures.remove(at: try Self.index(of: id, in: manifest))
            manifest.captures.insert(record, at: max(0, min(manifest.captures.count, newIndex)))
        }
    }

    /// Moves a capture within the captures of its role, to `position` among them (see `BookManifest.capturesMoving`):
    /// what the strip shows when a page is dragged between others, or moved left or right. Returns where the capture
    /// was in `captures`, to put it back there (`moveCapture(id:to:)`). Nothing is written when nothing moves.
    @discardableResult
    public func moveCapture(id: String, toRunPosition position: Int) throws -> Int {
        do {
            // Worked out on the book as it is on disk, under the lock of `commit` (another program may change it).
            var unchanged = false
            let index = try commit(unlessUnchanged: { unchanged }) { manifest in
                guard let index = manifest.captures.firstIndex(where: { $0.id == id }),
                      let moved = manifest.capturesMoving(id, toRunPosition: position)
                else { throw BookError.captureNotFound(id) }
                unchanged = moved.map(\.id) == manifest.captures.map(\.id)
                manifest.captures = moved
                return index
            }
            return index
        }
    }

    public func setTitle(_ title: String) throws {
        try commit { $0.title = title }
    }

    public func setDPI(_ dpi: Double?) throws {
        try commit { $0.dpi = dpi }
    }

    /// Takes a capture out of the book. Its photograph and pages are moved to `replaced/`, never deleted. The record
    /// leaves `book.json` first: should moving a file fail, it stays in the book's folder, out of the book, but no
    /// record is left pointing at a file that is gone.
    @discardableResult
    public func removeCapture(id: String) throws -> CaptureRecord {
        let record = try commit { manifest in manifest.captures.remove(at: try Self.index(of: id, in: manifest)) }
        try moveToReplaced(files: [record.original] + (record.extras ?? []) + record.pages.map(\.file), tag: id)
        return record
    }

    /// Moves page files of a capture to `replaced/` (used before writing reprocessed pages).
    public func retirePages(of capture: CaptureRecord) throws {
        _ = try moveToReplaced(files: capture.pages.map(\.file), tag: capture.id)
    }

    private static func index(of id: String, in manifest: BookManifest) throws -> Int {
        guard let index = manifest.captures.firstIndex(where: { $0.id == id }) else { throw BookError.captureNotFound(id) }
        return index
    }

    /// Moves files of the book into a new folder of `replaced/` named after `tag` and the time, and returns it.
    @discardableResult
    private func moveToReplaced(files: [String], tag: String) throws -> URL {
        let fm = FileManager.default
        // A scan moved or put in the Trash outside Copista is not made again here, as an empty folder of `replaced/`.
        guard fm.fileExists(atPath: folder.path) else { throw BookError.notABook(folder) }
        let stamp = Self.stampFormatter.string(from: Date())
        let destination = folder.appendingPathComponent(Self.replacedFolder).appendingPathComponent("\(tag)-\(stamp)")
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        for relative in files {
            let source = url(for: relative)
            guard fm.fileExists(atPath: source.path) else { continue }
            var target = destination.appendingPathComponent(source.lastPathComponent)
            var n = 2
            while fm.fileExists(atPath: target.path) {
                target = destination.appendingPathComponent("\(n)-\(source.lastPathComponent)")
                n += 1
            }
            try fm.moveItem(at: source, to: target)
        }
        return destination
    }

    // MARK: - Moving a capture to another book

    /// A capture moved to another book, and what is needed to put it back.
    public struct Transfer: Sendable {
        /// The capture as it is now in the other book, under its new identifier, at the end of the book.
        public let record: CaptureRecord
        /// Its identifier in the book it came from.
        public let formerID: String
        /// Where it was in the captures of the book it came from.
        public let formerIndex: Int
        /// Where the files it had in the book it came from are now: in the Trash, or in that book's `replaced/`
        /// folder when they could not go to the Trash. Nil when they could not be moved at all (they stay where they
        /// were, no longer in the book).
        public let formerFiles: URL?
    }

    /// Moves a capture to the end of another book: its photograph, its extras and its pages are copied into `target`
    /// under the next identifier of that book (`nextCaptureNumber`), and the record is added there; only then is the
    /// capture taken out of `source`, and its files there go to the Trash (by `discard`) through a folder of
    /// `source`'s `replaced/`, named after the capture and the other book.
    ///
    /// The target is written first. If copying or adding fails, the copies made so far go to the target's
    /// `replaced/` folder and `source` is untouched; if taking the capture out of `source` fails, the capture is
    /// taken out of the target again. Nothing is deleted.
    public static func transferCapture(id: String, from source: Book, to target: Book,
                                       discard: (URL) throws -> URL = Book.moveToTrash) throws -> Transfer {
        guard source !== target, Registry.key(source.folder) != Registry.key(target.folder) else { throw BookError.sameBook }
        let captures = source.lock.withLock { source.refresh(); return source.stored.captures }
        guard let formerIndex = captures.firstIndex(where: { $0.id == id }) else { throw BookError.captureNotFound(id) }
        let record = captures[formerIndex]
        let newID = try target.reserveCaptureID()

        // 1. The copies and the record in the target.
        let fm = FileManager.default
        let targetTitle = target.manifest.title
        var copied: [String] = []
        func renamed(_ name: String) -> String { name.hasPrefix(id) ? newID + name.dropFirst(id.count) : "\(newID)-\(name)" }
        func copyIn(_ relative: String) throws -> String {
            let folder = (relative as NSString).deletingLastPathComponent
            let name = renamed((relative as NSString).lastPathComponent)
            let newRelative = folder.isEmpty ? name : folder + "/" + name
            let destination = target.url(for: newRelative)
            guard !fm.fileExists(atPath: destination.path) else {
                throw BookError.fileInTheWay(file: newRelative, book: targetTitle)
            }
            // The other scan moved or put in the Trash meanwhile: not made again.
            guard fm.fileExists(atPath: target.folder.path) else { throw BookError.notABook(target.folder) }
            try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: source.url(for: relative), to: destination)
            copied.append(newRelative)
            return newRelative
        }
        var moved = record
        do {
            moved.id = newID
            moved.original = try copyIn(record.original)
            moved.extras = try record.extras?.map(copyIn)
            moved.pages = try record.pages.map { page in
                var copy = page
                copy.id = renamed(page.id)
                copy.file = try copyIn(page.file)
                return copy
            }
            try target.append(moved)
        } catch {
            if !copied.isEmpty { _ = try? target.moveToReplaced(files: copied, tag: newID) }
            if error is BookError { throw error }
            throw BookError.cannotTransfer(error.localizedDescription)
        }

        // 2. Out of the source.
        do {
            _ = try source.commit { manifest in manifest.captures.remove(at: try Self.index(of: id, in: manifest)) }
        } catch {
            _ = try? target.removeCapture(id: newID)
            throw error
        }

        // 3. The source's files: to the Trash, through its `replaced/` folder. A failure here loses nothing.
        let files = [record.original] + (record.extras ?? []) + record.pages.map(\.file)
        let tag = "\(id)-moved-to-\(target.folder.lastPathComponent)"
        let folder = try? source.moveToReplaced(files: files, tag: tag)
        let formerFiles = folder.map { (try? discard($0)) ?? $0 }
        return Transfer(record: moved, formerID: id, formerIndex: formerIndex, formerFiles: formerFiles)
    }

    /// Moves a file or a folder to the Trash of its volume (on an external disk, its `.Trashes`), and says where it is.
    public static func moveToTrash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return (result as URL?) ?? url
    }

    // MARK: - Writing

    /// Takes what someone else wrote to `book.json` since this object last read or wrote it as the book now. A file
    /// that cannot be read as a book (or one of a newer format) is not taken. Call with the lock held.
    private func adopt(_ data: Data) {
        guard data != onDisk, let theirs = try? Self.decodeManifest(data) else { return }
        stored = theirs
        onDisk = data
    }

    /// Brings the book up to date with `book.json` (see `adopt`). Call with the lock held.
    private func refresh() {
        if let data = try? Data(contentsOf: manifestURL) { adopt(data) }
    }

    /// Changes the book and writes `book.json` atomically, with the lock held. The change is made on the book as the
    /// file is now (`refresh`), never on an older copy: a write cannot drop a capture someone else added, nor bring
    /// back one they took out. If the change or the write fails, the book stays as it was. A folder that is gone (in
    /// the Trash) is not made again: the write fails. `unlessUnchanged`, asked after the change, skips the write.
    ///
    /// Between processes (the app and `copista-cli`, two copies of the app), the reading and the writing are one step
    /// under an exclusive lock on the scan's folder (`flock`, which the system lets go if a process dies holding it):
    /// without it, a stress test of three processes writing one book kept 211 of 600 additions, with repeated
    /// numbers, and brought back 62 removed pages; with the lock, none lost (`BookOwnershipTests`).
    @discardableResult
    private func commit<T>(unlessUnchanged unchanged: () -> Bool = { false }, touch: Bool = true,
                           _ change: (inout BookManifest) throws -> T) throws -> T {
        // The other processes' lock first, waited for with nothing of this object held: the window reading the book
        // (`manifest`) never waits behind a change that waits for another program (otherwise the
        // window stands still 6 s while another process holds the lock). Then this object's own lock, for the change.
        try withFolderLock {
            try lock.withLock {
                refresh()
                var next = stored
                let result = try change(&next)
                if unchanged() { return result }
                if touch { next.modified = Date() }
                let data = try Self.encoder.encode(next)
                try data.write(to: manifestURL, options: .atomic)
                stored = next
                onDisk = data
                return result
            }
        }
    }

    /// How long a change waits for another process holding the scan's lock: briefly on the main thread, which must
    /// never freeze (otherwise a process stuck with the lock freezes the app), longer elsewhere. Another
    /// Copista or `copista-cli` holds it for milliseconds.
    public static var lockWait: (main: TimeInterval, other: TimeInterval) = (0.5, 10)

    /// Runs `body` holding the lock on the scan's folder that every process writing this book takes (see `commit`).
    /// The lock is on the folder itself, not on a file of its own: nothing is added to the scan, and `book.json`, which
    /// an atomic write replaces, is never what is locked. It is tried without waiting, again every 10 ms, for
    /// `lockWait`; past that, nothing changes and `BookError.inUse` says why. A folder that is gone runs `body` as it
    /// is (its write fails); a volume that does not lock folders (a network share, perhaps), with the lock of this
    /// process only.
    private func withFolderLock<T>(_ body: () throws -> T) throws -> T {
        let fd = Darwin.open(folder.path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return try body() }
        defer { close(fd) }
        let deadline = Date().addingTimeInterval(Thread.isMainThread ? Self.lockWait.main : Self.lockWait.other)
        var locked = false
        while true {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { locked = true; break }
            let why = errno
            if why == EWOULDBLOCK || why == EINTR {
                guard Date() < deadline else { throw BookError.inUse(folder.lastPathComponent) }
                usleep(10_000)
                continue
            }
            break  // locks not supported here: this process's lock only
        }
        defer { if locked { flock(fd, LOCK_UN) } }
        return try body()
    }

    // MARK: - Encoding

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}

/// What the list of books shows, read without opening every book fully.
public struct BookSummary: Identifiable, Hashable, Sendable {
    public var id: URL { folder }
    public let folder: URL
    public let title: String
    public let pageCount: Int
    public let modified: Date
    /// Relative path of the first page, for a cover thumbnail.
    public let firstPage: String?
}

public enum Library {
    /// The books in a folder (sub-folders that contain a `book.json`), most recently changed first.
    public static func books(in root: URL) -> [BookSummary] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey],
                                                        options: [.skipsHiddenFiles])
        else { return [] }
        var result: [BookSummary] = []
        for entry in entries {
            guard (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true,
                  let book = try? Book.open(entry)
            else { continue }
            let manifest = book.manifest
            result.append(BookSummary(folder: entry, title: manifest.title, pageCount: manifest.pageCount,
                                      modified: manifest.modified, firstPage: manifest.orderedPages.first?.page.file))
        }
        return result.sorted { $0.modified > $1.modified }
    }
}
