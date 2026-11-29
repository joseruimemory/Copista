import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

/// A small grey picture of a video frame, used to decide whether the scene is moving.
public struct AnalysisFrame: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height, "wrong buffer size")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    public var mean: Double {
        var sum = 0
        for p in pixels { sum += Int(p) }
        return Double(sum) / Double(max(1, pixels.count))
    }

    /// Fraction of samples that differ from `other` by more than `threshold` grey levels, after removing the
    /// difference between the two means (so that the camera adjusting its exposure does not count as motion).
    public func fractionChanged(from other: AnalysisFrame, threshold: Int) -> Double {
        guard width == other.width, height == other.height, !pixels.isEmpty else { return 1 }
        let shift = Int((mean - other.mean).rounded())
        var changed = 0
        pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                for i in 0..<a.count where abs(Int(a[i]) - Int(b[i]) - shift) > threshold { changed += 1 }
            }
        }
        return Double(changed) / Double(pixels.count)
    }

    /// The same frame averaged over `factor` × `factor` blocks: the layout of a page (columns, paragraphs, pictures,
    /// margins) without the texture of its text, which a small move changes completely.
    public func coarse(_ factor: Int) -> AnalysisFrame {
        let w = max(1, width / factor), h = max(1, height / factor)
        var out = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h { for x in 0..<w {
            var sum = 0
            for dy in 0..<factor { for dx in 0..<factor { sum += Int(pixels[(y * factor + dy) * width + x * factor + dx]) } }
            out[y * w + x] = UInt8(sum / (factor * factor))
        } }
        return AnalysisFrame(width: w, height: h, pixels: out)
    }

    /// The smallest fraction changed over small shifts of one frame against the other (up to `maxShift` samples each
    /// way), counted on the overlap: the same page moved or nudged a little scores low, a different page does not.
    public func shiftTolerantFractionChanged(from other: AnalysisFrame, threshold: Int, maxShift: Int) -> Double {
        guard width == other.width, height == other.height, !pixels.isEmpty else { return 1 }
        let offset = Int((mean - other.mean).rounded())
        var best = 1.0
        pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                for dy in -maxShift...maxShift {
                    for dx in -maxShift...maxShift {
                        let x0 = max(0, dx), x1 = min(width, width + dx), y0 = max(0, dy), y1 = min(height, height + dy)
                        guard x1 - x0 > width / 2, y1 - y0 > height / 2 else { continue }
                        var changed = 0
                        for y in y0..<y1 {
                            let ra = y * width, rb = (y - dy) * width - dx
                            for x in x0..<x1 where abs(Int(a[ra + x]) - Int(b[rb + x]) - offset) > threshold { changed += 1 }
                        }
                        best = min(best, Double(changed) / Double((x1 - x0) * (y1 - y0)))
                    }
                }
            }
        }
        return best
    }
}

