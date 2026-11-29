import CoreGraphics
import CoreVideo
import Foundation

/// An 8-bit image held in memory in BGRA order (the order cameras deliver), row-major, 4 bytes per pixel.
///
/// The alpha byte is ignored on input and written as 255. All processing in CopistaKit happens on this type so
/// that the maths can be unit-tested without touching Core Graphics.
public struct PixelImage: @unchecked Sendable {
    public static let bytesPerPixel = 4

    public let width: Int
    public let height: Int
    /// `width * height * 4` bytes, BGRA.
    public var data: [UInt8]

    public var bytesPerRow: Int { width * Self.bytesPerPixel }

    public init(width: Int, height: Int, data: [UInt8]) {
        precondition(width > 0 && height > 0, "empty image")
        precondition(data.count == width * height * Self.bytesPerPixel, "wrong buffer size")
        self.width = width
        self.height = height
        self.data = data
    }

    /// A black opaque image.
    public init(width: Int, height: Int) {
        precondition(width > 0 && height > 0, "empty image")
        self.width = width
        self.height = height
        var buffer = [UInt8](repeating: 0, count: width * height * Self.bytesPerPixel)
        var i = 3
        while i < buffer.count {
            buffer[i] = 255
            i += 4
        }
        self.data = buffer
    }

    // MARK: - Core Graphics

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let bitmapInfo: UInt32 =
        CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue

    /// Decodes a `CGImage` into BGRA (sRGB).
    public init?(cgImage: CGImage) {
        let w = cgImage.width, h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: Self.colorSpace, bitmapInfo: Self.bitmapInfo)
            else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, data: buffer)
    }

    /// The picture turned by this many degrees, clockwise on the picture, about its centre, with high-quality
    /// interpolation, the same size; the corners that come in are black, like the mat.
    public func rotated(byDegrees degrees: Double) -> PixelImage? {
        guard let source = makeCGImage(),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: Self.colorSpace, bitmapInfo: Self.bitmapInfo)
        else { return nil }
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.translateBy(x: Double(width) / 2, y: Double(height) / 2)
        context.rotate(by: -degrees * .pi / 180)   // Core Graphics turns anticlockwise, with y up
        context.translateBy(x: -Double(width) / 2, y: -Double(height) / 2)
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let turned = context.makeImage() else { return nil }
        return PixelImage(cgImage: turned)
    }

    /// Wraps the buffer in a `CGImage` (copies the bytes once).
    public func makeCGImage() -> CGImage? {
        let cfData = data.withUnsafeBufferPointer { CFDataCreate(nil, $0.baseAddress, $0.count) }
        guard let cfData, let provider = CGDataProvider(data: cfData) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow,
            space: Self.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: Self.bitmapInfo),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    // MARK: - Core Video

    /// Copies a 32BGRA pixel buffer. Returns nil for other pixel formats.
    public init?(pixelBuffer: CVPixelBuffer) {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        let w = CVPixelBufferGetWidth(pixelBuffer), h = CVPixelBufferGetHeight(pixelBuffer)
        guard w > 0, h > 0, let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let srcRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        buffer.withUnsafeMutableBytes { dst in
            for y in 0..<h {
                memcpy(dst.baseAddress! + y * w * 4, base + y * srcRow, w * 4)
            }
        }
        self.init(width: w, height: h, data: buffer)
    }

    /// Creates an IOSurface-backed 32BGRA pixel buffer with the same contents (used by the simulated camera).
    public func makePixelBuffer() -> CVPixelBuffer? {
        let attrs: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        var pb: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pb)
        guard let pb else { return nil }
        CVPixelBufferLockBaseAddress(pb, [])
        defer { CVPixelBufferUnlockBaseAddress(pb, []) }
        guard let base = CVPixelBufferGetBaseAddress(pb) else { return nil }
        let dstRow = CVPixelBufferGetBytesPerRow(pb)
        data.withUnsafeBytes { src in
            for y in 0..<height {
                memcpy(base + y * dstRow, src.baseAddress! + y * width * 4, width * 4)
            }
        }
        return pb
    }

    // MARK: - Geometry

    /// Copies a sub-rectangle. The rectangle is clamped to the image; returns nil if nothing is left.
    public func cropped(to rect: CGRect) -> PixelImage? {
        let x0 = max(0, Int(rect.minX.rounded())), y0 = max(0, Int(rect.minY.rounded()))
        let x1 = min(width, Int(rect.maxX.rounded())), y1 = min(height, Int(rect.maxY.rounded()))
        let w = x1 - x0, h = y1 - y0
        guard w > 0, h > 0 else { return nil }
        var out = [UInt8](repeating: 0, count: w * h * 4)
        data.withUnsafeBytes { src in
            out.withUnsafeMutableBytes { dst in
                for y in 0..<h {
                    memcpy(dst.baseAddress! + y * w * 4, src.baseAddress! + ((y0 + y) * width + x0) * 4, w * 4)
                }
            }
        }
        return PixelImage(width: w, height: h, data: out)
    }

    /// Rotates by 180 degrees (for scanners used from the other side of the table).
    public func rotated180() -> PixelImage {
        var out = [UInt8](repeating: 0, count: data.count)
        let n = width * height
        data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for i in 0..<n {
                    let s = i * 4, d = (n - 1 - i) * 4
                    dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]; dst[d + 3] = src[s + 3]
                }
            }
        }
        return PixelImage(width: width, height: height, data: out)
    }

    /// Resamples to an exact size with Core Graphics' high-quality filter (good for downscaling).
    public func resized(width newWidth: Int, height newHeight: Int) -> PixelImage? {
        guard let cg = makeCGImage() else { return nil }
        var buffer = [UInt8](repeating: 0, count: newWidth * newHeight * 4)
        let ok: Bool = buffer.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress, width: newWidth, height: newHeight, bitsPerComponent: 8,
                bytesPerRow: newWidth * 4, space: Self.colorSpace, bitmapInfo: Self.bitmapInfo)
            else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: newWidth, height: newHeight))
            return true
        }
        return ok ? PixelImage(width: newWidth, height: newHeight, data: buffer) : nil
    }
}

