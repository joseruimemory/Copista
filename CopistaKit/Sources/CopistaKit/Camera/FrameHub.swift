import CoreGraphics
import CoreVideo
import Foundation
import os

public enum StillError: Error, LocalizedError {
    case timedOut
    case sourceStopped
    case busy
    case unsupportedPixelFormat

    public var errorDescription: String? {
        switch self {
        case .timedOut: return "The camera did not deliver a picture in time."
        case .sourceStopped: return "The camera stopped."
        case .busy: return "A picture is already being taken."
        case .unsupportedPixelFormat: return "The camera delivers an unsupported pixel format."
        }
    }
}

/// What the live view shows about the stream.
public struct LiveStatus: Equatable, Sendable {
    public var state: AutoCaptureState = .idle
    public var movingFraction = 0.0
    public var frameWidth = 0
    public var frameHeight = 0
    public var framesPerSecond = 0.0
    /// Where the paper and the gutter are in the live picture, as fractions of its width and height (refreshed
    /// about twice a second), so that the live view can show what will be cut.
    public var layout: PageLayout?

    public init() {}
}

/// Receives the frames of a `FrameSource` and does three things with them: hands them to the live view, watches
/// for the moment to take a picture automatically, and delivers full-resolution stills on request.
public final class FrameHub: @unchecked Sendable {
    /// Called for every frame, on the video queue.
    public var onPreviewFrame: (@Sendable (CVPixelBuffer) -> Void)?
    /// Called a few times per second with the state of the stream, on the video queue.
    public var onStatus: (@Sendable (LiveStatus) -> Void)?
    /// Called when the automatic capture decides it is time, on the video queue.
    public var onAutoTrigger: (@Sendable () -> Void)?

    private let lock = NSLock()
    private var detector = AutoCaptureDetector()
    private var autoEnabled = false
    private var pending: PendingStill?
    private var lastTime = 0.0
    private var frameCount = 0
    private var rateWindowStart = 0.0
    private var rate = 0.0
    private var lastStatusTime = 0.0
    private var lastLayoutTime = -1.0
    private var lastLayout: PageLayout?
    /// Whether the last live picture measured was the empty mat: Auto takes no picture of it.
    private var lastEmptyMat = false
    private var paper: PaperLight?
    private var lastMeterTime = -1.0
    /// Whether something moved since the last measurement of the paper (the tone's own changes do not count).
    private var movedSinceMeter = false
    /// The last tone change, and the analysis frame before it: for the log of how its frames change.
    private var lastToneChange = -Double.infinity
    private var beforeToneChange: AnalysisFrame?
    static let log = Logger(subsystem: "com.duodsgn.Copista", category: "frame-hub")

    private final class PendingStill: @unchecked Sendable {
        let framesWanted: Int
        let continuation: CheckedContinuation<PixelImage, Error>
        var sums: [UInt16] = []
        var first: PixelImage?
        var collected = 0
        var width = 0
        var height = 0

        init(framesWanted: Int, continuation: CheckedContinuation<PixelImage, Error>) {
            self.framesWanted = framesWanted
            self.continuation = continuation
        }
    }

    public init() {}

    /// Sets the scanner's tone from the light on the paper, when the application gives it one (a UVC scanner through
    /// the camera); nil leaves the scanner as it is. Giving the scanner its own values back is the application's
    /// (`PaperLight.restore()`).
    public var paperLight: PaperLight? {
        get { lock.withLock { paper } }
        set { lock.withLock { paper = newValue } }
    }

    public var autoCaptureEnabled: Bool {
        get { lock.withLock { autoEnabled } }
        set {
            lock.withLock {
                if newValue && !autoEnabled {
                    detector.arm()
                    Self.log.info("auto: on, the page in place will be photographed once it is still")
                }
                autoEnabled = newValue
            }
        }
    }

    public var autoCaptureConfig: AutoCaptureConfig {
        get { lock.withLock { detector.config } }
        set { lock.withLock { detector.config = newValue } }
    }

    /// Forgets the motion history (call when the source changes).
    public func reset() {
        let waiting: PendingStill? = lock.withLock {
            detector.reset()
            lastEmptyMat = false
            movedSinceMeter = false
            beforeToneChange = nil
            frameCount = 0
            rate = 0
            let p = pending
            pending = nil
            return p
        }
        waiting?.continuation.resume(throwing: StillError.sourceStopped)
    }

