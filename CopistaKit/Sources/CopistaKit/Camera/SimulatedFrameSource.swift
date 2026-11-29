import CoreVideo
import Foundation

/// Plays a list of pictures as if they were live video from a scanner: each picture is held still for a while and
/// then "turned" into the next one with a sweep across the frame.
///
/// It lets the whole application run without a scanner (tests, demos, and development on a machine that has none).
public final class SimulatedFrameSource: FrameSource, @unchecked Sendable {
    public struct Timing: Sendable {
        public var framesPerSecond = 10.0
        /// Seconds each picture stays still.
        public var holdSeconds = 3.0
        /// Seconds a page turn takes.
        public var turnSeconds = 1.0
        /// Start again from the first picture after the last one.
        public var loops = false

        public init() {}
    }

    public let displayName: String
    public var onInterruption: (@Sendable (Error) -> Void)?

    private let urls: [URL]
    private let timing: Timing
    private let queue = DispatchQueue(label: "copista.simulated.video", qos: .userInitiated)
    private var timer: DispatchSourceTimer?
    private var handler: FrameHandler?

    // Playback state (touched only on `queue`).
    private var index = 0
    private var current: PixelImage?
    private var currentBuffer: CVPixelBuffer?
    private var next: PixelImage?
    private var frameInPhase = 0
    private var turning = false

    public init(imageURLs: [URL], timing: Timing = Timing(), name: String = "Simulated scanner") {
        self.urls = imageURLs
        self.timing = timing
        self.displayName = name
    }

    /// The pictures in a folder (JPEG, PNG, TIFF, HEIC), sorted by name.
    public static func images(in folder: URL) -> [URL] {
        let allowed: Set<String> = ["jpg", "jpeg", "png", "tif", "tiff", "heic"]
        let contents = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return contents.filter { allowed.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public func start(_ handler: @escaping FrameHandler) async throws {
        guard !urls.isEmpty else { throw CameraError.noPictures }
        let first = try ImageFiles.loadPixels(urls[0])
        queue.sync {
            self.handler = handler
            self.index = 0
            self.current = first
            self.currentBuffer = first.makePixelBuffer()
            self.next = nil
            self.frameInPhase = 0
            self.turning = false
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / self.timing.framesPerSecond)
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
        }
    }

    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            handler = nil
            current = nil
            currentBuffer = nil
            next = nil
        }
    }

    private func tick() {
        guard let handler, let current else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let holdFrames = max(1, Int(timing.holdSeconds * timing.framesPerSecond))
        let turnFrames = max(2, Int(timing.turnSeconds * timing.framesPerSecond))

        if !turning {
            if let buffer = currentBuffer { handler(VideoFrame(pixelBuffer: buffer, time: now)) }
            frameInPhase += 1
            guard frameInPhase >= holdFrames else { return }
            // Time to turn the page, if there is another one.
            var nextIndex = index + 1
            if nextIndex >= urls.count {
                guard timing.loops, urls.count > 1 else { return }
                nextIndex = 0
            }
            guard let loaded = try? ImageFiles.loadPixels(urls[nextIndex]),
                  loaded.width == current.width, loaded.height == current.height
            else {
                // A picture of another size cannot be blended: jump to it.
                if let loaded = try? ImageFiles.loadPixels(urls[nextIndex]) {
                    self.current = loaded
                    self.currentBuffer = loaded.makePixelBuffer()
                    self.index = nextIndex
                    self.frameInPhase = 0
                }
                return
            }
            next = loaded
            index = nextIndex
            turning = true
            frameInPhase = 0
            return
        }

        guard let next else { return }
        frameInPhase += 1
        if frameInPhase >= turnFrames {
            self.current = next
            self.currentBuffer = next.makePixelBuffer()
            self.next = nil
            turning = false
            frameInPhase = 0
            if let buffer = currentBuffer { handler(VideoFrame(pixelBuffer: buffer, time: now)) }
            return
        }
        // The sweep: the new page comes in from the right, behind a bright band (the page in the air).
        let w = current.width, h = current.height
        let cut = w - Int(Double(w) * Double(frameInPhase) / Double(turnFrames))
        let band = max(8, w / 40)
        var mixed = current.data
        next.data.withUnsafeBytes { src in
            mixed.withUnsafeMutableBytes { dst in
                for y in 0..<h {
                    let row = y * w * 4
                    if cut < w {
                        memcpy(dst.baseAddress! + row + cut * 4, src.baseAddress! + row + cut * 4, (w - cut) * 4)
                    }
                    let b0 = max(0, cut - band)
                    if cut > b0 { memset(dst.baseAddress! + row + b0 * 4, 235, (cut - b0) * 4) }
                }
            }
        }
        if let buffer = PixelImage(width: w, height: h, data: mixed).makePixelBuffer() {
            handler(VideoFrame(pixelBuffer: buffer, time: now))
        }
    }
}