public enum FrameSampler {
    /// Reduces a 32BGRA pixel buffer to a grey frame about `targetWidth` wide, each sample being the mean green
    /// value of a whole block of pixels.
    ///
    /// Averaging whole blocks matters: measured on the development scanner (5104 × 3828, nothing moving), 2 × 2 samples
    /// change by more than 12 grey levels between consecutive frames in 3.8 % of the places, so noise looked like
    /// motion; with 16 × 16 blocks that falls to under 0.01 %.
    public static func sample(_ pixelBuffer: CVPixelBuffer, targetWidth: Int = 320) -> AnalysisFrame? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let w = CVPixelBufferGetWidth(pixelBuffer), h = CVPixelBufferGetHeight(pixelBuffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixelBuffer)
        return sample(base: base.assumingMemoryBound(to: UInt8.self), width: w, height: h, rowBytes: rowBytes,
                      targetWidth: targetWidth)
    }

    public static func sample(_ image: PixelImage, targetWidth: Int = 320) -> AnalysisFrame {
        image.data.withUnsafeBufferPointer {
            sample(base: $0.baseAddress!, width: image.width, height: image.height, rowBytes: image.bytesPerRow,
                   targetWidth: targetWidth)
        }
    }

    private static func sample(base: UnsafePointer<UInt8>, width w: Int, height h: Int, rowBytes: Int,
                               targetWidth: Int) -> AnalysisFrame {
        let step = max(1, w / max(1, targetWidth))
        let ow = max(1, w / step), oh = max(1, h / step)
        let area = UInt32(step * step)
        var out = [UInt8](repeating: 0, count: ow * oh)
        out.withUnsafeMutableBufferPointer { dst in
            let dstBase = dst.baseAddress!
            DispatchQueue.concurrentPerform(iterations: oh) { oy in
                var sums = [UInt32](repeating: 0, count: ow)
                sums.withUnsafeMutableBufferPointer { acc in
                    for dy in 0..<step {
                        // +1: the green byte of BGRA
                        let row = base + (oy * step + dy) * rowBytes + 1
                        for ox in 0..<ow {
                            var p = ox * step * 4
                            var s: UInt32 = 0
                            for _ in 0..<step {
                                s &+= UInt32(row[p])
                                p += 4
                            }
                            acc[ox] &+= s
                        }
                    }
                    for ox in 0..<ow { dstBase[oy * ow + ox] = UInt8(min(255, (acc[ox] + area / 2) / area)) }
                }
            }
        }
        return AnalysisFrame(width: ow, height: oh, pixels: out)
    }
}

/// Thresholds of the automatic capture.
public struct AutoCaptureConfig: Codable, Equatable, Sendable {
    /// Grey levels a sample must change by, between two frames, to count as moving.
    public var pixelThreshold = 8
    /// Fraction of moving samples that means a page is being turned (or the book is being handled).
    public var motionStartFraction = 0.02
    /// Consecutive frames above `motionStartFraction` needed to arm the capture.
    public var motionStartFrames = 2
    /// Fraction of moving samples below which a frame counts as still (trembling fingers stay under it).
    public var stillFraction = 0.004
    /// How long the scene must stay still before the picture is taken.
    public var stillSeconds = 0.8
    /// A scene this close to the last captured one is the same page, and is not captured again.
    /// Compared at the analysis resolution, allowing a move of up to `duplicateShift` samples. Recalibrated on the
    /// Cartilha: two different pages of plain text scored only 0.034 to 0.10, the same page nudged
    /// 0.012 to 0.044, so the two overlap. A missed page is worse than a repeated one, so only a scene that is
    /// practically unchanged (under 0.02: a hand passing without moving the book) is skipped; a nudged page may be
    /// photographed again. The first threshold, 0.11 on a coarse layout, made Auto skip new pages of the booklet.
    public var duplicatePixelThreshold = 30
    public var duplicateFraction = 0.02
    public var duplicateCoarse = 1
    public var duplicateShift = 8
    /// «Only new pages»: the still scene is
    /// compared with the last picture by `PageMatch`, finely and inside the paper, and a page that matches it is
    /// skipped, so the book can be straightened without a second picture. A similarity of `newPageSimilarity` or more
    /// is the same page. Measured on the 37 photographs of the Cartilha: consecutive pages of plain text
    /// give 0.05 to 0.10, the same page moved by whole samples 1.00, turned by 0.5° to 1° 0.69 to 0.85, by 2° 0.47 to
    /// 0.51, by 3° 0.27 to 0.36. (The first comparison, 0.11 on a coarse layout, lost 26 of the 37 pages.)
    public var onlyNewPages = false
    public var newPageSimilarity = 0.25
    /// Minimum time between two automatic captures.
    public var minimumInterval = 1.0
    /// After the application changes the scanner's tone (`FrameHub`, the light on the paper), the time during which
    /// the frames show that change and not motion: they are not compared, and the stillness starts again after it.
    /// Measured on the development scanner, at 10 to 11 frames a second: a step of contrast shows 0.2 to 0.3 s
    /// after it is asked for, all in one frame (12 % of the samples changed from the frame before, which is motion),
    /// and the frames after it change by nothing from one to the next; 0.6 s is twice that.
    public var toneChangeSeconds = 0.6

