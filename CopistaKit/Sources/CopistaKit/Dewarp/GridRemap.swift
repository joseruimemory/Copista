import Foundation

/// A coarse sampling grid predicted by a dewarping model.
///
/// For every node of a `rows × cols` mesh laid over the flat (output) page, the grid gives the position of that
/// point in the warped (source) image, in normalised coordinates: −1 is the centre of the first pixel, +1 the centre
/// of the last one (PyTorch's `align_corners=True` convention, which is what UVDoc uses).
public struct WarpGrid: Equatable, Sendable {
    public let rows: Int
    public let cols: Int
    /// `rows * cols` values, row-major.
    public var x: [Float]
    public var y: [Float]

    public init(rows: Int, cols: Int, x: [Float], y: [Float]) {
        precondition(rows >= 2 && cols >= 2, "grid too small")
        precondition(x.count == rows * cols && y.count == rows * cols, "wrong grid size")
        self.rows = rows
        self.cols = cols
        self.x = x
        self.y = y
    }

    /// Builds a grid from a planar buffer `[x plane | y plane]`, each `rows * cols` (the layout of UVDoc's output).
    public init(rows: Int, cols: Int, planar: [Float]) {
        precondition(planar.count == 2 * rows * cols, "wrong planar size")
        self.init(rows: rows, cols: cols, x: Array(planar[0..<(rows * cols)]), y: Array(planar[(rows * cols)...]))
    }

    /// The identity mapping (output equals source).
    public static func identity(rows: Int, cols: Int) -> WarpGrid {
        var x = [Float](repeating: 0, count: rows * cols), y = x
        for r in 0..<rows {
            for c in 0..<cols {
                x[r * cols + c] = -1 + 2 * Float(c) / Float(cols - 1)
                y[r * cols + c] = -1 + 2 * Float(r) / Float(rows - 1)
            }
        }
        return WarpGrid(rows: rows, cols: cols, x: x, y: y)
    }

    /// Position of a node in source pixels.
    @inline(__always)
    public func sourcePoint(row: Int, col: Int, sourceWidth: Int, sourceHeight: Int) -> (x: Double, y: Double) {
        let i = row * cols + col
        return ((Double(x[i]) + 1) * 0.5 * Double(sourceWidth - 1), (Double(y[i]) + 1) * 0.5 * Double(sourceHeight - 1))
    }
}

public enum GridRemap {
    public enum Interpolation: Sendable {
        case bilinear
        /// Catmull-Rom cubic: sharper than bilinear, at about three times the cost.
        case bicubic
    }

