import CoreGraphics
import Foundation

public enum ExportError: Error, LocalizedError {
    case nothingToExport
    case cannotCreate(URL)

    public var errorDescription: String? {
        switch self {
        case .nothingToExport: return "The book has no pages yet."
        case .cannotCreate(let url): return "Could not create \(url.path)."
        }
    }
}

/// Writes a finished book as a PDF or as a folder of numbered pictures.
public enum BookExporter {
    /// Resolution assumed for the physical size of the pages when the book has no calibrated scale.
    public static let fallbackDPI = 300.0

    /// One PDF page per book page, all of the same size, so that the pages do not jump when the book is leafed through.
    /// The pages of a book are one size on paper and differ here only by a few pixels of cut, so
    /// the PDF page is the median width and the median height of the book's pages, at their real size; each page is
    /// fitted into it whole, never stretched or cropped, centred, and the thin band left over is filled with the
    /// tone of that page's own paper edge. JPEG pages are embedded as they are, without recompression.
    public static func exportPDF(book: Book, to url: URL, progress: ((Double) -> Void)? = nil) throws {
        let manifest = book.manifest
        let pages = manifest.orderedPages
        guard !pages.isEmpty else { throw ExportError.nothingToExport }
        let dpi = manifest.dpi ?? fallbackDPI
        let info: [CFString: Any] = [
            kCGPDFContextTitle: manifest.title,
            kCGPDFContextCreator: manifest.application,
        ]
        let images = pages.map { try? loadForPDF(book.url(for: $0.page.file)) }
        let loaded = images.compactMap { $0 }
        guard !loaded.isEmpty else { throw ExportError.nothingToExport }
        let size = uniformSize(of: loaded.map { CGSize(width: $0.width, height: $0.height) })
        var box = CGRect(x: 0, y: 0, width: size.width * 72 / dpi, height: size.height * 72 / dpi)
        guard let context = CGContext(url as CFURL, mediaBox: &box, info as CFDictionary) else {
            throw ExportError.cannotCreate(url)
        }
        for (index, image) in images.enumerated() {
            guard let image else { continue }
            context.beginPage(mediaBox: &box)
            context.setFillColor(edgeTone(of: image))
            context.fill(box)
            context.interpolationQuality = .high
            context.draw(image, in: fitted(CGSize(width: image.width, height: image.height), in: box))
            context.endPage()
            progress?(Double(index + 1) / Double(pages.count))
        }
        context.closePDF()
    }

    /// The common page size: the median width and the median height of the pages, in pixels.
    static func uniformSize(of sizes: [CGSize]) -> CGSize {
        func median(_ values: [CGFloat]) -> CGFloat {
            let sorted = values.sorted()
            let mid = sorted.count / 2
            return sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
        }
        return CGSize(width: median(sizes.map(\.width)), height: median(sizes.map(\.height)))
    }

    /// A page of this size fitted whole into `box`, keeping its proportions, centred.
    static func fitted(_ size: CGSize, in box: CGRect) -> CGRect {
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// The tone of the page's paper near its edge: a bright quartile (the 75th percentile), channel by channel, of a
    /// ring a little inside the edge of a 32 × 32 reduction, so that ink and pictures near the edge do not darken it.
    /// The outermost ring is not used: it holds what the cut left of the mat and of the leaves underneath. The tone
    /// is measured and filled in the page's own colour space, so that the band matches the paper in the PDF.
    static func edgeTone(of image: CGImage) -> CGColor {
        let n = 32, ring = 2
        var pixels = [UInt8](repeating: 255, count: n * n * 4)
        let space = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        pixels.withUnsafeMutableBytes { buffer in
            guard let small = CGContext(data: buffer.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                        bytesPerRow: n * 4, space: space,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            small.interpolationQuality = .medium
            small.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        var channels: [[UInt8]] = [[], [], []]
        for y in ring..<(n - ring) { for x in ring..<(n - ring)
            where x == ring || y == ring || x == n - 1 - ring || y == n - 1 - ring {
            for c in 0..<3 { channels[c].append(pixels[(y * n + x) * 4 + c]) }
        } }
        let tone = channels.map { values -> CGFloat in CGFloat(values.sorted()[values.count * 3 / 4]) / 255 }
        return CGColor(colorSpace: space, components: tone + [1])
            ?? CGColor(srgbRed: tone[0], green: tone[1], blue: tone[2], alpha: 1)
    }

    /// A `CGImage` that still carries its JPEG data, so that the PDF context can embed it untouched.
    private static func loadForPDF(_ url: URL) throws -> CGImage {
        let ext = url.pathExtension.lowercased()
        if ext == "jpg" || ext == "jpeg", let provider = CGDataProvider(url: url as CFURL),
           let image = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true,
                               intent: .defaultIntent) {
            return image
        }
        return try ImageFiles.load(url)
    }

    /// Copies the pages to `folder` as `<name>-0001.jpg`, `<name>-0002.jpg`, …; covers are named
    /// `<name>-cover` and `<name>-back-cover`. Returns the files written.
    @discardableResult
    public static func exportFolder(book: Book, to folder: URL, baseName: String? = nil) throws -> [URL] {
        let manifest = book.manifest
        let pages = manifest.orderedPages
        guard !pages.isEmpty else { throw ExportError.nothingToExport }
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = baseName ?? Book.slug(for: manifest.title)
        var written: [URL] = []
        var number = 0
        var covers: [PageRole: Int] = [:]
        var named: [String: Int] = [:]
        for entry in pages {
            let source = book.url(for: entry.page.file)
            let ext = source.pathExtension
            let leaf: String
            // A capture with a name gives it to its files (`<book>-lombada.jpg`), and takes no page number.
            if let given = entry.capture.name, !given.isEmpty {
                let label = Book.slug(for: given)
                let seen = named[label, default: 0] + 1
                named[label] = seen
                leaf = seen == 1 ? "\(name)-\(label).\(ext)" : "\(name)-\(label)-\(seen).\(ext)"
            } else {
                // The role in the book: a cover nobody marked is named as one too (`BookManifest.assumedCovers`).
                switch entry.role {
                case .page:
                number += 1
                leaf = String(format: "%@-%04d.%@", name, number, ext)
            case .frontCover, .backCover:
                let label = entry.role == .frontCover ? "cover" : "back-cover"
                let seen = covers[entry.role, default: 0] + 1
                covers[entry.role] = seen
                leaf = seen == 1 ? "\(name)-\(label).\(ext)" : "\(name)-\(label)-\(seen).\(ext)"
                }
            }
            let target = folder.appendingPathComponent(leaf)
            if fm.fileExists(atPath: target.path) {
                // Never overwrite: an earlier export stays as it is.
                throw ExportError.cannotCreate(target)
            }
            try fm.copyItem(at: source, to: target)
            written.append(target)
        }
        return written
    }
}
