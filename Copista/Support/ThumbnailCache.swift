import AppKit
import CopistaKit
import SwiftUI

/// Small pictures of the pages, decoded straight from the files at a reduced size and kept in memory.
final class ThumbnailCache: @unchecked Sendable {
    static let shared = ThumbnailCache()

    private let cache = NSCache<NSString, NSImage>()
    private let queue = DispatchQueue(label: "copista.thumbnails", qos: .userInitiated, attributes: .concurrent)

    init() {
        cache.countLimit = 600
    }

    private func key(_ url: URL, _ size: Int) -> NSString {
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        return "\(url.path)|\(size)|\(modified?.timeIntervalSince1970 ?? 0)" as NSString
    }

    func cached(_ url: URL, size: Int) -> NSImage? { cache.object(forKey: key(url, size)) }

    func load(_ url: URL, size: Int) async -> NSImage? {
        let k = key(url, size)
        if let hit = cache.object(forKey: k) { return hit }
        return await withCheckedContinuation { continuation in
            queue.async {
                guard let cg = ImageFiles.thumbnail(of: url, maxPixelSize: size) else {
                    continuation.resume(returning: nil)
                    return
                }
                let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                self.cache.setObject(image, forKey: k)
                continuation.resume(returning: image)
            }
        }
    }

    func removeAll() { cache.removeAllObjects() }
}

/// A picture file shown at a reduced size, loaded in the background.
struct ThumbnailImage: View {
    let url: URL
    var size = 320
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
            } else {
                Rectangle().fill(Palette.face)
                ProgressView().controlSize(.small)
            }
        }
        .task(id: url.path + "\(size)") {
            image = ThumbnailCache.shared.cached(url, size: size)
            if image == nil { image = await ThumbnailCache.shared.load(url, size: size) }
        }
    }
}
