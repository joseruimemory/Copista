import CoreGraphics
import Foundation

/// The sRGB transfer curve, as tables: every 8-bit value to linear light, and linear light back to 8 bits.
enum SRGB {
    static let toLinear: [Float] = (0..<256).map { Float(linear(Double($0))) }
    /// Linear light from 0 to 1 in this many steps: one step near black is under one 8-bit level.
    static let encodeSteps = 16384
    static let fromLinear: [UInt8] = (0...encodeSteps).map {
        UInt8(max(0, min(255, encoded(Double($0) / Double(encodeSteps)).rounded())))
    }

    /// An 8-bit sRGB value (0–255, may be fractional) to linear light (0–1).
    static func linear(_ value: Double) -> Double {
        let a = value / 255
        return a <= 0.04045 ? a / 12.92 : pow((a + 0.055) / 1.055, 2.4)
    }

    /// Linear light to an sRGB value from 0 to 255, not rounded; above 1, above 255.
    static func encoded(_ light: Double) -> Double {
        let l = max(0, light)
        return (l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055) * 255
    }

    /// Linear light to 8 bits through the table; what is above 1 becomes 255, the only clipping, at the very end.
    @inline(__always)
    static func encode(_ light: Float, _ table: UnsafePointer<UInt8>) -> UInt8 {
        let i = Int(light * Float(encodeSteps) + 0.5)
        return table[i < 0 ? 0 : (i > encodeSteps ? encodeSteps : i)]
    }
}

public enum LightFieldError: Error, LocalizedError, Equatable {
    /// Too little of the picture is white paper.
    case noWhitePaper
    /// The paper is not evenly white (printed, folded, or not lying flat): the map would carry its marks.
    case paperNotEven(Double)

    public var errorDescription: String? {
        switch self {
        case .noWhitePaper: return "Too little white paper was found under the scanner."
        case .paperNotEven(let error):
            return String(format: "The paper is not evenly white (%.1f %% from a smooth light): use plain white paper, lying flat.", error * 100)
        }
    }
}

/// The light of a scanner's own lamps, measured once on white paper, and taken off every photograph (the lamps are
/// the light every owner of the scanner has).
///
/// The development scanner lights the middle of its mat about twice as strongly as the edges, in linear light, with a
/// green-cyan cast (a white sheet reads R 227, G 233, B 230). A photograph of white paper over the mat gives, for each
/// channel and in linear light, a smooth surface: a polynomial of degree 4 in the position, fitted where the paper is
/// (its marks and print-through left to the smoothness) and carried on over the bare mat. Dividing a photograph by it,
/// channel by channel and in linear light, takes away the fall-off and the cast together (`correct`).
///
/// The arithmetic is in floating point and linear light; the result is written in 8 bits with the white paper at the
/// map's own peak (the brightest the lamps gave), never pushed to 255: the level of the paper is set once, at the end,
/// on each page (`PaperLevel`). A first version took the white to 254, burnt the middle, and left a visible stain.
public struct LightField: Codable, Equatable, Sendable {
    /// The version of this format; a map of another version is not used.
    public static let formatVersion = 1
    /// The photograph is averaged in cells of this many pixels before the fit.
    static let cell = 16
    /// What the map may be, relative to its peak, where it is carried beyond the paper: at most five times the light
    /// is given back, and never much taken away.
    static let lowest = 0.2, highest = 1.1

    public var version: Int
    /// Tells one calibration from another.
    public var id: String
    /// The scanner the map was measured on (`ScannerIdentity`), when it is known.
    public var scanner: String?
    public var date: Date
    /// The size of the photograph of the white paper: the map is used only on photographs of the same size.
    public var width: Int
    public var height: Int
    public var degree: Int
    /// For red, green and blue, the coefficients of the polynomial, in linear light, over the position from −0.5 to
    /// 0.5 across the photograph: the terms are x^a·y^b, for a from 0 to the degree, and b from 0 to the degree − a.
    public var coefficients: [[Double]]
    /// The peak of the map's luminance (the mean of its three channels), in linear light: the white paper's level
    /// after the correction.
    public var white: Double
    /// Where the white paper was, in fractions of the photograph: the map is measured there and carried on outside.
    public var paper: CGRect
    /// The median distance of the map from the paper it was measured on (0.009: 0.9 %).
    public var fitError: Double
    /// How unevenly the paper was lit before and after the correction (`LightField.evenness`).
    public var evennessBefore: Double
    public var evennessAfter: Double

    // MARK: - Measuring

