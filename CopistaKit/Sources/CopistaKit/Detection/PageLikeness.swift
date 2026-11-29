import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

// Whether two page files show the same page, for the warning of skipped pages (`SkippedPages.SamePage`): a page that
// reads a number already passed is a page photographed again, or another page with a stray number, and only the
// pictures can tell.

extension PageMatch {
    /// The size two page files are drawn at to be compared (`samePage`): a page photographed again is cut a little
    /// differently each time, and both drawn at one size keep its text where it was, give or take a tile's shift.
    public static let pageFrameSize = (width: 360, height: 504)

    /// A page file in grey at `pageFrameSize`, for `samePage`.
    public static func pageFrame(_ image: CGImage) -> AnalysisFrame? {
        let (w, h) = pageFrameSize
        var pixels = [UInt8](repeating: 255, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? AnalysisFrame(width: w, height: h, pixels: pixels) : nil
    }

    /// A page file read small, as `pageFrame` draws it (nil when it cannot be read).
    public static func pageImage(fileAt url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 2 * pageFrameSize.height,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// A page file in grey at `pageFrameSize`, read small (nil when it cannot be read).
    public static func pageFrame(fileAt url: URL) -> AnalysisFrame? {
        pageImage(fileAt: url).flatMap(pageFrame)
    }

    /// A page file made ready to be compared, once: its grey frame, its edges, the frame reduced, and how many of its
    /// tiles have something on them.
    public struct PagePicture: Sendable {
        /// The page as drawn (what is kept small between launches).
        public let frame: AnalysisFrame
        /// The page without its long straight rules (`withoutRules`): what is compared.
        let clean: AnalysisFrame
        let edges: AnalysisFrame
        let coarse: AnalysisFrame
        let textured: Int

        public init(_ frame: AnalysisFrame) {
            let clean = PageMatch.withoutRules(frame)
            let edges = clean.horizontalGradient()
            self.frame = frame
            self.clean = clean
            self.edges = edges
            coarse = clean.coarse(PageMatch.reduction)
            textured = PageMatch.pageTiles(frame.width, frame.height)
                .filter { edges.deviation($0.xs, $0.ys) >= PageMatch.minimumTexture }.count
        }

        public init?(fileAt url: URL) {
            guard let frame = PageMatch.pageFrame(fileAt: url) else { return nil }
            self.init(frame)
        }
    }

    /// The page without its long straight rules, horizontal and vertical (with them, two
    /// different pages of one ruled table scored 0.65 to 0.70, «the same page», because the rules, at the same places
    /// on every page, matched and not the figures; and a stray number read in a table is exactly what asks for this
    /// comparison). A rule is a thin line of ink, a quarter of the page long or more, straight within ±5°: followed
    /// along each of eleven slopes, it may miss a sample here and there, and it must be thin (no ink two samples
    /// above or below it, or beside it, for most of its length), which a line of text never is. Its samples are painted
    /// over with the paper around them, so that what is left (the figures, the words, the pictures) decides.
    static func withoutRules(_ frame: AnalysisFrame) -> AnalysisFrame {
        let w = frame.width, h = frame.height
        guard w >= 32, h >= 32 else { return frame }
        let p = frame.pixels
        // The paper around each sample: the mean of a 31 × 31 box (an integral image), and ink 25 levels darker.
        var integral = [Int](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h {
            var row = 0
            for x in 0..<w {
                row += Int(p[y * w + x])
                integral[(y + 1) * (w + 1) + x + 1] = integral[y * (w + 1) + x + 1] + row
            }
        }
        var paper = [UInt8](repeating: 0, count: w * h)
        var ink = [Bool](repeating: false, count: w * h)
        let r = 15
        for y in 0..<h {
            let y0 = max(0, y - r), y1 = min(h, y + r + 1)
            for x in 0..<w {
                let x0 = max(0, x - r), x1 = min(w, x + r + 1)
                let sum = integral[y1 * (w + 1) + x1] - integral[y0 * (w + 1) + x1] - integral[y1 * (w + 1) + x0] + integral[y0 * (w + 1) + x0]
                let mean = sum / ((x1 - x0) * (y1 - y0))
                paper[y * w + x] = UInt8(mean)
                ink[y * w + x] = Int(p[y * w + x]) < mean - 25
            }
        }
        var rule = [Bool](repeating: false, count: w * h)
        // Each line along `length` steps: step k at (along, across) = (k, start + offsets[k]), on a grid `stride` apart
        // across and 1 along (rows: across is y; columns: across is x). Runs of ink within one sample of the line,
        // missing at most two steps in a row, a quarter of the page long, thin for 70 % of their steps, are rules.
        func lines(length: Int, width across: Int, minimum: Int, along: Int, sideways: Int, offsets: [Int]) {
            let reach = abs(offsets.last ?? 0) + 1
            for start in -reach..<(across + reach) {
                var first = -1, last = -1, steps = 0, thin = 0
                func close() {
                    if first >= 0, last - first + 1 >= minimum, 10 * thin >= 7 * steps {
                        for k in first...last {
                            let c = start + offsets[k]
                            for o in -1...1 where c + o >= 0 && c + o < across {
                                let i = k * along + (c + o) * sideways
                                if Int(p[i]) < Int(paper[i]) - 6 { rule[i] = true }
                            }
                        }
                    }
                    first = -1; last = -1; steps = 0; thin = 0
                }
                for k in 0..<length {
                    let c = start + offsets[k]
                    var here = false
                    for o in -1...1 where c + o >= 0 && c + o < across && ink[k * along + (c + o) * sideways] { here = true; break }
                    if here {
                        if first < 0 { first = k }
                        last = k
                        steps += 1
                        let above = c - 2 >= 0 && c - 2 < across && ink[k * along + (c - 2) * sideways]
                        let below = c + 2 >= 0 && c + 2 < across && ink[k * along + (c + 2) * sideways]
                        if !above && !below { thin += 1 }
                    } else if first >= 0, k - last > 2 {
                        close()
                    }
                }
                close()
            }
        }
        for degrees in -5...5 {
            let t = tan(Double(degrees) * .pi / 180)
            lines(length: w, width: h, minimum: w / 4, along: 1, sideways: w,
                  offsets: (0..<w).map { Int((Double($0) * t).rounded()) })
            lines(length: h, width: w, minimum: h / 4, along: w, sideways: 1,
                  offsets: (0..<h).map { Int((Double($0) * t).rounded()) })
        }
        guard rule.contains(true) else { return frame }
        var out = p
        for i in 0..<(w * h) where rule[i] { out[i] = paper[i] }
        return AnalysisFrame(width: w, height: h, pixels: out)
    }

    /// The similarity of two pages at or above which they are the same page, and at or below which they are not; in
    /// between, or with too little on the paper, it cannot be told, and `SkippedPages` tells what follows tentatively
    /// («Pode faltar… — confirma»). Measured on the 216 pages of three real books: 4284 pairs of different pages,
    /// up to 24 apart, scored at most 0.134 (26 too blank
    /// to tell); the same pages photographed again scored at least 0.596, over every way they were taken again: turned
    /// by 2° and 3° either way, 4 % and 6 % larger, 6 % smaller, moved 3 %, cut again around a glass weight on each side
    /// (5 to 8 % of mat in the cut, or 5 % of the page cut off), and turned 3°, 6 % larger and cut around a glass at
    /// once. With the tiles on their own (before), turned by 3°, 35 of the 216 were taken for other pages and 74 left to
    /// doubt, and all of it at once 9 and 97. Nearly blank pages (a title page, the back of a plate) cannot be told: nil.
    ///
    /// «Another page» is said only at 0.15 or less, just above the different pages and far below any page taken again:
    /// a «different» lets a page with a number already passed take a place of its own, and the numbering goes on past
    /// it, so a page taken again said to be another would hide a gap right after it (a gap must never go
    /// silent). Everything between 0.15 and 0.3 is doubt, and `SkippedPages` then tells the gap that follows as «Pode
    /// faltar… — confirma».
    ///
    /// The pictures are not alone in saying «the same page»: they are compared without their long rules
    /// (`withoutRules`); the numbers read on both pages must be the same; and the pictures must tell the page from the
    /// last one photographed, which it surely is not (`SkippedPages`). Two different pages of one ruled table still
    /// score 0.52 to 0.74 without their rules, the figures standing right-aligned in the same columns on every page
    /// (measured on twelve tables), so there the pictures decide nothing and it is doubt; index pages
    /// score 0.23 to 0.29, doubt; plates 0.13 to 0.15.
    public static var samePageAt = 0.3, otherPageAt = 0.15

    /// The similarity of two page files, the lower of the two ways, from −1 to 1; nil when either has fewer than a
    /// quarter of its tiles with something on them. One way only, a nearly blank page held by a glass weight found
    /// the glass, and little else, in every other page of the Lavrador (0.47 to 0.75); two nearly blank pages with the
    /// glass in the same place still matched both ways (0.73).
    public static func pageSimilarity(_ a: PagePicture, _ b: PagePicture) -> Double? {
        let fewest = columns * rows / 4
        // A page with text against a nearly blank one: not the same page (otherwise a stray 3 read on a page of text,
        // and p. 3 blank, is left to doubt).
        if max(a.textured, b.textured) >= fewest, 2 * min(a.textured, b.textured) < max(a.textured, b.textured) { return 0 }
        guard let ab = oneWay(a, b, fewest: fewest), let ba = oneWay(b, a, fewest: fewest) else { return nil }
        return min(ab, ba)
    }

    public static func pageSimilarity(_ a: AnalysisFrame, _ b: AnalysisFrame) -> Double? {
        pageSimilarity(PagePicture(a), PagePicture(b))
    }

    /// Whether two page files show the same page: nil when it cannot be told.
    public static func samePage(_ a: PagePicture, _ b: PagePicture) -> Bool? {
        guard let s = pageSimilarity(a, b) else { return nil }
        if s >= samePageAt { return true }
        if s <= otherPageAt { return false }
        return nil
    }

    public static func samePage(_ a: AnalysisFrame, _ b: AnalysisFrame) -> Bool? {
        samePage(PagePicture(a), PagePicture(b))
    }

    /// A tile of a page file: the 8 × 6 tiles of the page without its outer 6 %, as `similarity` cuts the paper.
    struct Tile {
        let xs: Range<Int>, ys: Range<Int>
        var centre: (x: Double, y: Double) {
            (Double(xs.lowerBound + xs.upperBound) / 2, Double(ys.lowerBound + ys.upperBound) / 2)
        }
    }

    static func pageTiles(_ width: Int, _ height: Int) -> [Tile] {
        let w = Double(width), h = Double(height)
        let inner = CGRect(x: 0, y: 0, width: w, height: h).insetBy(dx: w * 0.06, dy: h * 0.06)
        var out: [Tile] = []
        for ty in 0..<rows {
            for tx in 0..<columns {
                let x0 = Int(inner.minX + inner.width * Double(tx) / Double(columns))
                let x1 = Int(inner.minX + inner.width * Double(tx + 1) / Double(columns))
                let y0 = Int(inner.minY + inner.height * Double(ty) / Double(rows))
                let y1 = Int(inner.minY + inner.height * Double(ty + 1) / Double(rows))
                out.append(Tile(xs: x0..<x1, ys: y0..<y1))
            }
        }
        return out
    }

    /// How many of a page file's tiles have something on them.
    static func texturedTiles(_ frame: AnalysisFrame) -> Int { PagePicture(frame).textured }

    /// How far, in samples, a tile may lie from where the turn, scale and shift the tiles agree on put it, to count as
    /// agreeing; and how far each tile is looked for again once the page is laid onto the other.
    static let agreeing = 3.0, laidReach = 3

    /// One way: each textured tile of `a` looked for in `b` on its own, as `similarity` does (each tile moves by its
    /// own amount, so a page turned or cut a little differently is still found); then `b` laid onto `a` by the turn,
    /// scale and shift most tiles agree on, and each tile looked for again, close by. The better of the two medians.
    ///
    /// Why the second look: a tile looked for on its own is only moved, never turned or
    /// scaled, and the edges of the letters inside it stop matching when the page is turned by 3° or made 6 % larger:
    /// 27 of the 74 pages of the Lavrador turned by 3° were taken for other pages, and 15 of 16 cut again around a glass
    /// weight. The tiles still find where they went, and together they say how the page was turned: laid by it, the
    /// letters fall on the letters again. Two different pages do not agree on a turn (their tiles go anywhere), and a
    /// page laid by a turn they half agree on is looked for closer than on its own, so it can only score lower.
    static func oneWay(_ a: PagePicture, _ b: PagePicture, fewest: Int, laid: Bool = true) -> Double? {
        let k = reduction
        var found: [(tile: Tile, score: Double, dx: Int, dy: Int)] = []
        for t in pageTiles(a.frame.width, a.frame.height) where a.edges.deviation(t.xs, t.ys) >= minimumTexture {
            let near = a.coarse.bestCorrelation(with: b.coarse, t.xs.lowerBound / k..<t.xs.upperBound / k,
                                                t.ys.lowerBound / k..<t.ys.upperBound / k, around: (0, 0), reach: reach)
            let fine = a.edges.bestCorrelation(with: b.edges, t.xs, t.ys, around: (near.dx * k, near.dy * k), reach: fineReach)
            found.append((t, fine.correlation, fine.dx, fine.dy))
        }
        guard found.count >= fewest else { return nil }
        let alone = median(found.map(\.score))
        guard laid else { return alone }
        let moves = found.map { f -> Affine.Move in
            let c = f.tile.centre
            return Affine.Move(x: c.x, y: c.y, toX: c.x + Double(f.dx), toY: c.y + Double(f.dy), score: f.score)
        }
        guard let turn = Affine.agreed(by: moves, within: agreeing) else { return alone }
        let edges = b.clean.laid(by: turn).horizontalGradient()
        let again = found.map { a.edges.bestCorrelation(with: edges, $0.tile.xs, $0.tile.ys, around: (0, 0), reach: laidReach).correlation }
        return max(alone, median(again))
    }

    static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    /// A turn, scale and shift of a page (an affine map, `x' = a x + b y + tx`, `y' = c x + d y + ty`), as the tiles of a
    /// page found in another agree on it.
    struct Affine: Equatable {
        var a = 1.0, b = 0.0, tx = 0.0, c = 0.0, d = 1.0, ty = 0.0

        struct Move { let x, y, toX, toY, score: Double }

        func apply(_ x: Double, _ y: Double) -> (x: Double, y: Double) { (a * x + b * y + tx, c * x + d * y + ty) }

        /// Turned by at most 6°, each way 0.8 to 1.25 times as large, sheared by at most 4°: a page photographed again
        /// and cut again, which may be cut around a glass weight on one side.
        var plausible: Bool {
            let sx = (a * a + c * c).squareRoot(), sy = (b * b + d * d).squareRoot()
            let turnX = atan2(c, a), turnY = atan2(-b, d)
            let limit = 6 * Double.pi / 180, shear = 4 * Double.pi / 180
            return (0.8...1.25).contains(sx) && (0.8...1.25).contains(sy) && abs(turnX) <= limit && abs(turnY) <= limit
                && abs(turnX - turnY) <= shear
        }

        /// The map that fits the moves best (least squares), nil when they do not tell one (fewer than three, or all
        /// in a line).
        static func fitting(_ moves: [Move]) -> Affine? {
            guard moves.count >= 3 else { return nil }
            // The normal equations, the same for both rows: Σ [x y 1]ᵀ [x y 1].
            var sxx = 0.0, sxy = 0.0, sx = 0.0, syy = 0.0, sy = 0.0, n = 0.0
            var rx = (0.0, 0.0, 0.0), ry = (0.0, 0.0, 0.0)
            for m in moves {
                sxx += m.x * m.x; sxy += m.x * m.y; sx += m.x; syy += m.y * m.y; sy += m.y; n += 1
                rx.0 += m.x * m.toX; rx.1 += m.y * m.toX; rx.2 += m.toX
                ry.0 += m.x * m.toY; ry.1 += m.y * m.toY; ry.2 += m.toY
            }
            let det = sxx * (syy * n - sy * sy) - sxy * (sxy * n - sy * sx) + sx * (sxy * sy - syy * sx)
            guard abs(det) > 1e-6 * max(1, abs(sxx * syy * n)) else { return nil }
            func solve(_ r: (Double, Double, Double)) -> (Double, Double, Double) {
                let p = (r.0 * (syy * n - sy * sy) - sxy * (r.1 * n - sy * r.2) + sx * (r.1 * sy - syy * r.2)) / det
                let q = (sxx * (r.1 * n - r.2 * sy) - r.0 * (sxy * n - sy * sx) + sx * (sxy * r.2 - r.1 * sx)) / det
                let t = (sxx * (syy * r.2 - r.1 * sy) - sxy * (sxy * r.2 - r.1 * sx) + r.0 * (sxy * sy - syy * sx)) / det
                return (p, q, t)
            }
            let (a, b, tx) = solve(rx), (c, d, ty) = solve(ry)
            return Affine(a: a, b: b, tx: tx, c: c, d: d, ty: ty)
        }

        func distance(_ m: Move) -> Double {
            let p = apply(m.x, m.y)
            return ((p.x - m.toX) * (p.x - m.toX) + (p.y - m.toY) * (p.y - m.toY)).squareRoot()
        }

        /// The map most moves agree on, within `within` samples: tried through every three of the dozen best-matched
        /// tiles, kept when it is plausible and at least six tiles, and a third of them, agree; then fitted to those.
        /// Always the same answer for the same moves.
        static func agreed(by moves: [Move], within: Double) -> Affine? {
            let best = Array(moves.sorted { $0.score > $1.score }.prefix(12))
            guard best.count >= 3 else { return nil }
            var chosen: (map: Affine, agree: Int, error: Double)?
            for i in 0..<best.count {
                for j in (i + 1)..<best.count {
                    for k in (j + 1)..<best.count {
                        guard let map = fitting([best[i], best[j], best[k]]), map.plausible else { continue }
                        var agree = 0, error = 0.0
                        for m in moves { let e = map.distance(m); if e <= within { agree += 1; error += e } }
                        if chosen.map({ agree > $0.agree || (agree == $0.agree && error < $0.error) }) ?? true {
                            chosen = (map, agree, error)
                        }
                    }
                }
            }
            guard let c = chosen, c.agree >= max(6, moves.count / 3) else { return nil }
            let agreeing = moves.filter { c.map.distance($0) <= within }
            guard let fitted = fitting(agreeing), fitted.plausible else { return c.map }
            return fitted
        }
    }
}

extension AnalysisFrame {
    /// This frame laid onto another by `map` (which takes each sample of the other to where it is in this one):
    /// sample (x, y) of the result is this frame at `map(x, y)`, between samples by their neighbours; outside, the
    /// frame's mean, which has no edges.
    func laid(by map: PageMatch.Affine) -> AnalysisFrame {
        let fill = UInt8(max(0, min(255, mean.rounded())))
        var out = [UInt8](repeating: fill, count: pixels.count)
        let w = width, h = height
        pixels.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                for y in 0..<h {
                    // Along a row the source moves by (a, c) a sample.
                    var sx = map.b * Double(y) + map.tx, sy = map.d * Double(y) + map.ty
                    for x in 0..<w {
                        defer { sx += map.a; sy += map.c }
                        guard sx >= 0, sy >= 0, sx < Double(w - 1), sy < Double(h - 1) else { continue }
                        let x0 = Int(sx), y0 = Int(sy)
                        let fx = sx - Double(x0), fy = sy - Double(y0)
                        let i = y0 * w + x0
                        let top = Double(p[i]) * (1 - fx) + Double(p[i + 1]) * fx
                        let bottom = Double(p[i + w]) * (1 - fx) + Double(p[i + w + 1]) * fx
                        o[y * w + x] = UInt8(top * (1 - fy) + bottom * fy + 0.5)
                    }
                }
            }
        }
        return AnalysisFrame(width: w, height: h, pixels: out)
    }
}

/// The pages of one book compared for `SkippedPages`, kept from one picture to the next (otherwise
/// every picture compares again every page asked about since the first, each file read again from the disk, and
/// a picture of the Lavrador takes 1.2 s, more as the book grows). Each answer is kept for the two page files as they
/// are, and kept on the disk between launches (`store`): a page made again (its cut, its light) is a new file to it, and
/// pages moved or put away change nothing that was compared.
///
/// Each page is also kept small (the grey frame it is compared on, 360 × 504, in JPEG, about 72 kB: 22 MB for 300
/// pages), beside the answers, so that
/// a page photographed long ago is never read again from the book's disk: a page file read from an external spinning
/// disk busy with other work, took 0.4 s (52 of them 25.6 s, against 0.9 s for the 27 comparisons they
/// were read for). The app keeps the small page of each new picture as soon as it is made (`remember`), while its file is
/// still in memory. One at a time: on the processing queue.
public final class PageLikeness: @unchecked Sendable {
    /// Bumped whenever the comparison changes, so that answers of another comparison are not used.
    public static let version = 5
    /// Where the answers are kept between launches (nil: only in memory), and the small pages beside it, in a folder of
    /// the same name.
    public let store: URL?
    private var answers: [String: Int8] = [:]
    /// For each small page kept on the disk (by its file's name), the page it was made from (`fingerprint`).
    private var smallPages: [String: String] = [:]
    private var changed = false
    private var pictures: [String: PageMatch.PagePicture?] = [:]
    private var recent: [String] = []
    private let lock = NSLock()
    /// How many pictures are kept in memory (about 400 kB each).
    public var keep = 24
    /// How many comparisons and reads of page files were made, and the time they took, for the tests and the log.
    public private(set) var compared = 0, read = 0
    public private(set) var comparing = 0.0, reading = 0.0

