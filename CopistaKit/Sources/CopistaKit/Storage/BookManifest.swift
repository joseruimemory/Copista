import CoreGraphics
import Foundation

/// How a capture is turned into pages.
public enum CaptureMode: String, Codable, CaseIterable, Sendable {
    /// Decided for each photograph: an open book or a single page (see `automatic(paper:gutterX:)`). A capture
    /// records the mode that was used, never this one.
    case auto
    /// An open book: two pages, split at the gutter and flattened.
    case spread
    /// One flat sheet or a cover: straightened (perspective only).
    case single
    /// Keep the photograph as it is.
    case raw

    /// What the automatic mode makes of a photograph, from the paper found in it and its fold (in pixels): an open
    /// book when the paper lies wider than tall and the fold is near its middle, one page otherwise (a flat sheet,
    /// a cover). An open book of portrait pages is about 1.4 times wider than tall; a cover, about 0.7.
    public static func automatic(paper: CGRect, gutterX: Double?) -> CaptureMode {
        guard let gutterX, paper.width > 0, paper.height > 0 else { return .single }
        let lying = paper.width / paper.height >= 1.15
        let foldInTheMiddle = abs(gutterX - paper.midX) <= 0.15 * paper.width
        return lying && foldInTheMiddle ? .spread : .single
    }

    /// The same, for a layout in pixels.
    public static func automatic(for layout: PageLayout?) -> CaptureMode {
        guard let layout else { return .single }
        return automatic(paper: layout.paper, gutterX: layout.gutterX)
    }
}

/// What a capture is in the book. Covers are placed first and last when exporting. A capture keeps the role it was
/// given (`CaptureRecord.role`); the role it has in the book, with the covers nobody marked, is
/// `BookManifest.role(of:)`.
public enum PageRole: String, Codable, CaseIterable, Sendable {
    case page
    case frontCover
    case backCover
}

public enum PageSide: String, Codable, Sendable {
    case left
    case right
    case single
}

/// One processed page on disk.
public struct PageRecord: Codable, Identifiable, Equatable, Sendable {
    /// For example "c0007-L".
    public var id: String
    /// Path relative to the book folder.
    public var file: String
    public var side: PageSide
    public var width: Int
    public var height: Int
    /// Variance of the Laplacian of the page (higher is sharper); compare within one book.
    public var sharpness: Double?
    /// Fraction of blown-out pixels (reflections).
    public var glare: Double?
    /// The page number printed on the page, if it was read.
    public var printedNumber: String?
    /// Every number Vision read standing alone in the page's top and bottom bands (`PrintedNumbers.read`), most likely
    /// first: what the warning of skipped pages works on (the chosen number alone lost a reading, and gave «Faltam 2
    /// páginas entre a 29 e a 34» where all the numbers read gave «Saltaste as páginas 30 e 31»). Only numbers; the
    /// text of the page is not kept.
    public var printedCandidates: [Int]?

    public init(id: String, file: String, side: PageSide, width: Int, height: Int,
                sharpness: Double? = nil, glare: Double? = nil, printedNumber: String? = nil) {
        self.id = id
        self.file = file
        self.side = side
        self.width = width
        self.height = height
        self.sharpness = sharpness
        self.glare = glare
        self.printedNumber = printedNumber
    }
}

/// One photograph and the pages made from it.
public struct CaptureRecord: Codable, Identifiable, Equatable, Sendable {
    /// For example "c0007". Never reused within a book.
    public var id: String
    public var date: Date
    public var mode: CaptureMode
    /// The role given to the capture: marked by hand, or given when it was added (`copista-cli process --role`). Every
    /// picture of the app comes in as a page. What it is in the book, with the covers assumed from their place
    /// (`BookManifest.assumedCovers`), is `BookManifest.role(of:)`: what the strip, the export, the warning of skipped
    /// pages and `copista-cli` go by.
    public var role: PageRole
    /// True when the role was marked by hand (the inspector, the strip's menu, `copista-cli roles --set`): the capture
    /// is then never taken for a cover it was not marked as. Only a page needs it, since a cover is always one somebody
    /// gave. Absent from the books written before Copista 0.2.2, which assumed nothing.
    public var roleSetByHand: Bool?
    /// What produced the pages: "uvdoc", "vision", "crop", "none", or another program's name (`addExternal`).
    public var engine: String
    /// Path of the untouched photograph, relative to the book folder.
    public var original: String
    public var originalWidth: Int
    public var originalHeight: Int
    /// Where the paper and the gutter were found.
    public var layout: PageLayout?
    /// The outline of a single sheet or cover that was straightened, in pixels of the photograph.
    public var quad: Quad?
    /// True when the cut was adjusted by hand (the automatic detection is then not run again on reprocessing).
    public var manual: Bool?
    /// Extra files kept with the capture (for example a second image another program made with it), relative paths.
    public var extras: [String]?
    /// Things worth telling the user about this capture (for example that the gutter was not found).
    public var notes: [String]?
    /// A name given by hand (the spine, a loose sheet): on export to a folder, the file is named after it instead of
    /// a page number. The order in the book and in the PDF does not change.
    public var name: String?
    /// The degrees the photograph was turned back by before an open book was cut, when it lay tilted; the untouched
    /// photograph stays as it was taken.
    public var straightenedDegrees: Double?
    public var pages: [PageRecord]

