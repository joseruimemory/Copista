import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How an image is written to disk.
public enum ImageFileFormat: Codable, Equatable, Sendable {
    /// JPEG with a quality between 0 and 1.
    case jpeg(quality: Double)
    /// Lossless PNG.
    case png

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        }
    }
}

public enum ImageFileError: Error, LocalizedError {
    case cannotRead(URL)
    case cannotWrite(URL)

    public var errorDescription: String? {
        switch self {
        case .cannotRead(let url): return "Cannot read image at \(url.path)"
        case .cannotWrite(let url): return "Cannot write image to \(url.path)"
        }
    }
}

/// Reading and writing image files through ImageIO.
public enum ImageFiles {
    /// The string written into the Software metadata field of every file.
    public static var softwareName = "Copista"

    public static func load(_ url: URL) throws -> CGImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options),
              let image = CGImageSourceCreateImageAtIndex(source, 0, options)
        else { throw ImageFileError.cannotRead(url) }
        return image
    }

    public static func loadPixels(_ url: URL) throws -> PixelImage {
        guard let pixels = PixelImage(cgImage: try load(url)) else { throw ImageFileError.cannotRead(url) }
        return pixels
    }

    /// Pixel size without decoding the image.
    public static func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (w, h)
    }

    /// A thumbnail whose longest side is at most `maxPixelSize`, decoded straight from the file.
    public static func thumbnail(of url: URL, maxPixelSize: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Writes atomically (to a temporary file in the same folder, then renamed).
    /// - Parameter dpi: written into the file so that the physical size of the page is known.
    public static func write(_ image: CGImage, to url: URL, format: ImageFileFormat, dpi: Double? = nil) throws {
        let type: UTType
        var properties: [CFString: Any] = [:]
        switch format {
        case .jpeg(let quality):
            type = .jpeg
            properties[kCGImageDestinationLossyCompressionQuality] = min(1, max(0, quality))
        case .png:
            type = .png
        }
        if let dpi, dpi > 0 {
            properties[kCGImagePropertyDPIWidth] = dpi
            properties[kCGImagePropertyDPIHeight] = dpi
        }
        properties[kCGImagePropertyTIFFDictionary] = [kCGImagePropertyTIFFSoftware: softwareName] as CFDictionary

        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        guard let destination = CGImageDestinationCreateWithURL(temporary as CFURL, type.identifier as CFString, 1, nil)
        else { throw ImageFileError.cannotWrite(url) }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: temporary)
            throw ImageFileError.cannotWrite(url)
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw ImageFileError.cannotWrite(url)
        }
    }

    public static func write(_ image: PixelImage, to url: URL, format: ImageFileFormat, dpi: Double? = nil) throws {
        guard let cg = image.makeCGImage() else { throw ImageFileError.cannotWrite(url) }
        try write(cg, to: url, format: format, dpi: dpi)
    }
}