    public init(store: URL?) {
        self.store = store
        // Read through the caches' folder opened as itself: never through a link, the folder's or the file's.
        guard let store, let root = OwnFolder(store.deletingLastPathComponent()) else { return }
        defer { root.close() }
        guard let data = root.read(store.lastPathComponent),
              let kept = try? JSONDecoder().decode(Kept.self, from: data), kept.version == Self.version else { return }
        answers = kept.answers
        smallPages = kept.smallPages ?? [:]
        root.touch(store.lastPathComponent)  // opened now: the last of the caches to go (`evict`)
    }

    private struct Kept: Codable {
        var version: Int
        var answers: [String: Int8]
        var smallPages: [String: String]?
    }

    private static let shelfLock = NSLock()
    nonisolated(unsafe) private static var shelf: [String: PageLikeness] = [:]

    /// The comparison of one book for as long as the application runs, one for each place its answers are kept. The
    /// first time, the caches of the other books are trimmed (`evict`).
    public static func shared(store: URL) -> PageLikeness {
        shelfLock.lock()
        defer { shelfLock.unlock() }
        if let known = shelf[store.path] { return known }
        if shelf.isEmpty, isStoreName(store.lastPathComponent) { evict(in: store.deletingLastPathComponent(), keeping: [store]) }
        let made = PageLikeness(store: store)
        shelf[store.path] = made
        return made
    }

