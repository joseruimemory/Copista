import Foundation

/// Watches a folder for changes made outside the app (in the Finder), with the kernel's own notice on the folder:
/// kqueue, through `DispatchSource`, on a descriptor opened for events only (not FSEvents). Nothing is polled, and
/// nothing runs while nothing changes. The descriptor holds the folder: when its disk is ejected the watch ends
/// (`.revoke`), and the app makes it again when a disk is mounted (`AppModel.watchLibrary`). Used for the scans'
/// folder, where a scan added, renamed or taken away changes the list, and for the open scan's own folder, which tells
/// when it is renamed, moved or put in the Trash.
///
/// What the notice covers: on the scans' folder, an entry added, removed or renamed in it (`.write`); on a scan's
/// folder, the folder itself renamed or moved, to the Trash too (`.rename`), or deleted (`.delete`). Writing inside a
/// scan (a picture, `book.json`) does not touch the scans' folder: the list is not read again for every picture.
///
/// Notices that come close together are told once, `settle` after the last (a folder dragged in the Finder makes
/// several). The descriptor follows the folder wherever it goes on its volume: `currentPath` says where it is now.
public final class FolderWatch: @unchecked Sendable {
    public let folder: URL
    private let source: DispatchSourceFileSystemObject
    private let descriptor: Int32
    private let lock = NSLock()
    private var pending: DispatchWorkItem?
    private var cancelled = false

    /// Starts watching `folder` (nil if it cannot be opened: it is not there). `handler` runs on `queue`.
    public init?(_ folder: URL, events: DispatchSource.FileSystemEvent, settle: TimeInterval = 0.3,
                 queue: DispatchQueue = .main, handler: @escaping @Sendable () -> Void) {
        let fd = Darwin.open(folder.path, O_EVTONLY | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        self.folder = folder
        self.descriptor = fd
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: queue)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            let item = DispatchWorkItem(block: handler)
            self.lock.withLock {
                self.pending?.cancel()
                self.pending = item
            }
            queue.asyncAfter(deadline: .now() + settle, execute: item)
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
    }

    /// Where the folder is now (it may have been renamed, moved, or put in the Trash since it was opened); nil when it
    /// cannot be told (deleted).
    public var currentPath: URL? {
        lock.withLock {
            guard !cancelled else { return nil }
            var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
            guard fcntl(descriptor, F_GETPATH, &buffer) != -1 else { return nil }
            return URL(fileURLWithPath: String(cString: buffer), isDirectory: true)
        }
    }

    /// Stops watching. Called by itself when the watch is let go.
    public func cancel() {
        let item: DispatchWorkItem? = lock.withLock {
            guard !cancelled else { return nil }
            cancelled = true
            return pending
        }
        item?.cancel()
        if !source.isCancelled { source.cancel() }
    }

    deinit { cancel() }
}

/// Where a scan's folder went when it is no longer where it was.
public enum ScanWhereabouts: Equatable, Sendable {
    /// Still in the scans' folder, under another name (renamed in the Finder).
    case renamed(URL)
    /// Out of the scans' folder: in the Trash, elsewhere, or deleted.
    case gone
}

extension ScanWhereabouts {
    /// Where the scan that was at `old` is, from where its folder is now (`FolderWatch.currentPath`, nil if unknown),
    /// for a library at `library`. A folder still at `old` is not gone (nil).
    public static func of(_ old: URL, now: URL?, library: URL) -> ScanWhereabouts? {
        let fm = FileManager.default
        func key(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }
        if let now, key(now) == key(old), fm.fileExists(atPath: old.appendingPathComponent(Book.manifestName).path) {
            return nil
        }
        if now == nil, fm.fileExists(atPath: old.appendingPathComponent(Book.manifestName).path) { return nil }
        if let now, key(now.deletingLastPathComponent()) == key(library),
           fm.fileExists(atPath: now.appendingPathComponent(Book.manifestName).path) {
            return .renamed(now)
        }
        return .gone
    }
}