    public init(id: String, date: Date, mode: CaptureMode, role: PageRole, engine: String, original: String,
                originalWidth: Int, originalHeight: Int, layout: PageLayout? = nil, extras: [String]? = nil,
                notes: [String]? = nil, pages: [PageRecord]) {
        self.id = id
        self.date = date
        self.mode = mode
        self.role = role
        self.engine = engine
        self.original = original
        self.originalWidth = originalWidth
        self.originalHeight = originalHeight
        self.layout = layout
        self.extras = extras
        self.notes = notes
        self.pages = pages
    }

    /// Whether the role was given rather than left to the book: a cover, or a page marked by hand.
    public var roleIsGiven: Bool { role != .page || roleSetByHand == true }
}

/// A cut set by hand in the crop editor, in pixels of the photograph.
public enum ManualGeometry: Codable, Equatable, Sendable {
    /// An open book: the paper's bounding box and the fold.
    case spread(paper: CGRect, gutterX: Double)
    /// A single sheet or a cover: its four corners (straightened by perspective).
    case single(quad: Quad)
    /// The photograph cropped to a rectangle.
    case raw(crop: CGRect)

    public var mode: CaptureMode {
        switch self {
        case .spread: return .spread
        case .single: return .single
        case .raw: return .raw
        }
    }

    /// The cut for a photograph of the given size, from an outline given in fractions of the picture (as the live
    /// view keeps it): the paper's box and fold for an open book, its corners for a single page, the box otherwise.
    public static func fromNormalized(_ layout: PageLayout, mode: CaptureMode, width: Int, height: Int) -> ManualGeometry {
        let w = Double(width), h = Double(height), p = layout.paper
        let box = CGRect(x: p.minX * w, y: p.minY * h, width: p.width * w, height: p.height * h)
        let used = mode == .auto ? CaptureMode.automatic(paper: box, gutterX: layout.gutterX.map { $0 * w }) : mode
        switch used {
        case .spread, .auto: return .spread(paper: box, gutterX: (layout.gutterX ?? p.midX) * w)
        case .single: return .single(quad: Quad(rect: box))
        case .raw: return .raw(crop: box)
        }
    }
}

/// The contents of `book.json`.
public struct BookManifest: Codable, Equatable, Sendable {
    public static let currentFormatVersion = 1

    public var formatVersion: Int
    /// Who the book is, for what is kept about it outside its folder (the comparisons of its pages, `PageLikeness`): a
    /// UUID, made with the book and kept when it is renamed or moved; given to older books the first time the app needs
    /// it (`Book.identity`). The date it was made could not serve: the file keeps it to the second, and two books made
    /// in one second shared it.
    public var id: String?
    public var title: String
    public var created: Date
    public var modified: Date
    /// Name and version of the application that wrote the file.
    public var application: String
    /// Pixels per inch of the photographs, when the scale has been calibrated.
    public var dpi: Double?
    /// The number the next capture will get.
    public var nextCaptureNumber: Int
    /// Captures in reading order.
    public var captures: [CaptureRecord]

    public init(title: String, application: String) {
        self.formatVersion = Self.currentFormatVersion
        self.id = UUID().uuidString
        self.title = title
        self.created = Date()
        self.modified = Date()
        self.application = application
        self.dpi = nil
        self.nextCaptureNumber = 1
        self.captures = []
    }

    /// Pages in the order they are exported: front cover, pages in capture order (left before right), back cover; each
    /// with the role of its capture in the book (`role(of:)`), which is what places it.
    public var orderedPages: [(capture: CaptureRecord, page: PageRecord, role: PageRole)] {
        let assumed = assumedCovers
        let roles = captures.map { (capture: $0, role: role(of: $0, assumed: assumed)) }
        return [PageRole.frontCover, .page, .backCover].flatMap { kind in
            roles.filter { $0.role == kind }.flatMap { entry in entry.capture.pages.map { (entry.capture, $0, kind) } }
        }
    }

    public var pageCount: Int { captures.reduce(0) { $0 + $1.pages.count } }

    // MARK: - Roles