    /// Where the answers of a book are kept: in the user's caches, by the book's identity (`BookManifest.id`, which
    /// stays when the scan is renamed or moved), and only when it is a UUID: anything else in `book.json` (a file
    /// written by hand or by another program) never becomes part of a path (otherwise an
    /// identity «x/../../../../vitima» could lead the cache out of its folder and delete a user's file). A book without
    /// a valid identity by the second it was made, as `book.json` keeps it.
    public static func store(for manifest: BookManifest, in caches: URL) -> URL {
        caches.appendingPathComponent("likeness-\(cacheID(of: manifest)).json")
    }

    /// The book's name in the caches: its UUID, written the one way Foundation writes it, or «t» and the second it was
    /// made. Only letters, digits and hyphens, never empty.
    static func cacheID(of manifest: BookManifest) -> String {
        if let id = manifest.id, let uuid = UUID(uuidString: id) { return uuid.uuidString }
        let seconds = manifest.created.timeIntervalSince1970
        return "t\(seconds.isFinite ? Int64(max(0, min(seconds, 1e15)).rounded(.down)) : 0)"
    }

    /// Whether a name is one this cache gives its answers: «likeness-», letters, digits or hyphens, «.json».
    static func isStoreName(_ name: String) -> Bool {
        guard name.hasPrefix("likeness-"), name.hasSuffix(".json") else { return false }
        let id = name.dropFirst("likeness-".count).dropLast(".json".count)
        return !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    /// Whether a name is one this cache gives its small pages: letters, digits, hyphens or underscores, «.jpg» (or
    /// «.png», as the version before kept them).
    static func isSmallName(_ name: String) -> Bool {
        guard name.hasSuffix(".jpg") || name.hasSuffix(".png") else { return false }
        let stem = name.dropLast(4)
        return !stem.isEmpty && stem.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// What is on the disk at `url`, the item itself and not what a link leads to.
    static func kind(_ url: URL) -> FileAttributeType? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
    }

    /// Whether `url` lies inside `root`, both standardised and with their links resolved.
    static func lies(_ url: URL, inside root: URL) -> Bool {
        let r = root.standardizedFileURL.resolvingSymlinksInPath().path
        let u = url.standardizedFileURL.resolvingSymlinksInPath().path
        return u.hasPrefix(r.hasSuffix("/") ? r : r + "/")
    }

    /// Whether a name is one of this cache's unfinished writes (`OwnFolder.write`): «.», a small page's name, a number,
    /// «.tmp». Left only by a write cut short; removed with the rest.
    static func isTemporaryName(_ name: String) -> Bool {
        guard name.hasPrefix("."), name.hasSuffix(".tmp") else { return false }
        let middle = name.dropFirst().dropLast(4)
        return !middle.isEmpty && middle.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }
    }

