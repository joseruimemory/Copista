import CoreGraphics
import Foundation
@testable import CopistaKit

/// Synthetic pictures for the tests: no files, exact known geometry.
enum TestImages {
    /// A grey image filled with one value (BGR all equal).
    static func gray(width: Int, height: Int, value: UInt8) -> PixelImage {
        var image = PixelImage(width: width, height: height)
        image.data.withUnsafeMutableBufferPointer { p in
            var i = 0
            while i < p.count {
                p[i] = value; p[i + 1] = value; p[i + 2] = value; p[i + 3] = 255
                i += 4
            }
        }
        return image
    }

    static func fill(_ image: inout PixelImage, _ rect: CGRect, value: UInt8) {
        let x0 = max(0, Int(rect.minX)), x1 = min(image.width, Int(rect.maxX))
        let y0 = max(0, Int(rect.minY)), y1 = min(image.height, Int(rect.maxY))
        guard x0 < x1, y0 < y1 else { return }
        let w = image.width
        image.data.withUnsafeMutableBufferPointer { p in
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let i = (y * w + x) * 4
                    p[i] = value; p[i + 1] = value; p[i + 2] = value
                }
            }
        }
    }

    /// An open book on a black mat: bright paper, a dark fold, lines of "text", and a narrow ruler above it.
    static func openBook(width: Int = 1600, height: Int = 1200, paper: CGRect, gutterX: Int) -> PixelImage {
        var image = gray(width: width, height: height, value: 20)
        fill(&image, paper, value: 225)
        // the ruler: narrower than the book, touching its top edge
        fill(&image, CGRect(x: paper.midX - paper.width * 0.25, y: paper.minY - 60, width: paper.width * 0.5, height: 60),
             value: 200)
        // text lines on both pages (dark but wide blocks)
        var y = Int(paper.minY) + 40
        while y < Int(paper.maxY) - 40 {
            fill(&image, CGRect(x: paper.minX + 40, y: Double(y), width: Double(gutterX) - paper.minX - 80, height: 6), value: 60)
            fill(&image, CGRect(x: Double(gutterX + 40), y: Double(y), width: paper.maxX - Double(gutterX) - 80, height: 6), value: 60)
            y += 18
        }
        // the fold: a thin shadow
        fill(&image, CGRect(x: gutterX - 4, y: Int(paper.minY), width: 8, height: Int(paper.height)), value: 110)
        return image
    }

    /// The empty mat as an overhead scanner shows it once the book is lifted away (measured on a real frame): the
    /// auto-exposure lifts the black mat to grey (73 at the edges), the lamp's light is a broad soft band down the middle
    /// (to 150), and two glass weights lie at its sides. The band has no edge, the weights are round: no paper, the
    /// empty mat, and no page made of it.
    static func liftedMat(width w: Int = 1600, height h: Int = 1200) -> PixelImage {
        var image = gray(width: w, height: h, value: 73)
        for y in 0..<h {
            for x in 0..<w {
                // The band: a bell across, 77 levels over the mat at its middle, a third of the width wide.
                let u = (Double(x) - Double(w) / 2) / (Double(w) / 6), v = (Double(y) - Double(h) / 2) / Double(h)
                let level = 73 + 77 * exp(-u * u) * (1 - 0.3 * v * v)
                let i = (y * w + x) * 4
                image.data[i] = UInt8(level); image.data[i + 1] = UInt8(level); image.data[i + 2] = UInt8(level)
            }
        }
        // The glass weights: a bright rim, the mat seen through it.
        for cx in [Double(w) * 0.05, Double(w) * 0.95] {
            let cy = Double(h) * 0.48, r = Double(w) * 0.06
            for y in Int(cy - r)...Int(cy + r) {
                for x in max(0, Int(cx - r))...min(w - 1, Int(cx + r)) {
                    let d = hypot(Double(x) - cx, Double(y) - cy)
                    guard d <= r else { continue }
                    let value: UInt8 = d > r * 0.75 || d < r * 0.15 ? 235 : 60
                    let i = (y * w + x) * 4
                    image.data[i] = value; image.data[i + 1] = value; image.data[i + 2] = value
                }
            }
        }
        return image
    }

    /// A checkerboard, useful to see resampling errors.
    static func checkerboard(width: Int, height: Int, square: Int) -> PixelImage {
        var image = gray(width: width, height: height, value: 0)
        for y in stride(from: 0, to: height, by: square) {
            for x in stride(from: 0, to: width, by: square) where ((x / square) + (y / square)) % 2 == 0 {
                fill(&image, CGRect(x: x, y: y, width: square, height: square), value: 255)
            }
        }
        return image
    }

    static func frame(width: Int = 64, height: Int = 48, value: UInt8) -> AnalysisFrame {
        AnalysisFrame(width: width, height: height, pixels: [UInt8](repeating: value, count: width * height))
    }

    static func temporaryFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("copista-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

/// Photographs of real books, which are not in the repository: the tests that use them look for them in the folder
/// named by the environment variable COPISTA_TEST_PHOTOS, and are skipped when it is not set or a file is missing.
enum RealPhotos {
    static let root: URL? = ProcessInfo.processInfo.environment["COPISTA_TEST_PHOTOS"]
        .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }

    /// The path of a photograph under the folder (a path that does not exist without it).
    static func path(_ relative: String) -> String {
        guard let root else { return "/COPISTA_TEST_PHOTOS-not-set/" + relative }
        return root.appendingPathComponent(relative).path
    }

    /// A folder of photographs under it, with a slash at the end, for the file names to follow.
    static func folder(_ relative: String) -> String { path(relative) + "/" }
}
