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