    /// A folder of this cache, opened as itself and never through a link (`O_NOFOLLOW`): everything written, read and
    /// removed inside it goes through the open folder (`openat`, `renameat`, `unlinkat`), so it stays inside it even if
    /// its name is swapped for a link meanwhile (otherwise a process swapping the folder of
    /// small pages for a link out, while the app wrote, could make it write outside).
    struct OwnFolder {
        let fd: Int32

        /// The folder `name` inside `parent`, made if missing when `create`; nil when it is a link or not a folder.
        init?(_ parent: URL, _ name: String, create: Bool = false) {
            // The parent not through a link either: the caches' own folder (`Likeness`) may not be one (with it
            // a link, everything would be written and read in the folder it leads to).
            let up = Darwin.open(parent.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard up >= 0 else { return nil }
            defer { Darwin.close(up) }
            if create { _ = mkdirat(up, name, 0o755) }
            let fd = openat(up, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            self.fd = fd
        }

        init?(_ folder: URL, create: Bool = false) {
            self.init(folder.deletingLastPathComponent(), folder.lastPathComponent, create: create)
        }

        func close() { Darwin.close(fd) }

        /// Whether `name` here is a plain file (a link is not followed).
        func isPlainFile(_ name: String) -> Bool {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return false }
            return info.st_mode & S_IFMT == S_IFREG
        }

        func size(_ name: String) -> Int {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { return 0 }
            return Int(info.st_size)
        }

        /// Removes a plain file named here; never a folder, never a link's target.
        @discardableResult
        func remove(_ name: String) -> Bool { isPlainFile(name) && unlinkat(fd, name, 0) == 0 }

        /// Removes the folder `name` here, only if it is empty and a folder.
        func removeEmptyFolder(_ name: String) { _ = unlinkat(fd, name, AT_REMOVEDIR) }

        /// Writes `data` as `name`: into a new file of its own here (`O_EXCL`, `O_NOFOLLOW`), renamed over `name` when
        /// whole; the unfinished file removed if anything fails.
        func write(_ data: Data, as name: String) -> Bool {
            let temporary = ".\(name).\(getpid())\(UInt32.random(in: 0...UInt32.max)).tmp"
            let file = openat(fd, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
            guard file >= 0 else { return false }
            let whole = data.withUnsafeBytes { buffer -> Bool in
                var done = 0
                while done < buffer.count {
                    let n = Darwin.write(file, buffer.baseAddress!.advanced(by: done), buffer.count - done)
                    if n <= 0 { return false }
                    done += n
                }
                return true
            }
            Darwin.close(file)
            guard whole, renameat(fd, temporary, fd, name) == 0 else {
                _ = unlinkat(fd, temporary, 0)
                return false
            }
            return true
        }

        /// The contents of the plain file `name` here (a link is not followed).
        func read(_ name: String) -> Data? {
            // Not through a link, and only a plain file: opened without waiting (a pipe in its place would hang the
            // open), and checked before it is read.
            let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard file >= 0 else { return nil }
            var info = stat()
            guard fstat(file, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { Darwin.close(file); return nil }
            return try? FileHandle(fileDescriptor: file, closeOnDealloc: true).readToEnd()
        }

        /// Marks the plain file `name` here as changed now (never through a link).
        func touch(_ name: String) {
            guard isPlainFile(name) else { return }
            _ = utimensat(fd, name, nil, AT_SYMLINK_NOFOLLOW)
        }

        /// When the plain file `name` here was last changed.
        func modified(_ name: String) -> Date? {
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
            return Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        }

        /// The names in this folder.
        func names() -> [String] {
            let copy = dup(fd)
            guard copy >= 0, let dir = fdopendir(copy) else { if copy >= 0 { Darwin.close(copy) }; return [] }
            defer { closedir(dir) }
            var out: [String] = []
            while let entry = readdir(dir) {
                let name = withUnsafePointer(to: entry.pointee.d_name) {
                    $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
                }
                if name != "." && name != ".." { out.append(name) }
            }
            return out
        }
    }

    /// Removes one file of this cache: only a plain file (never a folder, never a link, which is not followed), named
    /// as this cache names its files, in a folder inside `root` (or `root` itself). The one way a file here is deleted.
    @discardableResult
    static func removeOwnFile(_ url: URL, root: URL, named: (String) -> Bool) -> Bool {
        let name = url.lastPathComponent, parent = url.deletingLastPathComponent()
        guard named(name), parent.standardizedFileURL.path == root.standardizedFileURL.path || lies(parent, inside: root),
              let folder = OwnFolder(parent) else { return false }
        defer { folder.close() }
        return folder.remove(name)
    }

    /// Removes a folder of small pages: its own files (small pages, unfinished writes) first, then the folder itself,
    /// only if nothing else is left in it, and only if it is a plain folder (not a link) in `root`.
    static func removeOwnFolder(_ folder: URL, root: URL) {
        guard folder.deletingLastPathComponent().standardizedFileURL.path == root.standardizedFileURL.path,
              let up = OwnFolder(root), let own = OwnFolder(root, folder.lastPathComponent) else { return }
        defer { up.close() }
        for name in own.names() where isSmallName(name) || isTemporaryName(name) { own.remove(name) }
        own.close()
        up.removeEmptyFolder(folder.lastPathComponent)
    }

    /// How long a book's cache stays unopened, and how large all of them may grow, before they go (`evict`).
    public static var unusedDays = 60.0, mostBytes = 500_000_000

    /// Trims the caches in `caches` (untrimmed, about 1 to 2 GB for 50 books of 300 pages, and
    /// those of books gone never leave): those not opened in `unusedDays` go, and then the least recently opened ones
    /// until all of them fit in `mostBytes`. `keeping` stays whatever its age. Only this comparison's own files, in its
    /// own folder of the user's caches, which the system may also empty: nothing of the scans.
    public static func evict(in caches: URL, keeping: Set<URL> = [], now: Date = Date()) {
        // The caches' folder opened as itself: a link in its place is not this cache's, and nothing is touched there.
        guard let root = OwnFolder(caches) else { return }
        defer { root.close() }
        let names = root.names()
        let kept = Set(keeping.filter { $0.deletingLastPathComponent().standardizedFileURL.path == caches.standardizedFileURL.path }.map(\.lastPathComponent))
        var books: [(json: String, used: Date, bytes: Int, stale: Bool)] = []
        for name in names where isStoreName(name) && root.isPlainFile(name) {
            var bytes = root.size(name)
            if let own = OwnFolder(caches, String(name.dropLast(".json".count))) {
                for small in own.names() where isSmallName(small) { bytes += own.size(small) }
                own.close()
            }
            // Answers of another version of the comparison are of no use any more (those of the versions before were
            // kept under other names or by other fingerprints: they go now, once, and each book compares again).
            let version = root.read(name).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }?.version
            books.append((name, root.modified(name) ?? .distantPast, bytes, version != Self.version))
        }
        books.sort { $0.used < $1.used }
        var total = books.reduce(0) { $0 + $1.bytes }
        for b in books where !kept.contains(b.json) {
            let old = now.timeIntervalSince(b.used) > unusedDays * 86_400
            guard b.stale || old || total > mostBytes else { continue }
            removeOwnFolder(caches.appendingPathComponent(String(b.json.dropLast(".json".count))), root: caches)
            root.remove(b.json)
            total -= b.bytes
        }
        // Unfinished writes of the answers, left by a write cut short (this cache's own, and the ones Foundation's
        // atomic writes used to leave, «likeness-….json.sb-…»), once they are ten minutes old: not one being written.
        for name in names where isTemporaryName(name) || isOldTemporaryName(name) {
            if let changed = root.modified(name), now.timeIntervalSince(changed) > 600 { root.remove(name) }
        }
    }

    /// Whether a name is a temporary file of Foundation's atomic writes of the answers: «likeness-», an identity,
    /// «.json.sb-», letters, digits and hyphens.
    static func isOldTemporaryName(_ name: String) -> Bool {
        guard name.hasPrefix("likeness-"), let mark = name.range(of: ".json.sb-") else { return false }
        let id = name[name.index(name.startIndex, offsetBy: "likeness-".count)..<mark.lowerBound], tail = name[mark.upperBound...]
        func plain(_ s: Substring) -> Bool { !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } }
        return plain(id) && plain(tail)
    }

