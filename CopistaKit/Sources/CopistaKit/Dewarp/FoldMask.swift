import CoreGraphics
import Foundation

/// What the dewarper is shown of one page of an open book: the page's crop with the other page, past the fold,
/// painted over in the colour of the mat.
///
/// UVDoc was trained on whole documents lying on a background, and it puts the edges of its grid where it sees the
/// edges of the paper. The crop of a page of an open book has mat on three sides, but on the fourth the paper goes on
/// past the fold into the other page, to the crop's edge (`PageLayout.pageCrops` reaches half the margin past the
/// fold). With no edge to find there, the network guessed one inside the page, and furthest in at the bottom: on the
/// full-page table of p. 42 of «A Horta Familiar» (c0023-L) the right column of its grid ran from 11 px
/// left of the fold at the top to 58 px left of it at the bottom, and its bottom row rose 53 px from left to right.
/// The page came out as a trapezoid, the corner at the spine pulled down and out: the table's vertical rules leaning
/// from −0.1° at the outer edge to +1.6° at the spine, its horizontal rules from −0.7° at the top to +2.7° at the
/// bottom (p. 44, c0024-L: the rules 1.2° and 1.3° apart). With the other page painted as mat, the network finds the
/// fold as the page's edge: the same rules then fan by 0.4° and 1.0° (c0024-L: 0.5° and 1.0°), and the strip of the
/// page along the fold that the grid used to leave out comes back (c0023-L: 1648 px wide instead of 1624).
///
/// The fold is painted along the line it lies on (`PageLayout.fold`, slanted when the book lies tilted and was not
/// straightened), from the crease on: the crease is the darkest column of the gutter, the page's own edge.
public enum FoldMask {
    /// The mat's colour when the crop shows no mat (a page against the edge of the photograph): a scanner's black mat
    /// after the light map, BGR (it reads 22 to 27 on photographs of books).
    static let defaultMat: (UInt8, UInt8, UInt8) = (24, 22, 26)

    /// `page`: the crop of the page `side` of an open book, whose top left corner is at `origin` in the photograph
    /// it was cut from; `fold`: the fold in that photograph's coordinates (`PageLayout.fold`). Everything past the
    /// fold (right of it on a left page, left of it on a right page) comes back in the mat's colour. A single page,
    /// or a fold outside the crop, gives the crop back as it is.
    public static func masked(_ page: PixelImage, side: PageSide, fold: (top: CGPoint, bottom: CGPoint),
                              origin: CGPoint) -> PixelImage {
        guard side != .single, abs(fold.bottom.y - fold.top.y) > 1 else { return page }
        let w = page.width, h = page.height
        // Where the fold crosses each row of the crop, in the crop's coordinates.
        let slope = Double(fold.bottom.x - fold.top.x) / Double(fold.bottom.y - fold.top.y)
        func foldX(_ y: Int) -> Double {
            Double(fold.top.x) + slope * (Double(y) + Double(origin.y) - Double(fold.top.y)) - Double(origin.x)
        }
        let first = foldX(0), last = foldX(h - 1)
        // Nothing of the other page in the crop.
        if side == .left && min(first, last) >= Double(w) { return page }
        if side == .right && max(first, last) <= 0 { return page }
        let mat = matColour(of: page, side: side)
        var out = page
        out.data.withUnsafeMutableBufferPointer { p in
            for y in 0..<h {
                // The crease's own column goes with the other page: it is the fold's shadow.
                let x = Int(foldX(y).rounded())
                let range = side == .left ? max(0, min(w, x))..<w : 0..<max(0, min(w, x + 1))
                var o = (y * w + range.lowerBound) * 4
                for _ in range {
                    p[o] = mat.0; p[o + 1] = mat.1; p[o + 2] = mat.2
                    o += 4
                }
            }
        }
        return out
    }

    /// The mat around the page: the median of the outer 12 columns of the crop (the side away from the fold, where
    /// `pageCrops` keeps a margin of mat), per channel. When they are not dark (the page reaches the photograph's
    /// edge, or lies on something light), `defaultMat`.
    static func matColour(of page: PixelImage, side: PageSide) -> (UInt8, UInt8, UInt8) {
        let w = page.width, h = page.height
        let band = min(12, w)
        var counts = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        var n = 0
        page.data.withUnsafeBufferPointer { p in
            for y in stride(from: 0, to: h, by: 2) {
                for k in 0..<band {
                    let x = side == .left ? k : w - 1 - k
                    let o = (y * w + x) * 4
                    for c in 0..<3 { counts[c][Int(p[o + c])] += 1 }
                    n += 1
                }
            }
        }
        func median(_ c: [Int]) -> UInt8 {
            var seen = 0
            for (v, k) in c.enumerated() {
                seen += k
                if seen * 2 >= n { return UInt8(v) }
            }
            return 255
        }
        let b = median(counts[0]), g = median(counts[1]), r = median(counts[2])
        // The same luma as BorderTrim ((B + 2G + R) / 4). The black mat reads 11 to 36 on photographs of books, at a
        // book's exposure; a band lighter than 60 is not the mat, and the default colour is used.
        guard n > 0, (Int(b) + 2 * Int(g) + Int(r)) / 4 <= 60 else { return defaultMat }
        return (b, g, r)
    }
}
