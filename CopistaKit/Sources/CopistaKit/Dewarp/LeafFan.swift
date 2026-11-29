import CoreGraphics
import Foundation

/// The leaves beneath a page, fanned out past its outer edge, painted over as mat before the dewarper sees the page.
///
/// Towards the end of a book the leaves under a left page (towards its start, under a right page) spread out beyond
/// the page being photographed: on p. 66 of «A Horta Familiar» (c0035-L) a band of them 200 px wide,
/// from 35 px to 232 px of the crop, brighter than the page (223 against 196: the step at the page's edge). UVDoc put
/// the page's outer edge on the outside of that band, and the page came out pulled at the bottom: the left margin of
/// the text, straight on the photograph (−0.2°), leaned +1.4° (+3.5° in the lower half), the justified lines 45 px
/// narrower at the bottom than at the top (−2.3° over the height between them). With the band painted as mat the
/// margin is straight again (−0.1°), and the lines 6 px apart (−0.3°).
///
/// The page's own edge is the innermost long straight step between the paper's outer edge and the text: read in
/// bands 32 rows deep over the middle 80 % of the height, a step is a change of at least 12 grey levels between the
/// 4 columns either side of it (2 px apart), the strongest within 3 px; the steps are joined from band to band within
/// 3.5 px, and a line is kept when it runs through 60 % of the bands and is straight to within 2 px. It is acted on
/// only when the fan is wide: the line at least 3 % of the crop's width inside the paper's outer edge, at the middle
/// row. On the 50 spreads of two books («A Horta Familiar» and «Sobre as Relações») that is three pages, all near the
/// end of «A Horta Familiar»: c0035-L (197 px, 11 %), c0034-L (p. 64, 93 px: its justified lines 10 px wider at the bottom, then
/// equal) and c0024-L (p. 44, 64 px). A book's ordinary fore-edge, the edges of a few leaves 16 to 46 px outside the
/// page on 14 other spreads (the widest, c0026-L, 2.7 %), is left as it is: UVDoc handles it, and those pages must
/// not change.
public enum LeafFan {
    /// The top leaf's outer edge in a crop: `x = slope × y + offset`, in the crop's coordinates.
    public struct Edge: Equatable, Sendable {
        public var slope: Double
        public var offset: Double
        /// How far inside the paper's outer edge it lies, in pixels (at the middle row).
        public var fanWidth: Double
        public func x(at y: Double) -> Double { slope * y + offset }
    }

    /// The fan must be at least this fraction of the crop's width to be painted over.
    public static let minimumFan = 0.03