    /// What a page file is as far as comparing goes: its name, and what changes whenever it is made again.
    public static func fingerprint(_ page: PageRecord, of capture: CaptureRecord) -> String {
        [page.file, "\(page.width)x\(page.height)", number(page.sharpness), number(page.glare), capture.engine,
         number(capture.straightenedDegrees ?? 0), "\(capture.manual == true)", cut(of: capture)].joined(separator: "|")
    }

    /// The cut of a capture (its layout and its outline), written out field by field in a fixed order and hashed: the
    /// same cut gives the same text every time, in every launch. The layout encoded as JSON did not (a
    /// JSON encoder without sorted keys gave five or six spellings of one layout in 40 calls, and only 16
    /// of the 74 small pages of the Lavrador were kept, none after a launch).
    static func cut(of capture: CaptureRecord) -> String {
        var text = ""
        if let l = capture.layout {
            text += "paper " + rect(l.paper) + " gutter " + number(l.gutterX) + " tilt " + number(l.tiltDegrees)
            text += " outline " + quad(l.outline) + " left " + rect(l.leftPage) + " right " + rect(l.rightPage)
        }
        text += " quad " + quad(capture.quad)
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func number(_ value: Double?) -> String { value.map { String(format: "%.4f", $0) } ?? "-" }
    private static func rect(_ r: CGRect?) -> String {
        r.map { [$0.minX, $0.minY, $0.width, $0.height].map { number(Double($0)) }.joined(separator: ",") } ?? "-"
    }
    private static func quad(_ q: Quad?) -> String {
        q.map { [$0.topLeft, $0.topRight, $0.bottomRight, $0.bottomLeft].map { number(Double($0.x)) + "," + number(Double($0.y)) }.joined(separator: ";") } ?? "-"
    }

    /// A page as this comparison knows it: its fingerprint and its file's size and date (`key`), its file, and the name
    /// of its small page.
    public struct Page {
        public let key: String, url: URL, name: String
    }

    /// The file as it is on the disk: its size and the time it was last written, to the millisecond (otherwise
    /// a page file written over with another page, the record unchanged, keeps the old answer).
    static func stamp(_ url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let ms = Int(((values?.contentModificationDate?.timeIntervalSince1970 ?? 0) * 1000).rounded())
        return "\(values?.fileSize ?? -1)-\(ms)"
    }

    static func smallName(_ file: String) -> String {
        file.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? String($0) : "_" }.joined() + ".jpg"
    }