    public init() {}
}

public enum AutoCaptureState: Equatable, Sendable {
    /// Nothing has moved since the last capture.
    case idle
    /// Something is moving in front of the camera.
    case moving
    /// The scene is still; `progress` goes from 0 to 1 while the capture waits.
    case settling(progress: Double)
    /// There is no book on the mat (it was lifted away): nothing is photographed until one is laid on it and is still
    /// (otherwise Auto photographs the empty mat unless it is switched off by hand).
    case waitingForBook
}

public struct AutoCaptureDecision: Equatable, Sendable {
    public var state: AutoCaptureState
    /// True on the frame at which the picture should be taken.
    public var shouldCapture: Bool
    public var movingFraction: Double
    /// True on the frame at which a still scene was found to be the page already captured, and was not captured.
    public var sameAsLastCapture = false
    /// True on the frame at which a still scene was found to be the empty mat, and was not captured.
    public var emptyMat = false
}

/// What the camera's owner (`FrameHub`) knows of a frame besides its motion.
public struct StillScene {
    /// The paper, as fractions of the frame's width and height, if it was found.
    public var paper: CGRect?
    /// The scanner's mat with no book on it, as last measured (twice a second): what the state shows
    /// (`AutoCaptureState.waitingForBook`).
    public var emptyMat = false
    /// The same, measured on this very frame, asked for only when a still scene is about to be photographed: the
    /// measurement of `emptyMat` may be up to half a second old, from before the book was laid down. Without it,
    /// `emptyMat` decides.
    public var emptyMatNow: (() -> Bool)?
    /// The frame sampled `PageMatch.detailWidth` wide, for «Only new pages». Without it, the analysis frame is used.
    public var detail: (() -> AnalysisFrame?)?

    public init(paper: CGRect? = nil, emptyMat: Bool = false, emptyMatNow: (() -> Bool)? = nil,
                detail: (() -> AnalysisFrame?)? = nil) {
        self.paper = paper
        self.emptyMat = emptyMat
        self.emptyMatNow = emptyMatNow
        self.detail = detail
    }
}

/// Decides when to take a picture: after something moved (a page was turned) and the scene has been still for a
/// moment. Pure logic over `AnalysisFrame`s, so that it can be tested without a camera.
public struct AutoCaptureDetector: Sendable {
    public var config: AutoCaptureConfig

    private var previous: AnalysisFrame?
    private var reference: AnalysisFrame?
    /// The last picture sampled finely, for «Only new pages».
    private var referenceDetail: AnalysisFrame?
    private var armed = false
    private var motionRun = 0
    private var stillSince: Double?
    private var lastCaptureTime = -Double.infinity
    private var blindUntil = -Double.infinity

    public init(config: AutoCaptureConfig = AutoCaptureConfig()) {
        self.config = config
    }

    /// The most recent frame seen.
    public var latestFrame: AnalysisFrame? { previous }