    /// The handler to give to `FrameSource.start`.
    public func ingest(_ frame: VideoFrame) {
        onPreviewFrame?(frame.pixelBuffer)

        let width = CVPixelBufferGetWidth(frame.pixelBuffer), height = CVPixelBufferGetHeight(frame.pixelBuffer)
        var decision: AutoCaptureDecision?
        var finished: (PendingStill, Result<PixelImage, Error>)?
        var status: LiveStatus?

        let analysis = FrameSampler.sample(frame.pixelBuffer)
        // The live outline of the paper, on the small analysis picture (cheap), about twice a second.
        var freshLayout: PageLayout??
        var freshEmptyMat: Bool?
        if let analysis, frame.time - lastLayoutTime >= 0.5 {
            lastLayoutTime = frame.time
            let gray = GrayImage(width: analysis.width, height: analysis.height, data: analysis.pixels)
            // The empty mat first: on it the lamp's light can pass for paper, and nothing is outlined or measured.
            if PageLayoutDetector.showsEmptyMat(inGray: gray) {
                freshLayout = .some(nil)
                freshEmptyMat = true
            } else if let found = PageLayoutDetector.detect(inGray: gray, expectGutter: true) {
                let fw = Double(analysis.width), fh = Double(analysis.height)
                let p = found.paper
                freshLayout = .some(PageLayout(
                    paper: CGRect(x: p.minX / fw, y: p.minY / fh, width: p.width / fw, height: p.height / fh),
                    gutterX: found.gutterX.map { ($0 + 0.5) / fw }, tiltDegrees: found.tiltDegrees,
                    outline: found.outline?.scaled(x: 1 / fw, y: 1 / fh)))
                freshEmptyMat = false
            } else {
                freshLayout = .some(nil)
                freshEmptyMat = false
            }
        }
        lock.lock()
        if let freshLayout { lastLayout = Self.steadied(freshLayout, keeping: lastLayout) }
        if let freshEmptyMat { lastEmptyMat = freshEmptyMat }
        // For `log stream --level debug`: how the frames after a tone change differ from the one before it and from
        // the previous frame, which is what `AutoCaptureConfig.toneChangeSeconds` must cover.
        if let analysis, let before = beforeToneChange, frame.time - lastToneChange < 2 {
            let threshold = detector.config.pixelThreshold
            let fromBefore = analysis.fractionChanged(from: before, threshold: threshold)
            let fromPrevious = detector.latestFrame.map { analysis.fractionChanged(from: $0, threshold: threshold) } ?? 0
            let delay = frame.time - lastToneChange
            Self.log.debug("""
                tone change +\(delay, format: .fixed(precision: 2)) s: \(fromBefore * 100, format: .fixed(precision: 2)) % \
                changed from before it, \(fromPrevious * 100, format: .fixed(precision: 2)) % from the previous frame
                """)
        }
        if let analysis {
            // At the moment of deciding, what the hub knows of the page: where the paper is, and the frame sampled
            // finely for «Only new pages» (a pass over the whole picture, so only then).
            let pixelBuffer = frame.pixelBuffer
            let scene = StillScene(paper: lastLayout?.paper, emptyMat: lastEmptyMat, emptyMatNow: {
                // On this very frame: the last measurement may be from before the book was laid down or lifted away.
                PageLayoutDetector.showsEmptyMat(inGray: GrayImage(width: analysis.width, height: analysis.height,
                                                                   data: analysis.pixels))
            }, detail: {
                FrameSampler.sample(pixelBuffer, targetWidth: PageMatch.detailWidth)
            })
            decision = detector.ingest(analysis, at: frame.time, scene: scene)
        }
        if (decision?.movingFraction ?? 0) > detector.config.stillFraction { movedSinceMeter = true }

        // Frame rate over a sliding one-second window.
        if frameCount == 0 { rateWindowStart = frame.time }
        frameCount += 1
        if frame.time - rateWindowStart >= 1 {
            rate = Double(frameCount) / (frame.time - rateWindowStart)
            frameCount = 0
        }
        lastTime = frame.time

        if let request = pending {
            switch accumulate(frame.pixelBuffer, into: request) {
            case .some(let result):
                pending = nil
                detector.noteCaptured(at: frame.time,
                                      detail: FrameSampler.sample(frame.pixelBuffer, targetWidth: PageMatch.detailWidth))
                finished = (request, result)
            case .none:
                break
            }
        }
        if frame.time - lastStatusTime >= 0.1 || decision?.shouldCapture == true {
            lastStatusTime = frame.time
            var s = LiveStatus()
            s.state = decision?.state ?? .idle
            s.movingFraction = decision?.movingFraction ?? 0
            s.frameWidth = width
            s.frameHeight = height
            s.framesPerSecond = rate
            s.layout = lastLayout
            status = s
        }
        let trigger = autoEnabled && pending == nil && finished == nil && decision?.shouldCapture == true
        if autoEnabled, let decision, decision.shouldCapture || decision.sameAsLastCapture || decision.emptyMat {
            let what = decision.shouldCapture ? (trigger ? "a picture" : "busy, no picture")
                : decision.emptyMat ? "the empty mat, no picture" : "the page already photographed, no picture"
            Self.log.info("auto: still for \(self.detector.config.stillSeconds) s, \(what, privacy: .public)")
        }
        // The light on the paper, four times a second: something moved since the last time (a new page, perhaps), or
        // still and measured; while a picture is being taken, not measured (held).
        var meter: (PaperLight, PageLayout?, moving: Bool, busy: Bool)?
        if let paper, frame.time - lastMeterTime >= 0.25 {
            lastMeterTime = frame.time
            meter = (paper, lastLayout, movedSinceMeter, pending != nil || trigger)
            movedSinceMeter = false
        }
        lock.unlock()

        if let (paper, layout, moving, busy) = meter {
            let measurement = moving || busy ? nil : layout.flatMap { PaperMeter.measure(frame.pixelBuffer, corners: $0.corners) }
            if paper.observe(measurement, moving: moving, at: frame.time) {
                // The frames of the next moment show the new tone, not motion.
                lock.withLock {
                    detector.noteToneChange(at: frame.time)
                    lastToneChange = frame.time
                    beforeToneChange = detector.latestFrame
                }
            }
        }

        if let status { onStatus?(status) }
        if let (request, result) = finished { request.continuation.resume(with: result) }
        if trigger { onAutoTrigger?() }
    }

