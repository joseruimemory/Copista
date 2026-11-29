import CoreGraphics
import Foundation

/// Squares a flattened page by its printed rules: when the page carries a ruled frame (a full-page table), what is
/// left of a perspective or a shear after the dewarper is measured on its long straight rules and taken away with one
/// projective transform, so that the frame comes out a rectangle.
///
/// UVDoc flattens the paper by its outline, and on a page whose outline it misjudges the print comes out skewed: the
/// full-page tables of pp. 42 and 44 of «A Horta Familiar» were trapezoids, the corner at the spine pulled by about
/// 2° (measured page by page). `FoldMask` takes away the cause it had there; what remains is a fan
/// of under a degree (c0024-L: the horizontal rules from +0.7° at the top to +1.7° at the bottom), which no outline
/// can show but the rules of a table do. A table's rules are the most reliable straight lines a page has: dark,
/// thin, long, and printed straight and square.
///
/// It is applied only when it is sure, and otherwise the page is given back untouched (the same bytes):
/// - at least two vertical rules spanning half the page's height and two horizontal ones spanning half its width,
///   the outermost far apart (`minimumFrame`), each straight to within 2 px;
/// - the frame's four corners (where its outermost rules cross) inside the page, and the transform moving none of
///   them more than 4 % of the page's shorter side (more is not a residual: something else was found);
/// - at least one more long rule than the frame's four, and after the transform every long rule, the frame's and the
///   others, square to the frame within `tolerance` (0.5°), and the rules' scatter at most half of what it was
///   (a perspective moves all of them together; a curve, or rules not printed square, would not follow);
/// - a correction worth making: a corner moved by at least 1.5 px.
/// The frame keeps its mean rotation: the page is not deskewed, only squared (on p. 44 the table, and the title above
/// it, are printed turned 1.3° on the leaf, and stay so).
///
/// On the 104 pages of two books («A Horta Familiar» and «Sobre as Relações») it squared the four full-page tables, pp. 41 to 44 (the worst
/// rule from 0.6°–0.8° off square to 0.2°–0.3°, a corner moved 5 to 10 px; the frame's corners, as Vision finds them,
/// then within 0.3° of 90°), and gave every other page back as it was, byte for byte.
public enum RuleRectifier {
    /// A long straight dark rule of a page: `across = slope × along + offset`, with `along` the y coordinate of a
    /// vertical rule (and `across` its x), the x coordinate of a horizontal one.
    public struct Rule: Equatable, Sendable {
        public var vertical: Bool
        public var slope: Double
        public var offset: Double
        /// Where it starts and ends, along it.
        public var from: Double
        public var to: Double
        /// Root mean square distance of its samples from the line, in pixels.
        public var rms: Double

        public var span: Double { to - from }
        /// Its lean, in degrees: for a vertical rule the bottom to the right is positive, for a horizontal one the
        /// right end lower (both clockwise on the picture, for a rule turned with the page).
        public var degrees: Double { atan(slope) * 180 / .pi }
        public func across(at along: Double) -> Double { slope * along + offset }
        /// The rule's two ends, in picture coordinates.
        public var ends: (CGPoint, CGPoint) {
            vertical ? (CGPoint(x: across(at: from), y: from), CGPoint(x: across(at: to), y: to))
                : (CGPoint(x: from, y: across(at: from)), CGPoint(x: to, y: across(at: to)))
        }
    }

    /// What the rules of a page ask for.
    public struct Correction: Sendable {
        /// The frame as it is on the page: where its outermost rules cross.
        public var frame: Quad
        /// Where the frame goes: a rectangle of the frame's mean size, centre and rotation.
        public var target: Quad
        /// The long rules that were measured (the frame's four among them).
        public var rules: [Rule]
        /// The largest lean of a long rule from square to the frame, in degrees, before and after.
        public var worstBefore: Double
        public var worstAfter: Double
        /// The furthest a corner of the frame moves, in pixels.
        public var largestMove: Double
    }

    /// The fraction of the page's width (and height) the outermost vertical (and horizontal) rules must be apart.
    public static let minimumFrame = (width: 0.35, height: 0.25)
    /// How square every long rule must be after the transform, in degrees.
    public static let tolerance = 0.5

    // MARK: - Rules