    static func page(_ record: PageRecord, of capture: CaptureRecord, folder: URL) -> Page {
        let url = folder.appendingPathComponent(record.file)
        return Page(key: fingerprint(record, of: capture) + "@" + stamp(url), url: url, name: smallName(record.file))
    }

    /// The fingerprint part of a key (without the file's stamp).
    static func printPart(_ key: String) -> Substring {
        key.lastIndex(of: "@").map { key[..<$0] } ?? Substring(key)
    }

    /// The comparison of the pages of `manifest`, the book in `folder`, for `SkippedPages`.
    public func samePage(in manifest: BookManifest, folder: URL) -> SkippedPages.SamePage {
        var captures: [String: CaptureRecord] = [:]
        for c in manifest.captures { captures[c.id] = c }
        var known: [String: Page] = [:]
        func page(_ capture: String, _ i: Int) -> Page? {
            guard let c = captures[capture], i < c.pages.count else { return nil }
            let id = "\(capture)#\(i)"
            if let p = known[id] { return p }
            let p = Self.page(c.pages[i], of: c, folder: folder)
            known[id] = p
            return p
        }
        return { [self] a, i, b, j in
            guard let x = page(a, i), let y = page(b, j) else { return nil }
            return same(x, y)
        }
    }

    /// Keeps the pages of a capture small: from `images` (the pages as just read, in order), or else from their files.
    /// Right after the picture, while the files are in memory.
    public func remember(_ capture: CaptureRecord, folder: URL, images: [CGImage?] = []) {
        lock.lock()
        defer { lock.unlock() }
        for (i, record) in capture.pages.enumerated() {
            let page = Self.page(record, of: capture, folder: folder)
            if i < images.count, let image = images[i], pictures[page.key] == nil, let frame = PageMatch.pageFrame(image) {
                keep(PageMatch.PagePicture(frame), for: page)
            } else {
                _ = picture(page)
            }
        }
    }