    /// Measures the light from a photograph of white paper lying over the mat (two A4 sheets side by side cover
    /// enough of it). Throws when too little of the picture is white paper, or when the paper is not evenly white.
    public static func measure(whiteSheet photo: PixelImage, scanner: String? = nil, degree: Int = 4,
                               date: Date = Date()) throws -> LightField {
        let f = cell
        let w = photo.width / f, h = photo.height / f
        guard w >= 16, h >= 12 else { throw LightFieldError.noWhitePaper }

        // The photograph averaged in cells, per channel, in linear light.
        var cells = [Double](repeating: 0, count: w * h * 3)
        let toLinear = SRGB.toLinear
        photo.data.withUnsafeBufferPointer { src in
            cells.withUnsafeMutableBufferPointer { dst in
                let out = dst.baseAddress!
                DispatchQueue.concurrentPerform(iterations: h) { cy in
                    var sums = [Double](repeating: 0, count: w * 3)
                    for dy in 0..<f {
                        var p = ((cy * f + dy) * photo.width) * 4
                        for cx in 0..<w {
                            var b = 0.0, g = 0.0, r = 0.0
                            for _ in 0..<f {
                                b += Double(toLinear[Int(src[p])]); g += Double(toLinear[Int(src[p + 1])])
                                r += Double(toLinear[Int(src[p + 2])])
                                p += 4
                            }
                            sums[cx * 3] += r; sums[cx * 3 + 1] += g; sums[cx * 3 + 2] += b
                        }
                    }
                    let area = Double(f * f)
                    for k in 0..<(w * 3) { out[cy * w * 3 + k] = sums[k] / area }
                }
            }
        }

        // The paper: the cells brighter than half the brightest (on the sRGB scale, as 120 of 235 on the scanner),
        // shrunk by four cells (64 pixels) so that its edges and the mat beside them are left out.
        var shade = [Double](repeating: 0, count: w * h)
        for k in 0..<(w * h) {
            let mean: Double = (cells[k * 3] + cells[k * 3 + 1] + cells[k * 3 + 2]) / 3
            shade[k] = SRGB.encoded(mean)
        }
        let threshold: Double = max(60, 0.5 * percentile(shade, 0.99))
        var bright = shade.map { $0 > threshold }
        bright = eroded(bright, width: w, height: h, radius: 4)
        var xs: [Double] = [], ys: [Double] = [], picked: [Int] = []
        var minX = w, maxX = 0, minY = h, maxY = 0
        for y in 0..<h {
            for x in 0..<w where bright[y * w + x] {
                xs.append((Double(x) + 0.5) * Double(f) / Double(photo.width) - 0.5)
                ys.append((Double(y) + 0.5) * Double(f) / Double(photo.height) - 0.5)
                picked.append(y * w + x)
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        }
        guard picked.count >= w * h / 6 else { throw LightFieldError.noWhitePaper }

        var coefficients: [[Double]] = []
        for channel in 0..<3 {
            let values = picked.map { cells[$0 * 3 + channel] }
            coefficients.append(Polynomial.fit(xs: xs, ys: ys, values: values, degree: degree))
        }
        // The peak and the distance from the paper, on the paper's cells.
        var peak = 0.0
        var misses: [Double] = []
        misses.reserveCapacity(picked.count)
        for (k, index) in picked.enumerated() {
            let model = (0..<3).map { Polynomial.value(coefficients[$0], x: xs[k], y: ys[k], degree: degree) }
            let luminance = model.reduce(0, +) / 3
            peak = max(peak, luminance)
            let seen = (cells[index * 3] + cells[index * 3 + 1] + cells[index * 3 + 2]) / 3
            misses.append(abs(luminance / max(seen, 1e-6) - 1))
        }
        let fitError = percentile(misses, 0.5)
        guard fitError <= 0.04 else { throw LightFieldError.paperNotEven(fitError) }

        let paper = CGRect(x: Double(minX * f) / Double(photo.width), y: Double(minY * f) / Double(photo.height),
                           width: Double((maxX - minX + 1) * f) / Double(photo.width),
                           height: Double((maxY - minY + 1) * f) / Double(photo.height))
        var field = LightField(
            version: formatVersion, id: UUID().uuidString, scanner: scanner, date: date, width: photo.width,
            height: photo.height, degree: degree, coefficients: coefficients, white: peak, paper: paper,
            fitError: fitError, evennessBefore: 0, evennessAfter: 0)
        // The evenness inside the paper, kept clear of its edges by the four cells it was shrunk by.
        let region = CGRect(x: paper.minX * Double(photo.width), y: paper.minY * Double(photo.height),
                            width: paper.width * Double(photo.width), height: paper.height * Double(photo.height))
        field.evennessBefore = evenness(of: photo, in: region)
        field.evennessAfter = evenness(of: field.correct(photo), in: region)
        return field
    }

    // MARK: - Correcting

    /// Whether the map was measured on photographs of this size.
    public func fits(_ photo: PixelImage) -> Bool { photo.width == width && photo.height == height }

    /// The map's light for each channel at a point of the photograph (x and y from −0.5 to 0.5), relative to the
    /// peak and kept within `lowest`–`highest`.
    func relativeLight(x: Double, y: Double) -> (r: Double, g: Double, b: Double) {
        func at(_ c: Int) -> Double {
            min(Self.highest, max(Self.lowest, Polynomial.value(coefficients[c], x: x, y: y, degree: degree) / white))
        }
        return (at(0), at(1), at(2))
    }

    /// The photograph with the lamps' fall-off and cast taken away: each channel, in linear light, divided by the
    /// map, the white paper at the map's peak. `turnedBy` is for a photograph already turned by that many degrees
    /// (clockwise, about its middle, as `PixelImage.rotated(byDegrees:)` does): the map is turned with it. A
    /// photograph of another size than the map's comes back as it is.
    public func correct(_ photo: PixelImage, turnedBy degrees: Double = 0) -> PixelImage {
        guard fits(photo) else { return photo }
        let w = photo.width, h = photo.height
        // The gains on a grid every 16 pixels, joined by straight lines in between: the map is smooth.
        let step = 16
        let cols = (w - 1) / step + 2, rows = (h - 1) / step + 2
        var grid = [Float](repeating: 1, count: cols * rows * 3)
        let angle = degrees * .pi / 180, cosA = cos(angle), sinA = sin(angle)
        grid.withUnsafeMutableBufferPointer { buffer in
            let g = buffer.baseAddress!
            DispatchQueue.concurrentPerform(iterations: rows) { j in
                for i in 0..<cols {
                    // From the turned picture back to the photograph as it was taken.
                    let dx = Double(i * step) + 0.5 - Double(w) / 2, dy = Double(j * step) + 0.5 - Double(h) / 2
                    let sx = dx * cosA + dy * sinA, sy = -dx * sinA + dy * cosA
                    let light = relativeLight(x: sx / Double(w), y: sy / Double(h))
                    let o = (j * cols + i) * 3
                    g[o] = Float(1 / light.r); g[o + 1] = Float(1 / light.g); g[o + 2] = Float(1 / light.b)
                }
            }
        }
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let toLinear = SRGB.toLinear, table = SRGB.fromLinear
        photo.data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                grid.withUnsafeBufferPointer { g in
                    toLinear.withUnsafeBufferPointer { lin in
                        table.withUnsafeBufferPointer { enc in
                            let s = src.baseAddress!, d = dst.baseAddress!, gp = g.baseAddress!
                            let l = lin.baseAddress!, e = enc.baseAddress!
                            DispatchQueue.concurrentPerform(iterations: h) { y in
                                let j = y / step, t = Float(y - j * step) / Float(step)
                                var gains = [Float](repeating: 0, count: cols * 3)
                                for k in 0..<(cols * 3) {
                                    gains[k] = gp[j * cols * 3 + k] * (1 - t) + gp[(j + 1) * cols * 3 + k] * t
                                }
                                gains.withUnsafeBufferPointer { gr in
                                    let row = gr.baseAddress!
                                    var p = y * w * 4
                                    for x in 0..<w {
                                        let i = x / step, u = Float(x - i * step) / Float(step)
                                        let a = i * 3, b = a + 3
                                        let gR = row[a] + (row[b] - row[a]) * u
                                        let gG = row[a + 1] + (row[b + 1] - row[a + 1]) * u
                                        let gB = row[a + 2] + (row[b + 2] - row[a + 2]) * u
                                        d[p] = SRGB.encode(l[Int(s[p])] * gB, e)
                                        d[p + 1] = SRGB.encode(l[Int(s[p + 1])] * gG, e)
                                        d[p + 2] = SRGB.encode(l[Int(s[p + 2])] * gR, e)
                                        p += 4
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return PixelImage(width: w, height: h, data: out)
    }

    // MARK: - Measuring the evenness

    /// How unevenly the paper of a picture is lit: the region (the whole picture by default) in three by three parts,
    /// the paper of each part (the 90th percentile of its grey, so that the print does not count), and the difference
    /// between the brightest and the darkest part over the brightest (0.12: 12 %).
    public static func evenness(of image: PixelImage, in region: CGRect? = nil) -> Double {
        let area = (region ?? CGRect(x: 0, y: 0, width: image.width, height: image.height))
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard area.width >= 3, area.height >= 3 else { return 0 }
        var levels: [Double] = []
        for r in 0..<3 {
            for q in 0..<3 {
                let x0 = Int(area.minX + area.width * Double(q) / 3), x1 = Int(area.minX + area.width * Double(q + 1) / 3)
                let y0 = Int(area.minY + area.height * Double(r) / 3), y1 = Int(area.minY + area.height * Double(r + 1) / 3)
                var counts = [Int](repeating: 0, count: 256)
                var n = 0
                image.data.withUnsafeBufferPointer { p in
                    for y in stride(from: y0, to: y1, by: 2) {
                        var o = (y * image.width + x0) * 4
                        for _ in stride(from: x0, to: x1, by: 2) {
                            // the same grey as `PixelImage.gray` (29 B + 150 G + 77 R)
                            let v = (29 * Int(p[o]) + 150 * Int(p[o + 1]) + 77 * Int(p[o + 2])) >> 8
                            counts[v] += 1; n += 1
                            o += 8
                        }
                    }
                }
                guard n > 0 else { continue }
                var seen = 0, level = 255
                for (value, count) in counts.enumerated() {
                    seen += count
                    if Double(seen) >= 0.9 * Double(n) { level = value; break }
                }
                levels.append(Double(level))
            }
        }
        guard let top = levels.max(), let bottom = levels.min(), top > 0 else { return 0 }
        return (top - bottom) / top
    }
}

/// The third step: each cut page levelled by its own paper, and the paper set at sRGB 238.
///
/// The paper of the page is the 95th percentile of the light, in linear light, in each of 20 × 20 blocks (the paper,
/// not the ink). The light of a pixel is its brightest channel, not the mean of the three as in the prototype: on a
/// yellow cover (The Humane Gardener) the mean set at 238 pushed red and green past 255 in two thirds of the cover;
/// with the brightest channel at 238 nothing of the paper is clipped, and grey paper is the same either way. A
/// surface of degree 2 is fitted to the blocks, robustly (the blocks under 0.92 of the fit are left out, four times
/// over: blocks of a picture, of a dark band, of the mat), and the page is divided by it and brought to the paper's
/// level. After the scanner's map this takes away what the map leaves (a page lying higher, a curve);
/// without a map it is the whole correction of the light, without the colour.
///
/// A page that is not paper (a dark cover, a photograph from edge to edge) has no paper level to set: the darker its
/// brightest blocks, the less it is changed, down to nothing (`weight`).
public enum PaperLevel {
    /// The paper's level on the sRGB scale.
    public static let target = 238.0
    /// White paper in a photograph straight from the scanner, in linear light (a white sheet reads about 233 in the
    /// middle of the scanner's mat): what `white` is without a map.
    public static let uncorrectedWhite = 0.8
    static let blocks = 20
    static let keep = 0.92
    static let rounds = 4
    /// The paper's level as a fraction of white paper under the same light: a page whose paper is darker than
    /// `darkest` is left as it is, and one lighter than `lightest` is levelled in full; in between, in part.
    static let darkest = 0.30, lightest = 0.50

    /// What the levelling found on a page.
    public struct Surface: Equatable, Sendable {
        /// Coefficients of the degree-2 surface, in linear light, over the position from −0.5 to 0.5.
        public var coefficients: [Double]
        /// The median of the surface: the level of the page's paper, in linear light.
        public var level: Double
        /// From 0 (left as it is) to 1 (levelled in full).
        public var weight: Double
        /// The blocks of paper the surface was fitted to.
        public var blocks: Int
    }

    /// The paper of a page. `white` is the level of white paper in the picture, in linear light: the map's peak
    /// after `LightField.correct`, or about 0.8 on a photograph straight from the scanner.
    public static func surface(of page: PixelImage, white: Double) -> Surface? {
        let w = page.width, h = page.height, n = blocks
        guard w >= n * 4, h >= n * 4 else { return nil }
        let bw = w / n, bh = h / n
        let toLinear = SRGB.toLinear
        // The 95th percentile of each block, from a histogram of its luminance in linear light.
        let bins = 2048
        var values = [Double](repeating: 0, count: n * n)
        page.data.withUnsafeBufferPointer { src in
            values.withUnsafeMutableBufferPointer { out in
                let o = out.baseAddress!
                DispatchQueue.concurrentPerform(iterations: n * n) { k in
                    let i = k / n, j = k % n
                    var counts = [Int32](repeating: 0, count: bins + 1)
                    var total = 0
                    for y in stride(from: i * bh, to: (i + 1) * bh, by: 2) {
                        var p = (y * w + j * bw) * 4
                        for _ in stride(from: 0, to: bw, by: 2) {
                            let l = max(toLinear[Int(src[p])], toLinear[Int(src[p + 1])], toLinear[Int(src[p + 2])])
                            counts[min(bins, Int(l * Float(bins)))] += 1
                            total += 1
                            p += 8
                        }
                    }
                    var seen = 0, level = bins
                    for (b, c) in counts.enumerated() {
                        seen += Int(c)
                        if Double(seen) >= 0.95 * Double(total) { level = b; break }
                    }
                    o[k] = (Double(level) + 0.5) / Double(bins)
                }
            }
        }
        var xs: [Double] = [], ys: [Double] = [], vs: [Double] = []
        for i in 0..<n {
            for j in 0..<n {
                xs.append((Double(j) + 0.5) / Double(n) - 0.5)
                ys.append((Double(i) + 0.5) / Double(n) - 0.5)
                vs.append(values[i * n + j])
            }
        }
        let allX = xs, allY = ys
        var coefficients = [Double](repeating: 0, count: 6)
        var used = vs.count
        var spanX = 1.0, spanY = 1.0
        for _ in 0..<rounds {
            guard xs.count >= 6 else { return nil }
            coefficients = Polynomial.fit(xs: xs, ys: ys, values: vs, degree: 2)
            used = xs.count
            spanX = (xs.max() ?? 0) - (xs.min() ?? 0); spanY = (ys.max() ?? 0) - (ys.min() ?? 0)
            var kx: [Double] = [], ky: [Double] = [], kv: [Double] = []
            for k in 0..<xs.count where vs[k] > keep * Polynomial.value(coefficients, x: xs[k], y: ys[k], degree: 2) {
                kx.append(xs[k]); ky.append(ys[k]); kv.append(vs[k])
            }
            xs = kx; ys = ky; vs = kv
        }
        let fitted = zip(allX, allY).map { Polynomial.value(coefficients, x: $0, y: $1, degree: 2) }
        let level = percentile(fitted, 0.5)
        guard level > 0 else { return nil }
        // Enough paper, spread over the page: a few blocks in one corner would carry a surface anywhere.
        let enough = used >= n * n / 10 && spanX >= 0.5 && spanY >= 0.5
        let t = min(1, max(0, (level / white - darkest) / (lightest - darkest)))
        let weight = enough ? t * t * (3 - 2 * t) : 0
        return Surface(coefficients: coefficients, level: level, weight: weight, blocks: used)
    }

    /// The page levelled by its paper, with the paper at `target`. See `surface(of:white:)`.
    public static func level(_ page: PixelImage, white: Double) -> PixelImage {
        guard let surface = surface(of: page, white: white), surface.weight > 0 else { return page }
        return apply(surface, to: page)
    }

    /// Divides the page by the surface and sets the paper at `target`, in linear light; the surface is kept within
    /// half and twice its level, so that no part of a page is darkened or lifted wildly.
    static func apply(_ surface: Surface, to page: PixelImage) -> PixelImage {
        let w = page.width, h = page.height
        let c = surface.coefficients.map(Float.init)
        let goal = Float(SRGB.linear(target)), level = Float(surface.level), weight = Float(surface.weight)
        var out = [UInt8](repeating: 255, count: w * h * 4)
        let toLinear = SRGB.toLinear, table = SRGB.fromLinear
        page.data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                toLinear.withUnsafeBufferPointer { lin in
                    table.withUnsafeBufferPointer { enc in
                        let s = src.baseAddress!, d = dst.baseAddress!, l = lin.baseAddress!, e = enc.baseAddress!
                        DispatchQueue.concurrentPerform(iterations: h) { y in
                            let v = (Float(y) + 0.5) / Float(h) - 0.5
                            // terms x^a·y^b in the order of `Polynomial`: 1, y, y², x, x·y, x²
                            let a0 = c[0] + c[1] * v + c[2] * v * v, a1 = c[3] + c[4] * v, a2 = c[5]
                            var p = y * w * 4
                            for x in 0..<w {
                                let u = (Float(x) + 0.5) / Float(w) - 0.5
                                let f = min(2 * level, max(0.5 * level, a0 + a1 * u + a2 * u * u))
                                var gain = goal / f
                                if weight < 1 { gain = expf(weight * logf(gain)) }
                                d[p] = SRGB.encode(l[Int(s[p])] * gain, e)
                                d[p + 1] = SRGB.encode(l[Int(s[p + 1])] * gain, e)
                                d[p + 2] = SRGB.encode(l[Int(s[p + 2])] * gain, e)
                                p += 4
                            }
                        }
                    }
                }
            }
        }
        return PixelImage(width: w, height: h, data: out)
    }
}

/// Polynomials in two variables, fitted by least squares.
enum Polynomial {
    /// The terms x^a·y^b, for a from 0 to `degree`, and b from 0 to `degree − a`.
    static func terms(x: Double, y: Double, degree: Int) -> [Double] {
        var out: [Double] = []
        out.reserveCapacity((degree + 1) * (degree + 2) / 2)
        var xa = 1.0
        for a in 0...degree {
            var yb = 1.0
            for _ in 0...(degree - a) {
                out.append(xa * yb)
                yb *= y
            }
            xa *= x
        }
        return out
    }

    static func value(_ coefficients: [Double], x: Double, y: Double, degree: Int) -> Double {
        zip(terms(x: x, y: y, degree: degree), coefficients).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// The least-squares coefficients, by the normal equations (the positions are within ±0.5, so they are well
    /// conditioned at these degrees), solved with partial pivoting.
    static func fit(xs: [Double], ys: [Double], values: [Double], degree: Int) -> [Double] {
        let m = (degree + 1) * (degree + 2) / 2
        var a = [Double](repeating: 0, count: m * m), b = [Double](repeating: 0, count: m)
        for k in 0..<xs.count {
            let t = terms(x: xs[k], y: ys[k], degree: degree)
            for i in 0..<m {
                b[i] += t[i] * values[k]
                for j in i..<m { a[i * m + j] += t[i] * t[j] }
            }
        }
        for i in 0..<m { for j in 0..<i { a[i * m + j] = a[j * m + i] } }
        // Gaussian elimination with partial pivoting.
        for col in 0..<m {
            var pivot = col
            for r in (col + 1)..<max(col + 1, m) where abs(a[r * m + col]) > abs(a[pivot * m + col]) { pivot = r }
            if pivot != col {
                for j in 0..<m { a.swapAt(col * m + j, pivot * m + j) }
                b.swapAt(col, pivot)
            }
            let p = a[col * m + col]
            guard abs(p) > 1e-300 else { continue }
            for r in (col + 1)..<max(col + 1, m) {
                let factor = a[r * m + col] / p
                guard factor != 0 else { continue }
                for j in col..<m { a[r * m + j] -= factor * a[col * m + j] }
                b[r] -= factor * b[col]
            }
        }
        var x = [Double](repeating: 0, count: m)
        for i in stride(from: m - 1, through: 0, by: -1) {
            var s = b[i]
            for j in (i + 1)..<max(i + 1, m) { s -= a[i * m + j] * x[j] }
            let p = a[i * m + i]
            x[i] = abs(p) > 1e-300 ? s / p : 0
        }
        return x
    }
}

/// The value below which a fraction `q` of the values lie (nearest rank).
func percentile(_ values: [Double], _ q: Double) -> Double {
    guard !values.isEmpty else { return 0 }
    let sorted = values.sorted()
    return sorted[min(sorted.count - 1, max(0, Int((Double(sorted.count - 1) * q).rounded())))]
}

/// A mask shrunk by `radius` cells: a cell stays only when every cell in the square around it is set (a minimum
/// filter, as the prototype's `MinFilter(9)` for a radius of 4). Done one axis at a time.
func eroded(_ mask: [Bool], width w: Int, height h: Int, radius: Int) -> [Bool] {
    var rows = [Bool](repeating: false, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            var all = true
            for dx in -radius...radius {
                let xx = x + dx
                if xx < 0 || xx >= w || !mask[y * w + xx] { all = false; break }
            }
            rows[y * w + x] = all
        }
    }
    var out = [Bool](repeating: false, count: w * h)
    for y in 0..<h {
        for x in 0..<w {
            var all = true
            for dy in -radius...radius {
                let yy = y + dy
                if yy < 0 || yy >= h || !rows[yy * w + x] { all = false; break }
            }
            out[y * w + x] = all
        }
    }
    return out
}