    /// The long straight dark rules of `page` running one way, spanning at least `minimumSpan` of the page.
    ///
    /// The page is read in bands 32 pixels deep across the rules: in each band a rule is a run of at most 14 columns
    /// (rows, for horizontal rules) dark in 80 % of the band's depth (a letter is shorter, a picture wider), and the
    /// runs are joined from band to band when they are within 3 px (up to 5° of lean), across gaps of up to four
    /// bands (a crossing word). A line is fitted to each chain, twice, the second time without the samples more than
    /// 3 px from the first; chains shorter than `minimumSpan` or not straight to within 2 px are dropped. Dark is
    /// under 55 % of the paper's level (and under 150); a page whose paper is dark itself has no rules.
    public static func rules(in page: PixelImage, vertical: Bool, minimumSpan: Double = 0.4) -> [Rule] {
        let gray = page.gray()
        let w = gray.width, h = gray.height
        guard w >= 64, h >= 64 else { return [] }
        var samples: [UInt8] = []
        samples.reserveCapacity((w / 7 + 1) * (h / 7 + 1))
        for y in stride(from: 0, to: h, by: 7) { for x in stride(from: 0, to: w, by: 7) { samples.append(gray[x, y]) } }
        samples.sort()
        let paper = Double(samples[samples.count * 3 / 4])
        guard paper >= 110 else { return [] }
        let dark = UInt8(min(150, 0.55 * paper))
        let along = vertical ? h : w, across = vertical ? w : h
        let band = 32, need = Int(Double(band) * 0.8), widest = 14

        struct Chain { var points: [(along: Double, across: Double)]; var lastBand: Int }
        var open: [Chain] = [], closed: [Chain] = []
        var count = [Int](repeating: 0, count: across)
        gray.data.withUnsafeBufferPointer { g in
            for k in 0..<(along / band) {
                for c in 0..<across { count[c] = 0 }
                if vertical {
                    for s in (k * band)..<((k + 1) * band) {
                        let row = s * w
                        for x in 0..<w where g[row + x] < dark { count[x] += 1 }
                    }
                } else {
                    for y in 0..<h {
                        let row = y * w
                        for s in (k * band)..<((k + 1) * band) where g[row + s] < dark { count[y] += 1 }
                    }
                }
                // The runs of this band.
                var hits: [Double] = []
                var c = 0
                while c < across {
                    guard count[c] >= need else { c += 1; continue }
                    var start = c
                    while start > 0 && count[start - 1] >= need / 2 { start -= 1 }
                    var end = c
                    while end + 1 < across && count[end + 1] >= need / 2 { end += 1 }
                    if end - start + 1 <= widest {
                        var sw = 0.0, sx = 0.0
                        for i in start...end { sw += Double(count[i]); sx += Double(count[i]) * Double(i) }
                        hits.append(sx / sw)
                    }
                    c = end + 1
                }
                let centre = Double(k * band) + Double(band) / 2
                var taken = Set<Int>()
                for hit in hits {
                    var best = -1, nearest = 3.0
                    for (i, chain) in open.enumerated() where !taken.contains(i) {
                        let d = abs(chain.points[chain.points.count - 1].across - hit)
                        if d < nearest { nearest = d; best = i }
                    }
                    if best >= 0 {
                        open[best].points.append((centre, hit)); open[best].lastBand = k; taken.insert(best)
                    } else {
                        open.append(Chain(points: [(centre, hit)], lastBand: k)); taken.insert(open.count - 1)
                    }
                }
                var still: [Chain] = []
                for chain in open { if k - chain.lastBand > 4 { closed.append(chain) } else { still.append(chain) } }
                open = still
            }
        }
        closed += open

        var out: [Rule] = []
        for chain in closed where chain.points.count >= 6 {
            var points = chain.points
            guard var fit = Self.fit(points) else { continue }
            points = points.filter { abs($0.across - (fit.slope * $0.along + fit.offset)) <= 3 }
            guard points.count >= 6, let refit = Self.fit(points) else { continue }
            fit = refit
            let from = points[0].along - Double(band) / 2, to = points[points.count - 1].along + Double(band) / 2
            guard to - from >= minimumSpan * Double(along), fit.rms <= 2 else { continue }
            out.append(Rule(vertical: vertical, slope: fit.slope, offset: fit.offset, from: from, to: to, rms: fit.rms))
        }
        return out.sorted { $0.across(at: Double(along) / 2) < $1.across(at: Double(along) / 2) }
    }