    /// The covers nobody marked. Covers left unmarked were saved as pages: on export they took page numbers instead of
    /// `-cover` and `-back-cover`, and the check of skipped pages walked them as pages. A book photographed open begins
    /// and ends with its covers photographed shut, one page each: so the first capture, when it is a single page, is
    /// taken for the front cover, and the last, when it is one, for the back cover.
    ///
    /// Only in a scan that is clearly a book (not every scan is one): more than half of the captures between those two
    /// are open books. Never in a scan of loose sheets, documents, photographs or a series of single pages (no open
    /// book at all). What was marked always wins: once any capture is marked as a cover, by hand or when it was added,
    /// nothing is assumed in the book; never a capture marked as a page by hand, nor one with a name (a spine, a loose
    /// sheet: somebody said what it is). Marking one cover by hand therefore turns the other, if it
    /// was only assumed, back into a page, shown so in the strip and the inspector, where it is marked in one click. In
    /// doubt, nothing is assumed.
    ///
    /// Assumed when read, never written: `role` keeps only what was given, so the books written before read as they are
    /// on disk, nothing marked is ever written over, and the strip, the export, the warning of skipped pages and
    /// `copista-cli` all ask here. The first and the last capture of `captures`, by shape: a page moved in the strip
    /// lands between them (`capturesMoving`), so a move never changes what is assumed. While a book is being
    /// photographed, a picture of one page after the open books (a plate) is the back cover until the next open book is
    /// taken; and an open book taken after the back cover (a page forgotten) leaves it a page until that open book is
    /// moved back among the pages.
    public var assumedCovers: (front: String?, back: String?) {
        guard let first = captures.first, let last = captures.last, first.id != last.id else { return (nil, nil) }
        // The captures between the covers, by shape alone, so that what is marked does not change what the book is.
        let between = captures.dropFirst(first.mode == .single ? 1 : 0).dropLast(last.mode == .single ? 1 : 0)
        guard 2 * between.filter({ $0.mode == .spread }).count > between.count else { return (nil, nil) }
        guard !captures.contains(where: { $0.role != .page }) else { return (nil, nil) }
        func cover(_ capture: CaptureRecord) -> Bool {
            capture.mode == .single && !capture.roleIsGiven && (capture.name ?? "").isEmpty
        }
        return (cover(first) ? first.id : nil, cover(last) ? last.id : nil)
    }

    /// The role of a capture in the book: the one it was given, or a cover assumed from its place (`assumedCovers`).
    public func role(of capture: CaptureRecord) -> PageRole {
        role(of: capture, assumed: assumedCovers)
    }

    /// The role of capture `id` in the book; nil when it is not in the book.
    public func role(of id: String) -> PageRole? {
        captures.first { $0.id == id }.map { role(of: $0) }
    }

    /// Whether capture `id` is a cover by its place, nobody having marked it (`assumedCovers`).
    public func roleIsAssumed(_ id: String) -> Bool {
        let assumed = assumedCovers
        return assumed.front == id || assumed.back == id
    }

    private func role(of capture: CaptureRecord, assumed: (front: String?, back: String?)) -> PageRole {
        capture.id == assumed.front ? .frontCover : capture.id == assumed.back ? .backCover : capture.role
    }

    // MARK: - Order

    /// The captures that share the role of capture `id` in the book (`role(of:)`), in reading order: the run of the
    /// strip it can be moved in. The front covers come first and the back covers last by their role, wherever they are
    /// in `captures`, so a page moves among the pages, and a cover among the covers of its kind. Empty when `id` is not
    /// in the book.
    public func run(of id: String) -> [CaptureRecord] {
        let assumed = assumedCovers
        guard let record = captures.first(where: { $0.id == id }) else { return [] }
        let kind = role(of: record, assumed: assumed)
        return captures.filter { role(of: $0, assumed: assumed) == kind }
    }

    /// The captures in reading order after capture `id` is moved to `position` in its run (0 is the first of its role;
    /// beyond the ends, the end). The captures of the other roles keep their places. Nil when `id` is not in the book.
    public func capturesMoving(_ id: String, toRunPosition position: Int) -> [CaptureRecord]? {
        guard let index = captures.firstIndex(where: { $0.id == id }) else { return nil }
        let assumed = assumedCovers
        let kind = role(of: captures[index], assumed: assumed)
        var rest = captures
        let record = rest.remove(at: index)
        let others = rest.filter { role(of: $0, assumed: assumed) == kind }
        guard let last = others.last else { return captures }
        let target = max(0, min(others.count, position))
        if target < others.count, let before = rest.firstIndex(where: { $0.id == others[target].id }) {
            rest.insert(record, at: before)
        } else if let after = rest.firstIndex(where: { $0.id == last.id }) {
            rest.insert(record, at: after + 1)
        }
        return rest
    }
}