    public mutating func ingest(_ frame: AnalysisFrame, at time: Double, scene: StillScene = StillScene())
        -> AutoCaptureDecision
    {
        if time < blindUntil {
            // The scanner's tone is changing: this frame is the new reference, and the stillness starts after.
            previous = frame
            stillSince = nil
            motionRun = 0
            return AutoCaptureDecision(state: armed ? .settling(progress: 0) : .idle, shouldCapture: false,
                                       movingFraction: 0)
        }
        guard let last = previous, last.width == frame.width, last.height == frame.height else {
            previous = frame
            return AutoCaptureDecision(state: armed ? .moving : .idle, shouldCapture: false, movingFraction: 0)
        }
        let moving = frame.fractionChanged(from: last, threshold: config.pixelThreshold)
        previous = frame

        if moving >= config.motionStartFraction {
            motionRun += 1
            stillSince = nil
            if motionRun >= config.motionStartFrames { armed = true }
            return AutoCaptureDecision(state: armed ? .moving : .idle, shouldCapture: false, movingFraction: moving)
        }
        motionRun = 0
        if moving > config.stillFraction {
            stillSince = nil
            return AutoCaptureDecision(state: armed ? .moving : .idle, shouldCapture: false, movingFraction: moving)
        }
        // A still scene with no book on the mat: Auto stays on, and waits for one.
        let rest: AutoCaptureState = scene.emptyMat ? .waitingForBook : .idle
        guard armed else {
            return AutoCaptureDecision(state: rest, shouldCapture: false, movingFraction: moving)
        }
        let since = stillSince ?? time
        stillSince = since
        let elapsed = time - since
        if elapsed >= config.stillSeconds, time - lastCaptureTime >= config.minimumInterval {
            armed = false
            stillSince = nil
            if scene.emptyMatNow?() ?? scene.emptyMat {
                // Nothing to photograph. The book laid down next moves the scene, which arms the capture again.
                return AutoCaptureDecision(state: .waitingForBook, shouldCapture: false, movingFraction: moving,
                                           emptyMat: true)
            }
            let detail = scene.detail?()
            if isSamePage(frame, detail: detail, paper: scene.paper) {
                // Something moved but the page is the one already captured, perhaps nudged.
                return AutoCaptureDecision(state: .idle, shouldCapture: false, movingFraction: moving,
                                           sameAsLastCapture: true)
            }
            lastCaptureTime = time
            reference = frame
            referenceDetail = detail
            return AutoCaptureDecision(state: .idle, shouldCapture: true, movingFraction: moving)
        }
        if scene.emptyMat {
            return AutoCaptureDecision(state: .waitingForBook, shouldCapture: false, movingFraction: moving)
        }
        return AutoCaptureDecision(state: .settling(progress: min(1, elapsed / max(0.001, config.stillSeconds))),
                                   shouldCapture: false, movingFraction: moving)
    }

    /// Makes the next still scene count as new, even without motion before it: switching the automatic capture on
    /// with a book already in place photographs it once.
    public mutating func arm() {
        armed = true
        stillSince = nil
    }

    /// The application has just changed the scanner's tone: the frames of the next `toneChangeSeconds` are not
    /// motion, and the stillness that leads to a capture is measured on the frames after them.
    public mutating func noteToneChange(at time: Double) {
        blindUntil = max(blindUntil, time + config.toneChangeSeconds)
        stillSince = nil
        motionRun = 0
    }

    /// Whether a still scene is the page of the last picture. «At every movement»: only a scene practically unchanged
    /// (a hand passing without moving the book). «Only new pages»: the same page, even moved or turned a little
    /// (`PageMatch`, on the finer frames when there are both, inside the paper).
    func isSamePage(_ frame: AnalysisFrame, detail: AnalysisFrame?, paper: CGRect?) -> Bool {
        guard let reference else { return false }
        guard config.onlyNewPages else {
            return frame.coarse(config.duplicateCoarse).shiftTolerantFractionChanged(
                from: reference.coarse(config.duplicateCoarse), threshold: config.duplicatePixelThreshold,
                maxShift: config.duplicateShift) < config.duplicateFraction
        }
        // No outline of the paper (a cover too dark for it): the whole picture would be compared, mostly mat and glass
        // weights, which look alike from one book to the next (a very dark cover would be taken for the page before).
        // Then it is a new page: a missed page is worse than a repeated one.
        guard paper != nil else { return false }
        let (scene, last) = if let detail, let referenceDetail, detail.width == referenceDetail.width,
                                detail.height == referenceDetail.height { (detail, referenceDetail) } else { (frame, reference) }
        // Too little on the page to tell (blank paper): a new page, since a missed page is worse than a repeated one.
        guard let similarity = PageMatch.similarity(of: scene, to: last, paper: paper) else { return false }
        return similarity >= config.newPageSimilarity
    }

