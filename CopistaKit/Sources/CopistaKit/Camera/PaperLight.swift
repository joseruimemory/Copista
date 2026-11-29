import CoreGraphics
import CoreVideo
import Foundation
import os

/// How bright the paper is in a frame: the median and the 99th percentile of its luminance.
public struct PaperMeasurement: Equatable, Sendable {
    public var median: Double
    public var p99: Double
    public var samples: Int

    public init(median: Double, p99: Double, samples: Int) {
        self.median = median
        self.p99 = p99
        self.samples = samples
    }
}

/// Measures the light on the paper only, never on the black mat around it.
///
/// The scanner's own auto-exposure meters the whole frame, which is mostly the mat (median 16), and burns out a light
/// cover: median 216, 4.8 % of its pixels at 250 or more. The paper is the outline the live layout finds; it is
/// measured inside that outline shrunk by 15 % towards its centre, so that its edges and the mat do not count, on a
/// grid of single pixels (not block means, which would hide the burnt-out ones), about 160 across.
public enum PaperMeter {
    /// `corners` are fractions of the picture's width and height, as in the live layout.
    public static func measure(_ pixelBuffer: CVPixelBuffer, corners: Quad) -> PaperMeasurement? {
        guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        return measure(base: base.assumingMemoryBound(to: UInt8.self), width: CVPixelBufferGetWidth(pixelBuffer),
                       height: CVPixelBufferGetHeight(pixelBuffer), rowBytes: CVPixelBufferGetBytesPerRow(pixelBuffer),
                       corners: corners)
    }

    public static func measure(_ image: PixelImage, corners: Quad) -> PaperMeasurement? {
        image.data.withUnsafeBufferPointer {
            measure(base: $0.baseAddress!, width: image.width, height: image.height, rowBytes: image.bytesPerRow,
                    corners: corners)
        }
    }

    static func measure(base: UnsafePointer<UInt8>, width: Int, height: Int, rowBytes: Int, corners: Quad) -> PaperMeasurement? {
        guard width > 0, height > 0 else { return nil }
        // In pixels, shrunk towards the centre.
        let points = corners.points.map { CGPoint(x: $0.x * Double(width), y: $0.y * Double(height)) }
        let cx = points.reduce(0) { $0 + $1.x } / 4, cy = points.reduce(0) { $0 + $1.y } / 4
        let q = points.map { CGPoint(x: cx + ($0.x - cx) * 0.85, y: cy + ($0.y - cy) * 0.85) }
        let minX = max(0, Int(q.map(\.x).min()!)), maxX = min(width - 1, Int(q.map(\.x).max()!))
        let minY = max(0, Int(q.map(\.y).min()!)), maxY = min(height - 1, Int(q.map(\.y).max()!))
        guard maxX > minX, maxY > minY else { return nil }
        let step = max(1, (maxX - minX) / 160)

        // Inside a convex outline: on the same side of its four edges.
        func inside(_ x: Double, _ y: Double) -> Bool {
            var sign = 0.0
            for k in 0..<4 {
                let a = q[k], b = q[(k + 1) % 4]
                let cross = (b.x - a.x) * (y - a.y) - (b.y - a.y) * (x - a.x)
                if cross != 0 {
                    if sign == 0 { sign = cross } else if (cross > 0) != (sign > 0) { return false }
                }
            }
            return true
        }

        var luma = [Int](repeating: 0, count: 256)
        var n = 0
        for y in stride(from: minY, through: maxY, by: step) {
            let row = base + y * rowBytes
            for x in stride(from: minX, through: maxX, by: step) where inside(Double(x), Double(y)) {
                let p = row + x * 4
                luma[(29 * Int(p[0]) + 150 * Int(p[1]) + 77 * Int(p[2])) >> 8] += 1
                n += 1
            }
        }
        guard n > 0 else { return nil }
        return PaperMeasurement(median: percentile(luma, 0.5, of: n), p99: percentile(luma, 0.99, of: n), samples: n)
    }