    /// The live outline to show: the one shown already, with its tilt, while every corner of the new one is within
    /// `steadyReach` of it, so that it moves when the paper moves and not with the noise of the measurement; the fold
    /// alone is taken from the new one when it has moved by more than that (on a cover, where there is no fold, the
    /// one found wanders). Measured on a light cover in the lamp's light on the mat (60 consecutive frames, nothing
    /// moving): the outline found on each analysis picture, about 320 wide, turned by 0.1° to 1.0° and its corners
    /// moved by up to 24 pixels of the 5104-wide picture, so that it trembled in the live view and «Tilted» came and
    /// went; the cut, measured on the photograph twice as finely, stayed within 0.2°. A page turned or a book moved by
    /// more than that is followed at once.
    static func steadied(_ fresh: PageLayout?, keeping shown: PageLayout?) -> PageLayout? {
        guard let fresh, let shown else { return fresh }
        let reach = steadyReach
        let near = zip(fresh.corners.points, shown.corners.points).allSatisfy {
            abs($0.x - $1.x) <= reach && abs($0.y - $1.y) <= reach
        }
        guard near else { return fresh }
        var kept = shown
        switch (fresh.gutterX, shown.gutterX) {
        case let (a?, b?) where abs(a - b) <= reach: break
        case (nil, nil): break
        default: kept.gutterX = fresh.gutterX
        }
        return kept
    }

    /// How far, as a fraction of the picture's width or height, the live outline may wander before it is redrawn:
    /// 0.8 %, about 40 pixels of a 5104-wide picture, under 3 samples of the analysis picture.
    static let steadyReach = 0.008

    /// Takes a full-resolution picture from the stream. With `frames` greater than one the frames are averaged,
    /// which lowers the noise of a still scene (use a power of two).
    public func captureStill(frames: Int = 1, timeout: Double = 8) async throws -> PixelImage {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PixelImage, Error>) in
            let request = PendingStill(framesWanted: max(1, frames), continuation: continuation)
            let accepted: Bool = lock.withLock {
                guard pending == nil else { return false }
                pending = request
                return true
            }
            guard accepted else {
                continuation.resume(throwing: StillError.busy)
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self else { return }
                let expired: Bool = self.lock.withLock {
                    guard self.pending === request else { return false }
                    self.pending = nil
                    return true
                }
                if expired { request.continuation.resume(throwing: StillError.timedOut) }
            }
        }
    }

    /// Adds a frame to the request. Returns a result when the request is complete (called with the lock held).
    private func accumulate(_ pixelBuffer: CVPixelBuffer, into request: PendingStill) -> Result<PixelImage, Error>? {
        guard let image = PixelImage(pixelBuffer: pixelBuffer) else {
            return .failure(StillError.unsupportedPixelFormat)
        }
        if request.framesWanted == 1 { return .success(image) }

        if request.collected == 0 {
            request.width = image.width
            request.height = image.height
            request.sums = [UInt16](repeating: 0, count: image.data.count)
            request.first = image
        } else if image.width != request.width || image.height != request.height {
            return .failure(StillError.sourceStopped)
        } else if let first = request.first {
            // If the scene moved since the first frame, start again from this one.
            let a = FrameSampler.sample(first), b = FrameSampler.sample(image)
            if b.fractionChanged(from: a, threshold: detector.config.pixelThreshold) > detector.config.stillFraction {
                request.collected = 0
                request.sums = [UInt16](repeating: 0, count: image.data.count)
                request.first = image
            }
        }
        image.data.withUnsafeBufferPointer { src in
            request.sums.withUnsafeMutableBufferPointer { dst in
                for i in 0..<src.count { dst[i] &+= UInt16(src[i]) }
            }
        }
        request.collected += 1
        guard request.collected >= request.framesWanted else { return nil }

        let n = UInt16(request.collected), half = n / 2
        var out = [UInt8](repeating: 0, count: request.sums.count)
        request.sums.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for i in 0..<src.count { dst[i] = UInt8((src[i] &+ half) / n) }
            }
        }
        return .success(PixelImage(width: request.width, height: request.height, data: out))
    }
}