    private func keep(_ picture: PageMatch.PagePicture, for page: Page) {
        pictures[page.key] = picture
        recent.append(page.key)
        while recent.count > keep { pictures[recent.removeFirst()] = nil }
        if let small = smallFolder?.appendingPathComponent(page.name), smallPages[page.name] != page.key,
           Self.writeSmall(picture.frame, to: small) {
            smallPages[page.name] = page.key
            changed = true
        }
    }

    /// Whether two page files show the same page, kept for the two files as they are (`key`).
    public func same(_ x: Page, _ y: Page) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        let pair = [x.key, y.key].sorted().joined(separator: "‖")
        if let known = answers[pair] { return known < 0 ? nil : known == 1 }
        compared += 1
        let answer: Bool?
        if let p = picture(x), let q = picture(y) {
            let t0 = Date()
            answer = PageMatch.samePage(p, q)
            comparing += Date().timeIntervalSince(t0)
        } else {
            answer = nil
        }
        answers[pair] = answer.map { $0 ? 1 : 0 } ?? -1
        changed = true
        return answer
    }

    /// The folder of the small pages, beside the answers: used only if it is a plain folder (not a link) inside the
    /// caches' folder, or not there yet.
    private var smallFolder: URL? {
        guard let store, Self.isStoreName(store.lastPathComponent) else { return nil }
        let folder = store.deletingPathExtension()
        switch Self.kind(folder) {
        case nil: return folder
        case .typeDirectory?: return Self.lies(folder, inside: store.deletingLastPathComponent()) ? folder : nil
        default: return nil
        }
    }