    /// Call after any capture (manual ones too): the current scene becomes the one not to capture again; `detail` is
    /// the same frame sampled `PageMatch.detailWidth` wide, for «Only new pages».
    public mutating func noteCaptured(at time: Double, detail: AnalysisFrame? = nil) {
        reference = previous
        referenceDetail = detail
        armed = false
        stillSince = nil
        motionRun = 0
        lastCaptureTime = time
    }

    public mutating func reset() {
        previous = nil
        reference = nil
        referenceDetail = nil
        armed = false
        motionRun = 0
        stillSince = nil
        lastCaptureTime = -Double.infinity
        blindUntil = -Double.infinity
    }
}

/// «Only new pages»: whether a still scene shows the page of the last picture, perhaps nudged or turned a little, or
/// another page (the first comparison, the layout of the pages on 85 × 64 blocks, took 26 of the
/// 37 pages of the Cartilha for the page before, because pages of plain text have the same layout).
///
/// The paper, without its outer 6 %, is cut into 8 × 6 tiles, and each tile of the scene is looked for in the last
/// picture on its own, so that a book turned a little is still found (each tile moves by its own amount): first on
/// the frames reduced three times, up to 16 reduced samples each way (about 2 cm on the scanner), then finely,
/// ±4 samples around it. The fine match is the correlation of the horizontal gradients, the edges of the letters:
/// two different pages of text share their lines, which fall at the same heights on every page of a book, but not
/// their letters. Tiles of blank paper say nothing and are left out; the answer is the median of the others.
public enum PageMatch {
    /// The width of the frames compared: on the scanner (5104 pixels) a sample is 5 × 5 pixels, three times finer than
    /// the analysis frame, where the words of a page of text can be told apart.
    public static let detailWidth = 1020
    static let columns = 8, rows = 6
    static let reduction = 3, reach = 16, fineReach = 4
    /// The standard deviation of a tile's gradient below which it is blank paper, and the fewest tiles to decide on.
    static let minimumTexture = 8.0, minimumTiles = 6

    /// From −1 to 1: 1 is the same page; nil when there is too little on the paper to tell (both frames the same size).
    /// `paper` is in fractions of the frame (the whole frame when nil).
    public static func similarity(of scene: AnalysisFrame, to reference: AnalysisFrame, paper: CGRect?,
                                  fewestTiles: Int? = nil) -> Double? {
        let k = reduction
        guard scene.width == reference.width, scene.height == reference.height,
              scene.width >= 8 * k, scene.height >= 8 * k else { return nil }
        let w = Double(scene.width), h = Double(scene.height)
        let frame = CGRect(x: 0, y: 0, width: w, height: h)
        let box = (paper.map { CGRect(x: $0.minX * w, y: $0.minY * h, width: $0.width * w, height: $0.height * h) }
                   ?? frame).intersection(frame)
        guard !box.isNull, box.width >= Double(columns * k * 2), box.height >= Double(rows * k * 2) else { return nil }
        let inner = box.insetBy(dx: box.width * 0.06, dy: box.height * 0.06)
        let coarseScene = scene.coarse(k), coarseReference = reference.coarse(k)
        let edgesScene = scene.horizontalGradient(), edgesReference = reference.horizontalGradient()
        var scores: [Double] = []
        for ty in 0..<rows {
            for tx in 0..<columns {
                let x0 = Int(inner.minX + inner.width * Double(tx) / Double(columns))
                let x1 = Int(inner.minX + inner.width * Double(tx + 1) / Double(columns))
                let y0 = Int(inner.minY + inner.height * Double(ty) / Double(rows))
                let y1 = Int(inner.minY + inner.height * Double(ty + 1) / Double(rows))
                guard edgesScene.deviation(x0..<x1, y0..<y1) >= minimumTexture else { continue }
                let near = coarseScene.bestCorrelation(with: coarseReference, x0 / k..<x1 / k, y0 / k..<y1 / k,
                                                        around: (0, 0), reach: reach)
                let fine = edgesScene.bestCorrelation(with: edgesReference, x0..<x1, y0..<y1,
                                                      around: (near.dx * k, near.dy * k), reach: fineReach)
                scores.append(fine.correlation)
            }
        }
        guard scores.count >= (fewestTiles ?? minimumTiles) else { return nil }
        scores.sort()
        return scores[scores.count / 2]
    }
}

