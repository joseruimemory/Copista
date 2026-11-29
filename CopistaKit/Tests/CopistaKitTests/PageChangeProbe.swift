import XCTest
@testable import CopistaKit

/// Calibration only (run with COPISTA_PROBE=1): scores of the same photograph shifted against different pages.
final class PageChangeProbe: XCTestCase {
    func testProbe() throws {
        guard ProcessInfo.processInfo.environment["COPISTA_PROBE"] == "1" else { throw XCTSkip("probe") }
        let dir = RealPhotos.folder("jornal-horticolo-agricola-ensaio/originals")
        let ids = ["c0001", "c0002", "c0003", "c0005"]
        var frames: [String: AnalysisFrame] = [:]
        var images: [String: PixelImage] = [:]
        for id in ids {
            let img = try ImageFiles.loadPixels(URL(fileURLWithPath: dir + id + ".jpg"))
            images[id] = img; frames[id] = FrameSampler.sample(img)
        }
        for id in ids {
            let img = images[id]!
            for frac in [0.01, 0.025] {
                let dx = Int(Double(img.width) * frac)
                guard let moved = img.cropped(to: CGRect(x: dx, y: dx / 2, width: img.width - dx, height: img.height - dx / 2)) else { continue }
                let m = FrameSampler.sample(moved)
                // compare on the common size: the moved frame is smaller; take the original's matching window
                let a = frames[id]!.coarse(4), bb = m.coarse(4)
                let w = min(a.width, bb.width), h = min(a.height, bb.height)
                func cut(_ f: AnalysisFrame) -> AnalysisFrame { var p = [UInt8](); for y in 0..<h { p += f.pixels[(y * f.width)..<(y * f.width + w)] }; return AnalysisFrame(width: w, height: h, pixels: p) }
                for thr in [12, 20] { print("PROBE same", id, frac, thr, cut(a).shiftTolerantFractionChanged(from: cut(bb), threshold: thr, maxShift: 4)) }
            }
        }
        for (i, a) in ids.enumerated() { for b in ids[(i + 1)...] {
            for thr in [12, 20] { print("PROBE diff", a, b, thr, frames[a]!.coarse(4).shiftTolerantFractionChanged(from: frames[b]!.coarse(4), threshold: thr, maxShift: 4)) }
        } }
    }
}