/// A single-channel 8-bit image, used for analysis (layout detection, motion, sharpness).
public struct GrayImage: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public var data: [UInt8]

    public init(width: Int, height: Int, data: [UInt8]) {
        precondition(data.count == width * height, "wrong buffer size")
        self.width = width
        self.height = height
        self.data = data
    }

    @inline(__always)
    public subscript(x: Int, y: Int) -> UInt8 { data[y * width + x] }
}

extension PixelImage {
    /// Luma (BT.601 weights in integer arithmetic), box-averaged over `factor × factor` blocks.
    /// Trailing rows/columns that do not fill a block are dropped.
    public func gray(downscaledBy factor: Int = 1) -> GrayImage {
        let f = max(1, factor)
        let w = width / f, h = height / f
        precondition(w > 0 && h > 0, "factor too large")
        var out = [UInt8](repeating: 0, count: w * h)
        let area = UInt32(f * f)
        data.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                DispatchQueue.concurrentPerform(iterations: h) { y in
                    var sums = [UInt32](repeating: 0, count: w)
                    for dy in 0..<f {
                        var p = ((y * f + dy) * width) * 4
                        for x in 0..<w {
                            var s: UInt32 = 0
                            for _ in 0..<f {
                                // 29 B + 150 G + 77 R, sum 256
                                s += 29 * UInt32(src[p]) + 150 * UInt32(src[p + 1]) + 77 * UInt32(src[p + 2])
                                p += 4
                            }
                            sums[x] += s >> 8
                        }
                    }
                    for x in 0..<w {
                        dst[y * w + x] = UInt8(min(255, (sums[x] + area / 2) / area))
                    }
                }
            }
        }
        return GrayImage(width: w, height: h, data: out)
    }
}

extension PixelImage {
    /// Area-weighted reduction, one axis at a time, as OpenCV's `INTER_AREA` does when shrinking: output pixel `k`
    /// covers the source interval from `k * s` to `(k + 1) * s` (with `s` = source size / output size), and every
    /// source pixel counts in proportion to the part of it inside that interval. This is how the UVDoc input was
    /// made when the network was validated; Core Graphics' filters move its answer by pixels.
    public func areaResized(width newWidth: Int, height newHeight: Int) -> PixelImage {
        precondition(newWidth > 0 && newHeight > 0, "empty size")
        let horizontal = Self.areaWeights(source: width, destination: newWidth)
        let vertical = Self.areaWeights(source: height, destination: newHeight)
        let sw = width, sh = height

        // Horizontal pass: sh rows of newWidth pixels, three channels, in Double.
        var temp = [Double](repeating: 0, count: newWidth * sh * 3)
        data.withUnsafeBufferPointer { src in
            temp.withUnsafeMutableBufferPointer { dst in
                let dstBase = dst.baseAddress!
                DispatchQueue.concurrentPerform(iterations: sh) { y in
                    let row = y * sw * 4
                    for (x, taps) in horizontal.enumerated() {
                        var b = 0.0, g = 0.0, r = 0.0
                        for (index, weight) in taps {
                            let p = row + index * 4
                            b += weight * Double(src[p]); g += weight * Double(src[p + 1]); r += weight * Double(src[p + 2])
                        }
                        let o = (y * newWidth + x) * 3
                        dstBase[o] = b; dstBase[o + 1] = g; dstBase[o + 2] = r
                    }
                }
            }
        }
        // Vertical pass into 8 bits, rounding to the nearest value.
        var out = [UInt8](repeating: 0, count: newWidth * newHeight * 4)
        temp.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                let dstBase = dst.baseAddress!
                DispatchQueue.concurrentPerform(iterations: newHeight) { y in
                    let taps = vertical[y]
                    for x in 0..<newWidth {
                        var b = 0.0, g = 0.0, r = 0.0
                        for (index, weight) in taps {
                            let p = (index * newWidth + x) * 3
                            b += weight * src[p]; g += weight * src[p + 1]; r += weight * src[p + 2]
                        }
                        let o = (y * newWidth + x) * 4
                        dstBase[o] = UInt8(max(0, min(255, b.rounded(.toNearestOrEven))))
                        dstBase[o + 1] = UInt8(max(0, min(255, g.rounded(.toNearestOrEven))))
                        dstBase[o + 2] = UInt8(max(0, min(255, r.rounded(.toNearestOrEven))))
                        dstBase[o + 3] = 255
                    }
                }
            }
        }
        return PixelImage(width: newWidth, height: newHeight, data: out)
    }

    /// For each output index, the source indices and their weights (summing to one).
    static func areaWeights(source: Int, destination: Int) -> [[(Int, Double)]] {
        let scale = Double(source) / Double(destination)
        return (0..<destination).map { k in
            let start = Double(k) * scale, end = Double(k + 1) * scale
            var taps: [(Int, Double)] = []
            var i = Int(start.rounded(.down))
            while Double(i) < end && i < source {
                let overlap = min(end, Double(i + 1)) - max(start, Double(i))
                if overlap > 1e-12 { taps.append((i, overlap / scale)) }
                i += 1
            }
            return taps
        }
    }
}