    /// The edge of the page `side` when leaves fan out beyond it on its outer side (left of a left page), nil when
    /// there is no such fan (or it is narrow, see `minimumFan`).
    public static func topLeafEdge(in crop: PixelImage, side: PageSide) -> Edge? {
        guard side != .single else { return nil }
        let g = crop.gray()
        let w = g.width, h = g.height
        guard w >= 200, h >= 400 else { return nil }
        var samples: [UInt8] = []
        for y in stride(from: h / 10, to: h * 9 / 10, by: 9) { for x in stride(from: w / 4, to: w * 3 / 4, by: 9) { samples.append(g[x, y]) } }
        samples.sort()
        let paper = Double(samples[samples.count * 3 / 4])
        guard paper >= 110 else { return nil }
        let ink = 0.55 * paper
        let band = 32
        let fromLeft = side == .left
        // Columns are counted from the outer side inwards.
        func column(_ c: Int) -> Int { fromLeft ? c : w - 1 - c }

        struct Chain { var points: [(y: Double, c: Double)]; var lastBand: Int }
        var open: [Chain] = [], closed: [Chain] = []
        var paperEdges: [Double] = []
        let k0 = (h / 10) / band, k1 = (h * 9 / 10) / band
        var profile = [Double](repeating: 0, count: w), step = [Double](repeating: 0, count: w)
        g.data.withUnsafeBufferPointer { p in
            for k in k0..<k1 {
                for c in 0..<w {
                    let x = column(c)
                    var s = 0
                    for y in (k * band)..<((k + 1) * band) { s += Int(p[y * w + x]) }
                    profile[c] = Double(s) / Double(band)
                }
                // The paper's outer edge: the first of 8 columns in a row brighter than the mat.
                var edge = -1, run = 0
                for c in 0..<(w / 2) {
                    if profile[c] > 120 { run += 1; if run == 8 { edge = c - 7; break } } else { run = 0 }
                }
                guard edge >= 0 else { continue }
                // The text: the first column with ink in the band.
                var text = -1
                search: for c in (edge + 4)..<(w * 3 / 4) {
                    let x = column(c)
                    for y in (k * band)..<((k + 1) * band) where Double(p[y * w + x]) < ink { text = c; break search }
                }
                guard text > edge + 30 else { continue }
                paperEdges.append(Double(edge))
                for c in (edge + 8)..<(text - 12) {
                    let inner = (profile[c + 2] + profile[c + 3] + profile[c + 4] + profile[c + 5]) / 4
                    let outer = (profile[c - 2] + profile[c - 3] + profile[c - 4] + profile[c - 5]) / 4
                    step[c] = abs(inner - outer)
                }
                var steps: [Double] = []
                var c = edge + 11
                while c < text - 15 {
                    if step[c] >= 12, step[c] == ((c - 3)...(c + 3)).map({ step[$0] }).max()! { steps.append(Double(c)); c += 4 } else { c += 1 }
                }
                let centre = Double(k * band + band / 2)
                var taken = Set<Int>()
                for s in steps {
                    var best = -1, nearest = 3.5
                    for (i, chain) in open.enumerated() where !taken.contains(i) {
                        let d = abs(chain.points[chain.points.count - 1].c - s)
                        if d < nearest { nearest = d; best = i }
                    }
                    if best >= 0 {
                        open[best].points.append((centre, s)); open[best].lastBand = k; taken.insert(best)
                    } else {
                        open.append(Chain(points: [(centre, s)], lastBand: k)); taken.insert(open.count - 1)
                    }
                }
                var still: [Chain] = []
                for chain in open { if k - chain.lastBand > 3 { closed.append(chain) } else { still.append(chain) } }
                open = still
            }
        }
        closed += open
        guard !paperEdges.isEmpty else { return nil }
        let bands = Double(k1 - k0)
        let paperEdge = paperEdges.sorted()[paperEdges.count / 2]
        var lines: [(slope: Double, offset: Double)] = []
        for chain in closed where Double(chain.points.count) >= 0.6 * bands {
            guard let first = fit(chain.points) else { continue }
            let kept = chain.points.filter { abs($0.c - (first.slope * $0.y + first.offset)) <= 3 }
            guard Double(kept.count) >= 0.6 * bands, let line = fit(kept), line.rms <= 2 else { continue }
            lines.append((line.slope, line.offset))
        }
        let middle = Double(h) / 2
        guard let inner = lines.max(by: { $0.slope * middle + $0.offset < $1.slope * middle + $1.offset }) else { return nil }
        let fan = inner.slope * middle + inner.offset - paperEdge
        guard fan >= minimumFan * Double(w) else { return nil }
        // Back to the crop's own x.
        return fromLeft ? Edge(slope: inner.slope, offset: inner.offset, fanWidth: fan)
            : Edge(slope: -inner.slope, offset: Double(w - 1) - inner.offset, fanWidth: fan)
    }

    private static func fit(_ points: [(y: Double, c: Double)]) -> (slope: Double, offset: Double, rms: Double)? {
        let n = Double(points.count)
        guard n >= 2 else { return nil }
        let my = points.map(\.y).reduce(0, +) / n, mc = points.map(\.c).reduce(0, +) / n
        var syy = 0.0, syc = 0.0
        for p in points { syy += (p.y - my) * (p.y - my); syc += (p.y - my) * (p.c - mc) }
        guard syy > 0 else { return nil }
        let slope = syc / syy, offset = mc - slope * my
        let rms = sqrt(points.map { pow($0.c - (slope * $0.y + offset), 2) }.reduce(0, +) / n)
        return (slope, offset, rms)
    }

    /// The crop with the fanned leaves beyond its top leaf's edge painted in the mat's colour (the edge's own column
    /// stays with the page); the crop as it is when there is no wide fan.
    public static func masked(_ crop: PixelImage, side: PageSide) -> PixelImage {
        guard let edge = topLeafEdge(in: crop, side: side) else { return crop }
        let mat = FoldMask.matColour(of: crop, side: side)
        let w = crop.width
        var out = crop
        out.data.withUnsafeMutableBufferPointer { p in
            for y in 0..<crop.height {
                let x = Int(edge.x(at: Double(y)).rounded())
                let range = side == .left ? 0..<max(0, min(w, x)) : min(w, max(0, x + 1))..<w
                var o = (y * w + range.lowerBound) * 4
                for _ in range {
                    p[o] = mat.0; p[o + 1] = mat.1; p[o + 2] = mat.2
                    o += 4
                }
            }
        }
        return out
    }
}