extension AnalysisFrame {
    /// Half the difference between the right and the left neighbour of each sample, about mid-grey: the vertical
    /// edges (the outer columns are mid-grey).
    func horizontalGradient() -> AnalysisFrame {
        var out = [UInt8](repeating: 128, count: pixels.count)
        guard width >= 3 else { return AnalysisFrame(width: width, height: height, pixels: out) }
        pixels.withUnsafeBufferPointer { p in
            out.withUnsafeMutableBufferPointer { o in
                for y in 0..<height {
                    let row = y * width
                    for x in 1..<(width - 1) {
                        o[row + x] = UInt8(max(0, min(255, (Int(p[row + x + 1]) - Int(p[row + x - 1])) / 2 + 128)))
                    }
                }
            }
        }
        return AnalysisFrame(width: width, height: height, pixels: out)
    }

    /// The standard deviation of the samples in a window.
    func deviation(_ xs: Range<Int>, _ ys: Range<Int>) -> Double {
        guard !xs.isEmpty, !ys.isEmpty else { return 0 }
        var s = 0.0, s2 = 0.0
        for y in ys { for x in xs { let v = Double(pixels[y * width + x]); s += v; s2 += v * v } }
        let n = Double(xs.count * ys.count), m = s / n
        return max(0, s2 / n - m * m).squareRoot()
    }

    /// The window of this frame found in `other`: the shift, up to `reach` samples each way from `around`, with the
    /// highest normalised correlation (from −1 to 1; −1 when no shift keeps the window inside `other`).
    func bestCorrelation(with other: AnalysisFrame, _ xs: Range<Int>, _ ys: Range<Int>, around: (Int, Int), reach: Int)
        -> (correlation: Double, dx: Int, dy: Int)
    {
        guard !xs.isEmpty, !ys.isEmpty, width == other.width, height == other.height else { return (-1, 0, 0) }
        let n = Double(xs.count * ys.count)
        var sa = 0.0, saa = 0.0
        for y in ys { for x in xs { let v = Double(pixels[y * width + x]); sa += v; saa += v * v } }
        let ma = sa / n, va = max(1e-9, saa / n - ma * ma)
        var best = (correlation: -1.0, dx: 0, dy: 0)
        pixels.withUnsafeBufferPointer { a in
            other.pixels.withUnsafeBufferPointer { b in
                for dy in (around.1 - reach)...(around.1 + reach) {
                    guard ys.lowerBound + dy >= 0, ys.upperBound + dy <= height else { continue }
                    for dx in (around.0 - reach)...(around.0 + reach) {
                        guard xs.lowerBound + dx >= 0, xs.upperBound + dx <= width else { continue }
                        var sb = 0.0, sbb = 0.0, sab = 0.0
                        for y in ys {
                            let ra = y * width, rb = (y + dy) * width + dx
                            for x in xs {
                                let va = Double(a[ra + x]), vb = Double(b[rb + x])
                                sb += vb; sbb += vb * vb; sab += va * vb
                            }
                        }
                        let mb = sb / n, vb = max(1e-9, sbb / n - mb * mb)
                        let c = (sab / n - ma * mb) / (va * vb).squareRoot()
                        if c > best.correlation { best = (c, dx, dy) }
                    }
                }
            }
        }
        return best
    }
}