    /// The size the flat page should have so that it keeps the scale of the source: the median length, in source
    /// pixels, of the mesh lines across the page (width) and down the page (height).
    ///
    /// UVDoc returns the page stretched to whatever rectangle it is asked for; measuring the mesh restores the real
    /// proportions of the page and keeps one output pixel equal to one camera pixel on average.
    public static func naturalSize(of grid: WarpGrid, sourceWidth: Int, sourceHeight: Int) -> (width: Int, height: Int) {
        var across: [Double] = []
        across.reserveCapacity(grid.rows)
        for r in 0..<grid.rows {
            var length = 0.0
            var previous = grid.sourcePoint(row: r, col: 0, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
            for c in 1..<grid.cols {
                let p = grid.sourcePoint(row: r, col: c, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
                length += hypot(p.x - previous.x, p.y - previous.y)
                previous = p
            }
            across.append(length)
        }
        var down: [Double] = []
        down.reserveCapacity(grid.cols)
        for c in 0..<grid.cols {
            var length = 0.0
            var previous = grid.sourcePoint(row: 0, col: c, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
            for r in 1..<grid.rows {
                let p = grid.sourcePoint(row: r, col: c, sourceWidth: sourceWidth, sourceHeight: sourceHeight)
                length += hypot(p.x - previous.x, p.y - previous.y)
                previous = p
            }
            down.append(length)
        }
        let w = median(across), h = median(down)
        return (max(2, Int(w.rounded()) + 1), max(2, Int(h.rounded()) + 1))
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        let n = sorted.count
        return n % 2 == 1 ? sorted[n / 2] : (sorted[n / 2 - 1] + sorted[n / 2]) / 2
    }

    /// Resamples `source` through `grid` into an image of the given size.
    ///
    /// The grid is enlarged to the output size by bilinear interpolation between its nodes and each output pixel
    /// is then read from the source at the resulting position, with black outside the source. With `.bilinear`
    /// this reproduces `F.interpolate(grid, align_corners=True)` followed by `F.grid_sample(align_corners=True)`.
    public static func remap(
        _ source: PixelImage, through grid: WarpGrid, outputWidth: Int, outputHeight: Int,
        interpolation: Interpolation = .bilinear
    ) -> PixelImage {
        precondition(outputWidth >= 2 && outputHeight >= 2, "output too small")
        let sw = source.width, sh = source.height
        let rows = grid.rows, cols = grid.cols
        var out = [UInt8](repeating: 0, count: outputWidth * outputHeight * 4)
        let scaleRow = Float(rows - 1) / Float(outputHeight - 1)
        let scaleCol = Float(cols - 1) / Float(outputWidth - 1)
        let halfW = 0.5 * Float(sw - 1), halfH = 0.5 * Float(sh - 1)

        source.data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                grid.x.withUnsafeBufferPointer { gx in
                    grid.y.withUnsafeBufferPointer { gy in
                        DispatchQueue.concurrentPerform(iterations: outputHeight) { oy in
                            // Grid row for this output row.
                            let fr = Float(oy) * scaleRow
                            let r0 = min(Int(fr), rows - 2)
                            let tr = fr - Float(r0)
                            var lineX = [Float](repeating: 0, count: cols), lineY = lineX
                            for c in 0..<cols {
                                let a = r0 * cols + c, b = a + cols
                                lineX[c] = gx[a] + (gx[b] - gx[a]) * tr
                                lineY[c] = gy[a] + (gy[b] - gy[a]) * tr
                            }
                            var o = oy * outputWidth * 4
                            for ox in 0..<outputWidth {
                                let fc = Float(ox) * scaleCol
                                let c0 = min(Int(fc), cols - 2)
                                let tc = fc - Float(c0)
                                let u = lineX[c0] + (lineX[c0 + 1] - lineX[c0]) * tc
                                let v = lineY[c0] + (lineY[c0 + 1] - lineY[c0]) * tc
                                let sx = (u + 1) * halfW, sy = (v + 1) * halfH
                                switch interpolation {
                                case .bilinear:
                                    sampleBilinear(src, sw, sh, sx, sy, dst, o)
                                case .bicubic:
                                    sampleBicubic(src, sw, sh, sx, sy, dst, o)
                                }
                                dst[o + 3] = 255
                                o += 4
                            }
                        }
                    }
                }
            }
        }
        return PixelImage(width: outputWidth, height: outputHeight, data: out)
    }

    @inline(__always)
    private static func sampleBilinear(
        _ src: UnsafeBufferPointer<UInt8>, _ sw: Int, _ sh: Int, _ sx: Float, _ sy: Float,
        _ dst: UnsafeMutableBufferPointer<UInt8>, _ o: Int
    ) {
        let fx = sx.rounded(.down), fy = sy.rounded(.down)
        let x0 = Int(fx), y0 = Int(fy)
        // Entirely outside: black (zero padding).
        if x0 < -1 || y0 < -1 || x0 >= sw || y0 >= sh {
            dst[o] = 0; dst[o + 1] = 0; dst[o + 2] = 0
            return
        }
        let wx = sx - fx, wy = sy - fy
        let w00 = (1 - wx) * (1 - wy), w10 = wx * (1 - wy), w01 = (1 - wx) * wy, w11 = wx * wy
        let inX0 = x0 >= 0, inX1 = x0 + 1 < sw, inY0 = y0 >= 0, inY1 = y0 + 1 < sh
        let p00 = (inX0 && inY0) ? (y0 * sw + x0) * 4 : -1
        let p10 = (inX1 && inY0) ? (y0 * sw + x0 + 1) * 4 : -1
        let p01 = (inX0 && inY1) ? ((y0 + 1) * sw + x0) * 4 : -1
        let p11 = (inX1 && inY1) ? ((y0 + 1) * sw + x0 + 1) * 4 : -1
        for ch in 0..<3 {
            var value: Float = 0
            if p00 >= 0 { value += w00 * Float(src[p00 + ch]) }
            if p10 >= 0 { value += w10 * Float(src[p10 + ch]) }
            if p01 >= 0 { value += w01 * Float(src[p01 + ch]) }
            if p11 >= 0 { value += w11 * Float(src[p11 + ch]) }
            dst[o + ch] = UInt8(max(0, min(255, value.rounded())))
        }
    }

    @inline(__always)
    private static func cubicWeights(_ t: Float) -> (Float, Float, Float, Float) {
        // Catmull-Rom (a = -0.5)
        let t2 = t * t, t3 = t2 * t
        return (-0.5 * t3 + t2 - 0.5 * t,
                1.5 * t3 - 2.5 * t2 + 1,
                -1.5 * t3 + 2 * t2 + 0.5 * t,
                0.5 * t3 - 0.5 * t2)
    }

    @inline(__always)
    private static func sampleBicubic(
        _ src: UnsafeBufferPointer<UInt8>, _ sw: Int, _ sh: Int, _ sx: Float, _ sy: Float,
        _ dst: UnsafeMutableBufferPointer<UInt8>, _ o: Int
    ) {
        let fx = sx.rounded(.down), fy = sy.rounded(.down)
        let x0 = Int(fx), y0 = Int(fy)
        // Near the border fall back to bilinear, which handles the zero padding.
        if x0 < 1 || y0 < 1 || x0 + 2 >= sw || y0 + 2 >= sh {
            sampleBilinear(src, sw, sh, sx, sy, dst, o)
            return
        }
        let wx = cubicWeights(sx - fx), wy = cubicWeights(sy - fy)
        let base = ((y0 - 1) * sw + (x0 - 1)) * 4
        let stride = sw * 4
        for ch in 0..<3 {
            // Four horizontal taps on each of four rows (no heap allocation in this loop).
            @inline(__always) func row(_ p: Int) -> Float {
                wx.0 * Float(src[p]) + wx.1 * Float(src[p + 4]) + wx.2 * Float(src[p + 8]) + wx.3 * Float(src[p + 12])
            }
            let p = base + ch
            let value = wy.0 * row(p) + wy.1 * row(p + stride) + wy.2 * row(p + 2 * stride) + wy.3 * row(p + 3 * stride)
            dst[o + ch] = UInt8(max(0, min(255, value.rounded())))
        }
    }
}
