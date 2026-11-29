import CoreGraphics
import Foundation

/// Removes the slivers of dark background left along the edges of a page after it has been straightened or
/// flattened (the outline found by Vision, or the grid of the dewarper, is rarely exact to the pixel).
public enum BorderTrim {
    /// The rectangle to keep. A line (row or column) at an edge counts as background when at least 60 % of its
    /// pixels are darker than 40 % of the page's median brightness (and darker than 90 grey levels), or when its
    /// median is less than half that of the line four pixels further in (a thin shadow along the edge); lines are
    /// removed from each edge until the first one that is not background, plus one transition line, and never more
    /// than `maxFraction` of the size on each side. A dark cover on a dark mat is left alone.
    public static func keepRect(for image: PixelImage, maxFraction: Double = 0.03) -> CGRect {
        let w = image.width, h = image.height
        guard w >= 16, h >= 16 else { return CGRect(x: 0, y: 0, width: w, height: h) }

        // Luma of every pixel ((B + 2G + R) / 4).
        var luma = [UInt8](repeating: 0, count: w * h)
        image.data.withUnsafeBufferPointer { p in
            luma.withUnsafeMutableBufferPointer { l in
                for i in 0..<(w * h) {
                    let o = i * 4
                    l[i] = UInt8((Int(p[o]) + 2 * Int(p[o + 1]) + Int(p[o + 2])) >> 2)
                }
            }
        }
        // Median of the central half of the page, sampled.
        var samples: [UInt8] = []
        samples.reserveCapacity(4096)
        let stepY = max(1, h / 128), stepX = max(1, w / 128)
        for y in stride(from: h / 4, to: 3 * h / 4, by: stepY) {
            for x in stride(from: w / 4, to: 3 * w / 4, by: stepX) { samples.append(luma[y * w + x]) }
        }
        samples.sort()
        let median = Double(samples[samples.count / 2])
        let threshold = UInt8(min(90, max(1, 0.4 * median)))
        // Nothing to separate: the page itself is dark.
        guard median > 70 else { return CGRect(x: 0, y: 0, width: w, height: h) }

        func medianOf(_ values: [UInt8]) -> Double {
            var counts = [Int](repeating: 0, count: 256)
            for v in values { counts[Int(v)] += 1 }
            var seen = 0
            for (level, n) in counts.enumerated() {
                seen += n
                if seen * 2 >= values.count { return Double(level) }
            }
            return 255
        }
        func row(_ y: Int) -> [UInt8] { Array(luma[(y * w)..<((y + 1) * w)]) }
        func column(_ x: Int) -> [UInt8] { (0..<h).map { luma[$0 * w + x] } }
        // A line is background when most of it is dark, or when it is much darker than the paper a few lines
        // further in (the thin shadow left where the page met something else, such as a ruler).
        func isBackground(_ line: [UInt8], inner: [UInt8]) -> Bool {
            var dark = 0
            for v in line where v < threshold { dark += 1 }
            if dark * 5 >= line.count * 3 { return true }
            let m = medianOf(line)
            return m < 90 && m < 0.5 * medianOf(inner)
        }
        func rowIsBackground(_ y: Int) -> Bool {
            let inner = y < h / 2 ? min(h - 1, y + 4) : max(0, y - 4)
            return isBackground(row(y), inner: row(inner))
        }
        func columnIsBackground(_ x: Int) -> Bool {
            let inner = x < w / 2 ? min(w - 1, x + 4) : max(0, x - 4)
            return isBackground(column(x), inner: column(inner))
        }
        let maxRows = Int(Double(h) * maxFraction), maxCols = Int(Double(w) * maxFraction)
        func run(_ limit: Int, _ isBackground: (Int) -> Bool, _ index: (Int) -> Int) -> Int {
            var n = 0
            while n < limit && isBackground(index(n)) { n += 1 }
            // one more line for the soft transition between background and paper
            return n > 0 ? min(limit, n + 1) : 0
        }
        let top = run(maxRows, rowIsBackground) { $0 }
        let bottom = run(maxRows, rowIsBackground) { h - 1 - $0 }
        let left = run(maxCols, columnIsBackground) { $0 }
        let right = run(maxCols, columnIsBackground) { w - 1 - $0 }
        return CGRect(x: left, y: top, width: w - left - right, height: h - top - bottom)
    }