    private static func percentile(_ histogram: [Int], _ fraction: Double, of total: Int) -> Double {
        let wanted = Int((Double(total) * fraction).rounded(.up))
        var seen = 0
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen >= max(1, wanted) { return Double(value) }
        }
        return 255
    }
}

/// Decides the scanner's tone from the paper: pure logic, tested with synthetic frames and a simulated scanner.
///
/// Two of the scanner's standard controls, whole numbers, both brighter as they go up, act after its own auto-exposure
/// (measured on the development scanner, on a light cover): the contrast (0 to 15, its own 11) spreads the
/// paper's tones, and lowering it brings the brightest parts down from the burn (one step, 11 → 10: the 99th percentile
/// from 252 to 251; 10 → 9: 251 to 244; back up, 9 → 10, 233 to 248); the gamma (its own 8) moves the median and
/// hardly the brightest parts, and above its own it lifts the black mat where the lamp lights it, so that the paper's
/// outline takes in a part of the mat. Only the contrast is used: it keeps the 99th percentile under the ceiling (about
/// 245), and the median is left as it gets. The gamma stays the scanner's own.
///
/// **Once per page, then it holds** (otherwise the live view keeps growing lighter and darker). The first version
/// adjusted for ever: at contrast 9 the cover's 99th percentile was 233 to 235, just under the point at which it went
/// back up, so every 15 s or so it went up to 10 (248), down to 9, and again; and each change looked like motion to the
/// automatic capture, which never fired. Now:
/// - a page opens an adjustment: the first one when the controller starts, then each time something has moved and the
///   scene has been still for `stillSeconds` (a page turned, the book handled, a hand passing);
/// - within it, at most `stepsPerPage` steps of one, `settleSeconds` apart so that each is seen before the next;
/// - down when the 99th percentile passes the ceiling; up, towards the scanner's own, only when it is under the ceiling
///   by `riseMargin` (more than the largest step seen, so that it does not come straight back);
/// - one change of direction ends it: after going down it never goes up on the same page, and after a step up that
///   overshot it comes back down one and stops;
/// - in the band (nothing to do), it holds until the next page. With no paper found, or while a picture is being taken
///   (`measurement` nil), it holds and waits.
public struct PaperLightController: Sendable {
    public struct Config: Sendable {
        public var ceiling = 245.0
        /// How far under the ceiling the 99th percentile must be for a step back up (larger than the 15 levels the
        /// largest step was seen to do).
        public var riseMargin = 16.0
        /// The most steps on one page.
        public var stepsPerPage = 4
        /// How far the contrast may go below the scanner's own, so that the text keeps its black.
        public var contrastDrop = 4
        /// After a change, the time before the frames are trusted again.
        public var settleSeconds = 0.6
        /// After motion, the time the scene must be still before a page is measured.
        public var stillSeconds = 0.4
        public var minimumSamples = 400

        public init() {}
    }

    public struct Setting: Equatable, Sendable {
        public var gamma: Int
        public var contrast: Int

        public init(gamma: Int, contrast: Int) {
            self.gamma = gamma
            self.contrast = contrast
        }
    }

    public let config: Config
    public let gammaRange: ClosedRange<Int>
    public let contrastRange: ClosedRange<Int>
    /// The scanner's own contrast: the contrast goes back up to it, never above.
    public let restingContrast: Int
    /// The scanner's own gamma, which is kept.
    public let restingGamma: Int
    public private(set) var setting: Setting
    /// Whether this page's adjustment is over: it then holds until something moves.
    public private(set) var holding = false
    private var steps = 0
    private var direction = 0
    private var lastChange = -Double.infinity
    private var lastMotion = -Double.infinity

    public init(start: Setting, gammaRange: ClosedRange<Int>, contrastRange: ClosedRange<Int>, config: Config = Config()) {
        self.config = config
        self.gammaRange = gammaRange
        self.contrastRange = contrastRange
        restingContrast = min(max(start.contrast, contrastRange.lowerBound), contrastRange.upperBound)
        restingGamma = min(max(start.gamma, gammaRange.lowerBound), gammaRange.upperBound)
        setting = Setting(gamma: restingGamma, contrast: restingContrast)
    }