    private static func fit(_ points: [(along: Double, across: Double)]) -> (slope: Double, offset: Double, rms: Double)? {
        let n = Double(points.count)
        guard n >= 2 else { return nil }
        let ma = points.map(\.along).reduce(0, +) / n, mc = points.map(\.across).reduce(0, +) / n
        var saa = 0.0, sac = 0.0
        for p in points { saa += (p.along - ma) * (p.along - ma); sac += (p.along - ma) * (p.across - mc) }
        guard saa > 0 else { return nil }
        let slope = sac / saa, offset = mc - slope * ma
        let rms = sqrt(points.map { pow($0.across - (slope * $0.along + offset), 2) }.reduce(0, +) / n)
        return (slope, offset, rms)
    }

    // MARK: - The correction

    /// The correction the rules of `page` ask for, when the page has a ruled frame and the conditions in the type's
    /// description hold; nil otherwise.
    public static func correction(for page: PixelImage) -> Correction? {
        let w = Double(page.width), h = Double(page.height)
        let verticals = rules(in: page, vertical: true), horizontals = rules(in: page, vertical: false)
        let longV = verticals.filter { $0.span >= 0.5 * h }, longH = horizontals.filter { $0.span >= 0.5 * w }
        guard longV.count >= 2, longH.count >= 2, verticals.count + horizontals.count >= 5,
              let left = longV.first, let right = longV.last, let top = longH.first, let bottom = longH.last,
              right.across(at: h / 2) - left.across(at: h / 2) >= minimumFrame.width * w,
              bottom.across(at: w / 2) - top.across(at: w / 2) >= minimumFrame.height * h
        else { return nil }

        // The frame's corners.
        guard let tl = crossing(left, top), let tr = crossing(right, top), let br = crossing(right, bottom),
              let bl = crossing(left, bottom) else { return nil }
        let corners = [tl, tr, br, bl]
        let slack = 0.02 * min(w, h)
        guard corners.allSatisfy({ $0.x >= -slack && $0.x <= w + slack && $0.y >= -slack && $0.y <= h + slack }) else { return nil }
        let frame = Quad(topLeft: tl, topRight: tr, bottomRight: br, bottomLeft: bl)

        // The rectangle: the frame's mean size, centre and rotation (clockwise on the picture).
        func angle(_ a: CGPoint, _ b: CGPoint) -> Double { atan2(Double(b.y - a.y), Double(b.x - a.x)) }
        let theta = (angle(tl, tr) + angle(bl, br) + (angle(tl, bl) - .pi / 2) + (angle(tr, br) - .pi / 2)) / 4
        let cx = corners.map { Double($0.x) }.reduce(0, +) / 4, cy = corners.map { Double($0.y) }.reduce(0, +) / 4
        let half = (w: frame.width / 2, h: frame.height / 2)
        func place(_ u: Double, _ v: Double) -> CGPoint {
            CGPoint(x: cx + u * cos(theta) - v * sin(theta), y: cy + u * sin(theta) + v * cos(theta))
        }
        let target = Quad(topLeft: place(-half.w, -half.h), topRight: place(half.w, -half.h),
                          bottomRight: place(half.w, half.h), bottomLeft: place(-half.w, half.h))
        let moves = zip(corners, [target.topLeft, target.topRight, target.bottomRight, target.bottomLeft])
            .map { hypot(Double($0.x - $1.x), Double($0.y - $1.y)) }
        let largestMove = moves.max() ?? 0
        guard largestMove >= 1.5, largestMove <= 0.04 * min(w, h),
              let forward = Homography(from: corners, to: [target.topLeft, target.topRight, target.bottomRight, target.bottomLeft])
        else { return nil }

        // Every long rule, square to the frame after the transform, and the scatter halved at least.
        let all = verticals + horizontals
        func lean(_ rule: Rule, through map: (CGPoint) -> CGPoint) -> Double {
            let (a, b) = rule.ends
            let p = map(a), q = map(b)
            let direction = angle(p, q) - (rule.vertical ? .pi / 2 : 0)
            return (direction - theta) * 180 / .pi
        }
        let before = all.map { lean($0) { $0 } }, after = all.map { lean($0, through: forward.apply) }
        let worstBefore = before.map(abs).max() ?? 0, worstAfter = after.map(abs).max() ?? 0
        func rms(_ v: [Double]) -> Double { sqrt(v.map { $0 * $0 }.reduce(0, +) / Double(max(1, v.count))) }
        guard worstAfter <= tolerance, rms(after) <= 0.5 * rms(before) else { return nil }
        return Correction(frame: frame, target: target, rules: all, worstBefore: worstBefore, worstAfter: worstAfter,
                          largestMove: largestMove)
    }