    /// The page without the slivers of mat at its edges. `fold` is the page's side of an open book: its edge at the
    /// fold (the right one of a left page) is cleaned with care, see `cleanRect`.
    public static func trim(_ image: PixelImage, maxFraction: Double = 0.03, fold: PageSide = .single) -> PixelImage {
        let rect = keepRect(for: image, maxFraction: maxFraction)
        let first = rect.width < CGFloat(image.width) || rect.height < CGFloat(image.height) ? (image.cropped(to: rect) ?? image) : image
        // A closer second pass, so that no mat is left along an edge: an edge line keeps going while more than 0.5 % of
        // its pixels are as dark as the mat, up to 2 % of the size on each side, then one line more. On the first
        // Cartilha cover the top had 1 % to 6 % of mat in its first 12 rows (about 1 mm), which the 60 % rule above
        // leaves.
        let clean = cleanRect(for: first, maxFraction: 0.02, fold: fold)
        guard clean.width < CGFloat(first.width) || clean.height < CGFloat(first.height) else { return first }
        return first.cropped(to: clean) ?? first
    }

    /// The rectangle without any edge line in which more than 0.5 % of the pixels are mat-dark (under 90 grey levels
    /// and under 40 % of the page's median), never more than `maxFraction` of the size on each side. A page that is
    /// dark itself (median under 110) is left alone. On a page of an open book (`fold` left or right) no mat lies at
    /// the edge on the fold, only the crease and the other page: there the dark lines are taken off only when they
    /// stop before the limit (a crease); when they reach it, they are print set close to the fold, and the edge is
    /// kept (the volume numbers and the first letters of the lines on the inside back cover of the Cartilha
    /// went with the 28 pixels of the limit).
    public static func cleanRect(for image: PixelImage, maxFraction: Double, fold: PageSide = .single) -> CGRect {
        let gray = image.gray()
        let w = gray.width, h = gray.height
        var samples: [UInt8] = []; samples.reserveCapacity(4096)
        for y in stride(from: 0, to: h, by: max(1, h / 64)) { for x in stride(from: 0, to: w, by: max(1, w / 64)) { samples.append(gray[x, y]) } }
        samples.sort()
        let median = Int(samples[samples.count / 2])
        guard median >= 110 else { return CGRect(x: 0, y: 0, width: w, height: h) }
        let dark = min(90, median * 4 / 10)
        func rowDirty(_ y: Int) -> Bool { var n = 0; for x in 0..<w where Int(gray[x, y]) < dark { n += 1 }; return Double(n) / Double(w) > 0.005 }
        func colDirty(_ x: Int) -> Bool { var n = 0; for y in 0..<h where Int(gray[x, y]) < dark { n += 1 }; return Double(n) / Double(h) > 0.005 }
        let maxRows = Int(Double(h) * maxFraction), maxCols = Int(Double(w) * maxFraction)
        func run(_ limit: Int, _ dirty: (Int) -> Bool, atTheFold: Bool = false, _ index: (Int) -> Int) -> Int {
            var k = 0
            while k < limit, dirty(index(k)) { k += 1 }
            if atTheFold && k == limit { return 0 }
            return k == 0 ? 0 : min(limit, k + 1)
        }
        let top = run(maxRows, rowDirty) { $0 }, bottom = run(maxRows, rowDirty) { h - 1 - $0 }
        let left = run(maxCols, colDirty, atTheFold: fold == .right) { $0 }
        let right = run(maxCols, colDirty, atTheFold: fold == .left) { w - 1 - $0 }
        return CGRect(x: left, y: top, width: w - left - right, height: h - top - bottom)
    }
}