    private var lowestContrast: Int { max(contrastRange.lowerBound, restingContrast - config.contrastDrop) }

    /// The setting to apply now, or nil to hold. `moving`: something moved in front of the scanner (the application's
    /// own changes of tone do not count, see `FrameHub`); `measurement` nil: no paper found, or busy.
    public mutating func update(_ measurement: PaperMeasurement?, moving: Bool, at time: Double) -> Setting? {
        if moving {
            // A new page, perhaps: a new adjustment once the scene is still.
            lastMotion = time
            holding = false
            steps = 0
            direction = 0
            return nil
        }
        guard !holding, time - lastMotion >= config.stillSeconds, time - lastChange >= config.settleSeconds,
              let m = measurement, m.samples >= config.minimumSamples, m.median > 1 else { return nil }

        var want = 0
        if m.p99 > config.ceiling, setting.contrast > lowestContrast {
            want = -1
        } else if m.p99 < config.ceiling - config.riseMargin, setting.contrast < restingContrast {
            want = 1
        }
        // Nothing to do, out of steps, or back up after going down: this page is done.
        guard want != 0, steps < config.stepsPerPage, !(direction < 0 && want > 0) else {
            holding = true
            return nil
        }
        // Back down after a step up that overshot: the last step of this page.
        if direction > 0 && want < 0 { holding = true }
        direction = want
        steps += 1
        setting.contrast += want
        lastChange = time
        return setting
    }
}

/// The scanner's controls that the paper light uses: `UVCCamera`, or a simulated scanner in the tests.
protocol ToneDevice: AnyObject {
    func supports(_ control: UVCControl) -> Bool
    func get(_ control: UVCControl, _ request: UVCRequest) throws -> Int
    func set(_ control: UVCControl, to value: Int) throws
}

extension UVCCamera: ToneDevice {}

/// Sets a UVC scanner's tone from the light on the paper (`PaperLightController`), through a standard control of its
/// processing unit (`UVCCamera`: the contrast), with the scanner's own auto-exposure left on. `FrameHub` hands it a
/// measurement four times a second, and is told of each change, so that the automatic capture does not take the change
/// for motion.
///
/// The scanner's own auto-exposure cannot be replaced: in manual exposure the development scanner gives a black picture (see
/// `UVCControl`). So its auto-exposure stays, and the paper sets the tone after it. If the auto-exposure is found off
/// (left so by a session that did not end), it is switched back on, and a contrast or gamma left away from the
/// scanner's own is put back. When the camera stops or the app quits, the contrast and the gamma are given back. If a
/// request fails, it gives the scanner its own values back, says so in the log, and stops: the pictures go on as
/// before, with nothing shown to the user.
public final class PaperLight: @unchecked Sendable {
    public static let log = Logger(subsystem: "com.duodsgn.Copista", category: "paper-light")

    private let camera: ToneDevice
    private let queue = DispatchQueue(label: "copista.paper-light", qos: .userInitiated)
    private let lock = NSLock()
    private var controller: PaperLightController
    /// The scanner's own values, given back at the end.
    private let resting: PaperLightController.Setting
    /// What the scanner was last set to (on the queue).
    private var applied: PaperLightController.Setting
    private var changed = false
    private var ended = false
    private var lastReport = -Double.infinity

    /// Opens the controls of the USB camera at this location and reads its values. Throws when it is not a UVC camera
    /// with contrast and gamma controls.
    public convenience init(locationID: UInt32) throws {
        try self.init(device: UVCCamera(locationID: locationID))
        Self.log.info("paper light at 0x\(String(locationID, radix: 16), privacy: .public)")
    }

