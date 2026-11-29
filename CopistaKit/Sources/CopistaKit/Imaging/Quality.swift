import Foundation

/// Simple measurements that tell a good capture from a bad one.
public enum Quality {
    /// Variance of the Laplacian of the luma: the usual focus measure. It depends on the content of the page, so
    /// it is only meaningful when compared with other pages of the same book.
    public static func sharpness(of image: PixelImage) -> Double {
        // Half-size luma is enough and four times cheaper.
        let gray = image.gray(downscaledBy: image.width >= 800 ? 2 : 1)
        let w = gray.width, h = gray.height
        guard w >= 3, h >= 3 else { return 0 }
        var sum = 0.0, sumSquares = 0.0
        gray.data.withUnsafeBufferPointer { p in
            for y in 1..<(h - 1) {
                let row = y * w
                for x in 1..<(w - 1) {
                    let i = row + x
                    let horizontal: Int = Int(p[i - 1]) + Int(p[i + 1])
                    let vertical: Int = Int(p[i - w]) + Int(p[i + w])
                    let centre: Int = 4 * Int(p[i])
                    let l = Double(horizontal + vertical - centre)
                    sum += l
                    sumSquares += l * l
                }
            }
        }
        let n = Double((w - 2) * (h - 2))
        let mean = sum / n
        return sumSquares / n - mean * mean
    }

    /// Fraction of pixels in which every channel is at or above `level`: paper burnt out by a reflection.
    public static func glare(of image: PixelImage, level: UInt8 = 250) -> Double {
        var count = 0
        image.data.withUnsafeBufferPointer { p in
            var i = 0
            while i < p.count {
                if p[i] >= level && p[i + 1] >= level && p[i + 2] >= level { count += 1 }
                i += 4
            }
        }
        return Double(count) / Double(image.width * image.height)
    }
}