    /// The picture of a page: in memory, or small on the disk, or else from its file (and then kept small).
    private func picture(_ page: Page) -> PageMatch.PagePicture? {
        if let known = pictures[page.key] {
            recent.removeAll { $0 == page.key }
            recent.append(page.key)
            return known
        }
        var made: PageMatch.PagePicture?
        let small = smallFolder?.appendingPathComponent(page.name)
        if let small, smallPages[page.name] == page.key, let frame = Self.readSmall(small) {
            made = PageMatch.PagePicture(frame)
        } else {
            read += 1
            let t0 = Date()
            let frame = PageMatch.pageFrame(fileAt: page.url)
            reading += Date().timeIntervalSince(t0)
            made = frame.map(PageMatch.PagePicture.init)
            if let frame, let small, Self.writeSmall(frame, to: small) {
                smallPages[page.name] = page.key
                changed = true
            }
        }
        pictures[page.key] = made
        recent.append(page.key)
        while recent.count > keep { pictures[recent.removeFirst()] = nil }
        return made
    }

    /// Writes a small page as `url` (`OwnFolder.write`, making its folder if missing; never through a link).
    static func writeSmall(_ frame: AnalysisFrame, to url: URL) -> Bool {
        let data = NSMutableData()
        guard let provider = CGDataProvider(data: Data(frame.pixels) as CFData),
              let image = CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: frame.width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                                  decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil)
        else { return false }
        // JPEG at 0.85: about 72 kB a page against 130 kB in PNG, and the comparison does not move.
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        // The caches' folder made if missing (a folder made where there is one, or a link, changes nothing); the folder
        // of small pages made inside it, as itself.
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent().deletingLastPathComponent(), withIntermediateDirectories: true)
        guard CGImageDestinationFinalize(destination), let folder = OwnFolder(url.deletingLastPathComponent(), create: true) else { return false }
        defer { folder.close() }
        return folder.write(data as Data, as: url.lastPathComponent)
    }

    /// A small page read back (`OwnFolder.read`: never through a link).
    static func readSmall(_ url: URL) -> AnalysisFrame? {
        guard let folder = OwnFolder(url.deletingLastPathComponent()) else { return nil }
        defer { folder.close() }
        guard let data = folder.read(url.lastPathComponent), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == PageMatch.pageFrameSize.width, image.height == PageMatch.pageFrameSize.height else { return nil }
        return PageMatch.pageFrame(image)
    }

    /// Keeps the answers on the disk, only those about pages still in the book, and the small pages of those pages
    /// only (a page put away, or made again, is not kept).
    public func save(keeping manifest: BookManifest) {
        lock.lock()
        defer { lock.unlock() }
        guard let store else { return }
        var now = Set<Substring>(), names = Set<String>()
        for c in manifest.captures {
            for p in c.pages {
                now.insert(Substring(Self.fingerprint(p, of: c)))
                names.insert(Self.smallName(p.file))
            }
        }
        let before = (answers.count, smallPages.count)
        answers = answers.filter { pair, _ in pair.components(separatedBy: "‖").allSatisfy { now.contains(Self.printPart($0)) } }
        smallPages = smallPages.filter { name, key in names.contains(name) && now.contains(Self.printPart(key)) }
        if (answers.count, smallPages.count) != before { changed = true }
        guard changed else { return }
        if let folder = smallFolder, let own = OwnFolder(folder) {
            for file in own.names() where (Self.isSmallName(file) && smallPages[file] == nil) || Self.isTemporaryName(file) {
                own.remove(file)
            }
            own.close()
        }
        // Written through the caches' folder opened as itself (a new file, renamed over the old one when whole): a link
        // in the folder's place, or in the file's, leads nowhere.
        try? FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let root = OwnFolder(store.deletingLastPathComponent()),
           let data = try? JSONEncoder().encode(Kept(version: Self.version, answers: answers, smallPages: smallPages)) {
            if root.write(data, as: store.lastPathComponent) { changed = false }
            root.close()
        }
    }
}