    init(device camera: ToneDevice, config: PaperLightController.Config = .init()) throws {
        guard camera.supports(.gamma) else { throw UVCError.unsupported(.gamma) }
        guard camera.supports(.contrast) else { throw UVCError.unsupported(.contrast) }
        if camera.supports(.autoExposureMode), try camera.get(.autoExposureMode, .current) == 1 {
            let own = try camera.get(.autoExposureMode, .defaultValue)
            if own != 1 {
                try camera.set(.autoExposureMode, to: own)
                Self.log.info("the scanner's auto-exposure was off; switched back on (mode \(own))")
            }
        }
        let current = PaperLightController.Setting(gamma: try camera.get(.gamma, .current),
                                                   contrast: try camera.get(.contrast, .current))
        let own = PaperLightController.Setting(gamma: try camera.get(.gamma, .defaultValue),
                                               contrast: try camera.get(.contrast, .defaultValue))
        let gammaRange = try camera.get(.gamma, .minimum)...max(camera.get(.gamma, .minimum), camera.get(.gamma, .maximum))
        let contrastRange = try camera.get(.contrast, .minimum)...max(camera.get(.contrast, .minimum), camera.get(.contrast, .maximum))
        // Found away from its own values: left so by a session that did not end. The scanner's own first.
        if current != own {
            try camera.set(.gamma, to: own.gamma)
            try camera.set(.contrast, to: own.contrast)
        }
        self.camera = camera
        resting = own
        applied = own
        controller = PaperLightController(start: own, gammaRange: gammaRange, contrastRange: contrastRange, config: config)
        Self.log.info("""
            paper light ready: gamma \(current.gamma), contrast \(current.contrast) \
            (the scanner's own \(own.gamma) and \(own.contrast))
            """)
    }

    /// The setting the controller has reached.
    public var setting: PaperLightController.Setting { lock.withLock { controller.setting } }

    /// A measurement of the paper (nil when no paper is found, or while a picture is being taken), and whether
    /// something is moving. Called on the video queue; the requests go to the scanner on a queue of their own. Returns
    /// whether the tone is being changed: the frames of the next moment show the change, not motion.
    @discardableResult
    public func observe(_ measurement: PaperMeasurement?, moving: Bool, at time: Double) -> Bool {
        let (next, held): (PaperLightController.Setting?, PaperLightController.Setting) = lock.withLock {
            guard !ended else { return (nil, controller.setting) }
            return (controller.update(measurement, moving: moving, at: time), controller.setting)
        }
        // What it sees, every two seconds, for `log stream --level debug` (not kept).
        if let measurement, time - lastReport >= 2 {
            lastReport = time
            Self.log.debug("""
                paper median \(measurement.median, format: .fixed(precision: 0)), p99 \(measurement.p99, format: .fixed(precision: 0)), \
                \(measurement.samples) samples, gamma \(held.gamma), contrast \(held.contrast)
                """)
        }
        guard let next else { return false }
        if let measurement {
            Self.log.info("""
                paper median \(measurement.median, format: .fixed(precision: 0)), p99 \(measurement.p99, format: .fixed(precision: 0)) \
                → gamma \(next.gamma), contrast \(next.contrast)
                """)
        }
        queue.async { self.apply(next) }
        return true
    }

    /// Waits for the requests under way (for the tests).
    func flush() { queue.sync {} }

    private func apply(_ setting: PaperLightController.Setting) {
        guard !lock.withLock({ ended }) else { return }
        do {
            changed = true
            if setting.gamma != applied.gamma { try camera.set(.gamma, to: setting.gamma) }
            if setting.contrast != applied.contrast { try camera.set(.contrast, to: setting.contrast) }
            applied = setting
        } catch {
            Self.log.error("paper light failed, back to the scanner's own: \(error.localizedDescription, privacy: .public)")
            lock.withLock { ended = true }
            giveBack()
        }
    }

    /// Gives the scanner its own contrast and gamma back, and stops. Waits for the requests under way.
    public func restore() {
        queue.sync {
            lock.withLock { ended = true }
            giveBack()
        }
    }

    /// On the queue.
    private func giveBack() {
        guard changed else { return }
        changed = false
        do {
            try camera.set(.gamma, to: resting.gamma)
            try camera.set(.contrast, to: resting.contrast)
            applied = resting
            Self.log.info("paper light ended: the scanner's own gamma and contrast are back (\(self.resting.gamma), \(self.resting.contrast))")
        } catch {
            Self.log.error("the scanner's own tone could not be given back: \(error.localizedDescription, privacy: .public)")
        }
    }
}