    /// Where the vertical rule `v` crosses the horizontal rule `h`.
    static func crossing(_ v: Rule, _ h: Rule) -> CGPoint? {
        // x = a y + b and y = c x + d
        let den = 1 - v.slope * h.slope
        guard abs(den) > 1e-9 else { return nil }
        let x = (v.slope * h.offset + v.offset) / den
        return CGPoint(x: x, y: h.slope * x + h.offset)
    }

    // MARK: - Applying it

    /// The page squared by its rules, the same size; the page as it is (the same bytes) when the rules ask for
    /// nothing or are not sure (see the type's description).
    public static func rectify(_ page: PixelImage) -> PixelImage {
        guard let correction = correction(for: page) else { return page }
        return apply(correction, to: page) ?? page
    }

    /// Resamples `page` so that `correction.frame` lands on `correction.target` (bilinear; outside the page, its
    /// nearest edge, so that no dark wedge comes in at the corners).
    public static func apply(_ correction: Correction, to page: PixelImage) -> PixelImage? {
        let t = correction.target, f = correction.frame
        // From the output (the target) back to the page.
        guard let back = Homography(from: [t.topLeft, t.topRight, t.bottomRight, t.bottomLeft],
                                    to: [f.topLeft, f.topRight, f.bottomRight, f.bottomLeft]) else { return nil }
        let w = page.width, h = page.height
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let m = back.m
        page.data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                let s = src.baseAddress!, d = dst.baseAddress!
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    let fy = Double(y)
                    for x in 0..<w {
                        let fx = Double(x)
                        let z = m[6] * fx + m[7] * fy + 1
                        let sx = min(Double(w - 1), max(0, (m[0] * fx + m[1] * fy + m[2]) / z))
                        let sy = min(Double(h - 1), max(0, (m[3] * fx + m[4] * fy + m[5]) / z))
                        let x0 = min(w - 2, Int(sx)), y0 = min(h - 2, Int(sy))
                        let ax = sx - Double(x0), ay = sy - Double(y0)
                        let p00 = (y0 * w + x0) * 4, p10 = p00 + 4, p01 = p00 + w * 4, p11 = p01 + 4
                        let o = (y * w + x) * 4
                        for c in 0..<3 {
                            let top = Double(s[p00 + c]) * (1 - ax) + Double(s[p10 + c]) * ax
                            let bottom = Double(s[p01 + c]) * (1 - ax) + Double(s[p11 + c]) * ax
                            d[o + c] = UInt8(max(0, min(255, (top * (1 - ay) + bottom * ay).rounded())))
                        }
                    }
                }
            }
        }
        return PixelImage(width: w, height: h, data: out)
    }
}

/// A plane projective transform, from four points to four points.
struct Homography {
    /// Row-major 3 × 3, the last element 1: (x, y) → ((m0 x + m1 y + m2) / z, (m3 x + m4 y + m5) / z),
    /// z = m6 x + m7 y + 1.
    var m: [Double]

    init?(from a: [CGPoint], to b: [CGPoint]) {
        guard a.count == 4, b.count == 4 else { return nil }
        // Eight equations in eight unknowns, solved by Gaussian elimination with partial pivoting.
        var rows: [[Double]] = []
        for (p, q) in zip(a, b) {
            let x = Double(p.x), y = Double(p.y), u = Double(q.x), v = Double(q.y)
            rows.append([x, y, 1, 0, 0, 0, -u * x, -u * y, u])
            rows.append([0, 0, 0, x, y, 1, -v * x, -v * y, v])
        }
        for col in 0..<8 {
            guard let pivot = (col..<8).max(by: { abs(rows[$0][col]) < abs(rows[$1][col]) }), abs(rows[pivot][col]) > 1e-12
            else { return nil }
            rows.swapAt(col, pivot)
            for r in 0..<8 where r != col {
                let f = rows[r][col] / rows[col][col]
                if f != 0 { for c in col..<9 { rows[r][c] -= f * rows[col][c] } }
            }
        }
        m = (0..<8).map { rows[$0][8] / rows[$0][$0] }
    }

    func apply(_ p: CGPoint) -> CGPoint {
        let x = Double(p.x), y = Double(p.y)
        let z = m[6] * x + m[7] * y + 1
        return CGPoint(x: (m[0] * x + m[1] * y + m[2]) / z, y: (m[3] * x + m[4] * y + m[5]) / z)
    }
}
