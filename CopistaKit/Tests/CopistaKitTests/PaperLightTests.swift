import CoreGraphics
import XCTest
@testable import CopistaKit

/// The light measured on the paper, not on the black mat: the scanner's descriptors, the meter, and the controller
/// driving a simulated scanner frame by frame.
final class PaperLightTests: XCTestCase {

    // MARK: The scanner's controls

    /// A UVC camera's configuration descriptor, written by hand after the USB Video Class 1.1 layout: the camera
    /// terminal (10) has the auto-exposure mode, the processing unit (3) has the gamma, a vendor's extension unit (2)
    /// is passed over, and a VideoStreaming descriptor of the same subtype as a processing unit is not taken for one.
    static let configuration: [UInt8] = {
        let interfaceAssociation: [UInt8] = [8, 0x0B, 0, 2, 0x0E, 0x03, 0, 0]
        let videoControl: [UInt8] = [9, 0x04, 0, 0, 1, 0x0E, 0x01, 0, 0]
        let header: [UInt8] = [13, 0x24, 0x01, 0x00, 0x01, 0x4D, 0x00, 0x00, 0x6C, 0xDC, 0x02, 1, 1]
        // VC_INPUT_TERMINAL, ITT_CAMERA (0x0201), bControlSize 3, bmControls 0x000a0a.
        let camera: [UInt8] = [18, 0x24, 0x02, 10, 0x01, 0x02, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0x0A, 0x0A, 0x00]
        // VC_EXTENSION_UNIT 2, a made-up GUID, eight controls of its own.
        let extensionUnit: [UInt8] = [29, 0x24, 0x06, 2] + [UInt8](repeating: 0x11, count: 16)
            + [8, 1, 10, 4, 0xFF, 0x07, 0, 0, 0]
        // VC_PROCESSING_UNIT 3, from the camera terminal, bControlSize 2, bmControls 0x063f.
        let processing: [UInt8] = [11, 0x24, 0x05, 3, 10, 0, 0, 2, 0x3F, 0x06, 0]
        let output: [UInt8] = [9, 0x24, 0x03, 4, 0x01, 0x01, 0, 3, 0]
        let interrupt: [UInt8] = [7, 0x05, 0x81, 0x03, 0x10, 0x00, 0x08]
        let videoStreaming: [UInt8] = [9, 0x04, 1, 0, 0, 0x0E, 0x02, 0, 0]
        // VS_FRAME_UNCOMPRESSED has the subtype of a processing unit (5): outside the VideoControl interface it is not one.
        let frame: [UInt8] = [11, 0x24, 0x05, 9, 10, 0, 0, 2, 0xFF, 0xFF, 0]
        let body = interfaceAssociation + videoControl + header + camera + extensionUnit + processing + output
            + interrupt + videoStreaming + frame
        let total = UInt16(9 + body.count)
        return [9, 0x02, UInt8(total & 0xFF), UInt8(total >> 8), 2, 1, 0, 0x80, 250] + body
    }()

    func testDescriptorsGiveTheStandardUnits() throws {
        let d = try XCTUnwrap(UVCDescriptors.parse(configuration: Self.configuration))
        XCTAssertEqual(d.interface, 0)
        XCTAssertEqual(d.cameraTerminal, 10)
        XCTAssertEqual(d.processingUnit, 3)
        XCTAssertEqual(d.cameraControls, 0x0a0a)
        XCTAssertEqual(d.processingControls, 0x063f)
        for control in UVCControl.allCases { XCTAssertTrue(d.supports(control), "\(control)") }
        XCTAssertNil(UVCDescriptors.parse(configuration: [9, 2, 9, 0, 1, 1, 0, 0x80, 50]), "no video interface")
    }

    func testCameraLocationFromItsUniqueID() throws {
        let found = try XCTUnwrap(UVCCamera.location(ofCamera: "0x1410000012345678"))
        XCTAssertEqual(found.locationID, 0x1410_0000)
        XCTAssertEqual(found.vendor, 0x1234)
        XCTAssertEqual(found.product, 0x5678)
        XCTAssertNil(UVCCamera.location(ofCamera: "C3F0E1A2-0000-4000-8000-000000000000"), "a Continuity camera")
    }

    /// The scanner Copista starts by itself: a USB camera that is really on the Mac's USB and not Apple's. Not the
    /// Mac's own camera, a display's (Apple's vendor ID, 05ac), an iPhone through Continuity Camera or a virtual camera.
    func testWhichCamerasCanBeTheScanner() {
        func camera(_ id: String, external: Bool = true, onUSB: Bool = true) -> CameraInfo {
            CameraInfo(id: id, name: "Camera", isExternal: external, maxWidth: 1920, maxHeight: 1080, frameRateAtMax: 30,
                       isOnUSB: onUSB)
        }
        XCTAssertTrue(camera("0x1410000012345678").canBeScanner, "a USB document camera")
        XCTAssertFalse(camera("0x0110000005ac1112").canBeScanner, "a display's camera, Apple's")
        XCTAssertFalse(camera("C3F0E1A2-0000-4000-8000-000000000000", external: false, onUSB: false).canBeScanner,
                       "an iPhone (Continuity Camera)")
        XCTAssertFalse(camera("7626645E-4425-469E-9D8B-97E0FA59AC75", onUSB: false).canBeScanner, "a virtual camera")
        XCTAssertFalse(camera("0x1410000012345678", onUSB: false).canBeScanner,
                       "a virtual camera with an ID of a USB camera's shape")
        XCTAssertFalse(camera("0x1410000012345678", external: false).canBeScanner, "a built-in camera")
        // Nothing is connected at a made-up location.
        XCTAssertFalse(UVCCamera.isConnected(locationID: 0x7F7F_7F7F, vendor: 0x1234, product: 0x5678))
    }

    // MARK: The meter

    /// On the paper only: the mat around it, however much of the frame it is, does not count.
    func testMeterReadsThePaperNotTheMat() throws {
        let scene = Scene()
        let frame = scene.frame(.init(gamma: 8, contrast: 11))
        let layout = try XCTUnwrap(scene.liveLayout(frame))
        let m = try XCTUnwrap(PaperMeter.measure(frame, corners: layout.corners))
        XCTAssertEqual(m.median, 217, accuracy: 3, "the cover, as the scanner leaves it")
        XCTAssertGreaterThanOrEqual(m.p99, 250, "its white label burnt out")
        XCTAssertGreaterThan(m.samples, 5000)
        // The whole frame, as the scanner meters it, is mostly mat.
        let whole = try XCTUnwrap(PaperMeter.measure(frame, corners: Quad(rect: CGRect(x: 0, y: 0, width: 1, height: 1))))
        XCTAssertLessThan(whole.median, 40)
    }

    // MARK: The controller, on a simulated scanner

    /// From the scanner's own picture (a light cover at median 217, its label burnt out), the brightest parts come
    /// under 245 with less contrast, in a few steps, and then it holds; the gamma stays the scanner's own.
    func testLightCoverComesUnderTheCeilingAndHolds() throws {
        let run = try Scene().run(seconds: 20)
        let last = try XCTUnwrap(run.measurements.last)
        XCTAssertLessThanOrEqual(last.p99, 245)
        XCTAssertLessThan(run.controller.setting.contrast, 11, "less contrast for the label")
        XCTAssertEqual(run.controller.setting.gamma, 8, "the gamma is the scanner's own")
        XCTAssertLessThanOrEqual(run.changes.count, 4, "a few steps")
        XCTAssertLessThan(try XCTUnwrap(run.changes.last?.time), 3, "settled within seconds")
        XCTAssertTrue(run.controller.holding)
    }

    /// A dark page is left as the scanner makes it: brightening it would take a gamma above the scanner's own, which
    /// lifts the black mat where the lamp lights it, and the outline of the paper with it.
    func testDarkPageIsLeftAsTheScannerMakesIt() throws {
        var scene = Scene()
        scene.paper = 0.2
        scene.light = 0.22
        scene.label = 0.25
        let run = try scene.run(seconds: 30)
        XCTAssertEqual(run.controller.setting, .init(gamma: 8, contrast: 11))
        XCTAssertTrue(run.changes.isEmpty)
    }

    /// When less contrast does not bring the brightest parts down (burnt out in the sensor), it stops 4 steps below the
    /// scanner's own, so the page is not left flat.
    func testContrastStopsFourStepsDown() {
        var c = PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15, contrastRange: 0...15)
        var t = 0.0
        for _ in 0..<200 {
            _ = c.update(PaperMeasurement(median: 200, p99: 255, samples: 9000), moving: false, at: t)
            t += 0.25
        }
        XCTAssertEqual(c.setting.contrast, 7)
    }

    /// Well under the ceiling again on another page, the scanner's contrast comes back; on the same page it holds.
    func testContrastComesBackWhenTheBrightestPartsAreWellUnder() throws {
        var c = PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15, contrastRange: 0...15)
        var t = 0.0
        for _ in 0..<12 { _ = c.update(PaperMeasurement(median: 200, p99: 252, samples: 9000), moving: false, at: t); t += 0.25 }
        XCTAssertLessThan(c.setting.contrast, 11)
        // The same page, darker for a moment (a shadow): held, it is not a new page.
        for _ in 0..<40 { _ = c.update(PaperMeasurement(median: 200, p99: 215, samples: 9000), moving: false, at: t); t += 0.25 }
        XCTAssertLessThan(c.setting.contrast, 11)
        // A page turned.
        for _ in 0..<4 { _ = c.update(nil, moving: true, at: t); t += 0.25 }
        for _ in 0..<200 { _ = c.update(PaperMeasurement(median: 200, p99: 215, samples: 9000), moving: false, at: t); t += 0.25 }
        XCTAssertEqual(c.setting.contrast, 11)
    }

    /// While hands move nothing changes, nor for a moment after; with no paper the last values are held.
    func testHoldsDuringMotionAndWithoutPaper() {
        var c = PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15, contrastRange: 0...15)
        let bright = PaperMeasurement(median: 230, p99: 255, samples: 9000)
        var t = 0.0
        for _ in 0..<20 { XCTAssertNil(c.update(bright, moving: true, at: t)); t += 0.25 }
        XCTAssertNil(c.update(bright, moving: false, at: t), "still too soon after the motion")
        t += 0.5
        XCTAssertNotNil(c.update(bright, moving: false, at: t), "then it adjusts")
        let held = c.setting
        for _ in 0..<40 { t += 0.25; XCTAssertNil(c.update(nil, moving: false, at: t), "no paper: held") }
        XCTAssertEqual(c.setting, held)
        XCTAssertNil(c.update(PaperMeasurement(median: 230, p99: 255, samples: 20), moving: false, at: t + 1),
                     "too little paper to trust")
    }

    /// Settled, small changes of the light (noise, a shadow) do not make it hunt.
    func testNoHuntingWithinTheDeadBand() {
        var c = PaperLightController(start: .init(gamma: 8, contrast: 9), gammaRange: 0...15, contrastRange: 0...15)
        var t = 0.0
        var changes = 0
        for k in 0..<400 {
            let median = 200 + 2.5 * sin(Double(k) / 5)
            if c.update(PaperMeasurement(median: median, p99: 238, samples: 9000), moving: false, at: t) != nil { changes += 1 }
            t += 0.25
        }
        XCTAssertEqual(changes, 0)
    }

    // MARK: Once per page, then it holds (the live picture must not keep getting lighter and darker)

    /// The cover as the scanner showed it live: 99th percentile 252 at contrast 11, 248 at 10, 233 to
    /// 235 at 9, with the noise of the measurement. The first version went 9 → 10 → 9 every 15 s or so; now two steps
    /// down, and nothing more in two minutes.
    func testTheCartilhaCoverSettlesOnceAndNeverHunts() {
        var c = PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15, contrastRange: 0...15)
        let p99: [Int: Double] = [11: 252, 10: 248, 9: 234, 8: 226, 7: 218]
        var changes: [(Double, Int)] = []
        var t = 0.0
        for k in 0..<480 {
            let noise = Double((k * 7919) % 5) - 2  // −2 to +2
            let m = PaperMeasurement(median: 193, p99: p99[c.setting.contrast]! + noise, samples: 18000)
            if let next = c.update(m, moving: false, at: t) { changes.append((t, next.contrast)) }
            t += 0.25
        }
        XCTAssertEqual(changes.map(\.1), [10, 9])
        XCTAssertLessThan(changes.last!.0, 2)
        XCTAssertTrue(c.holding)
    }

    /// A step up that overshoots the ceiling comes back down once, and then it holds: never up and down again.
    func testAnOvershootComesBackOnceAndHolds() {
        var c = PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15, contrastRange: 0...15)
        var t = 0.0
        // A light page first: contrast down to 9.
        let light: [Int: Double] = [11: 255, 10: 250, 9: 240]
        for _ in 0..<20 { _ = c.update(PaperMeasurement(median: 200, p99: light[c.setting.contrast] ?? 230, samples: 9000), moving: false, at: t); t += 0.25 }
        XCTAssertEqual(c.setting.contrast, 9)
        // Another page, where a step of contrast does 20 levels: 225 at 9, 248 at 10.
        for _ in 0..<4 { _ = c.update(nil, moving: true, at: t); t += 0.25 }
        let marginal: [Int: Double] = [11: 255, 10: 248, 9: 225, 8: 210]
        var changes: [Int] = []
        for _ in 0..<400 {
            let m = PaperMeasurement(median: 190, p99: marginal[c.setting.contrast]!, samples: 9000)
            if let next = c.update(m, moving: false, at: t) { changes.append(next.contrast) }
            t += 0.25
        }
        XCTAssertEqual(changes, [10, 9])
        XCTAssertTrue(c.holding)
    }

    /// At most `stepsPerPage` steps on one page, however far it is.
    func testAtMostAFewStepsAPage() {
        var config = PaperLightController.Config()
        config.contrastDrop = 8
        var c = PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15, contrastRange: 0...15,
                                     config: config)
        var t = 0.0
        var changes = 0
        for _ in 0..<200 {
            if c.update(PaperMeasurement(median: 200, p99: 255, samples: 9000), moving: false, at: t) != nil { changes += 1 }
            t += 0.25
        }
        XCTAssertEqual(changes, 4)
        XCTAssertEqual(c.setting.contrast, 7)
    }

    // MARK: The whole live chain, on a simulated scanner

    /// The frame hub with the light on the paper and the automatic capture, on a simulated scanner whose contrast shows
    /// in its frames 0.2 s after it is asked for: switched on over a light cover, the cover is photographed once its
    /// tone has settled; a page turned (hands over it, then still) is photographed too, its tone steps do not block
    /// it, and the tone never changes while a page lies still once settled.
    func testAutoCaptureFiresAfterThePageTurnDespiteTheToneSteps() throws {
        let scanner = SimulatedScanner(latency: 0.2)
        let light = try PaperLight(device: scanner)
        let hub = FrameHub()
        try chain(scanner, light, hub)
    }

    /// Why the frames after a tone change are not compared: without that, a step of contrast reads as motion.
    func testWithoutTheBlindMomentAToneStepIsMotion() throws {
        let scanner = SimulatedScanner(latency: 0.2)
        let light = try PaperLight(device: scanner)
        let hub = FrameHub()
        var config = hub.autoCaptureConfig
        config.toneChangeSeconds = 0
        hub.autoCaptureConfig = config
        hub.paperLight = light
        let moving = Triggers()
        hub.onStatus = { if $0.state == .moving, $0.movingFraction > 0 { moving.add(scanner.now) } }
        hub.autoCaptureEnabled = true
        var t = 100.0
        while t < 104 {
            scanner.now = t
            let image = Scene().frame(.init(gamma: 8, contrast: scanner.visibleContrast(at: t)))
            hub.ingest(VideoFrame(pixelBuffer: image.makePixelBuffer()!, time: t))
            light.flush()
            t += 0.1
        }
        XCTAssertFalse(scanner.changes.isEmpty)
        XCTAssertFalse(moving.times.isEmpty)
    }

    private func chain(_ scanner: SimulatedScanner, _ light: PaperLight, _ hub: FrameHub) throws {
        hub.paperLight = light
        let triggers = Triggers()
        hub.onAutoTrigger = { triggers.add(scanner.now) }
        let moving = Triggers()
        hub.onStatus = { if $0.state == .moving, $0.movingFraction > 0 { moving.add(scanner.now) } }
        hub.autoCaptureEnabled = true

        var pageA = Scene()
        pageA.label = 1.2
        var pageB = Scene()
        pageB.cover = CGRect(x: 230, y: 110, width: 280, height: 320)
        pageB.labelOrigin = CGPoint(x: 150, y: 200)
        pageB.label = 1.15

        let fps = 10.0
        var t = 100.0
        func feed(_ scene: Scene, seconds: Double, hand: ((Double) -> CGRect)? = nil) {
            let start = t
            while t < start + seconds {
                scanner.now = t
                var image = scene.frame(.init(gamma: 8, contrast: scanner.visibleContrast(at: t)))
                if let hand { TestImages.fill(&image, hand(t - start), value: 60) }
                hub.ingest(VideoFrame(pixelBuffer: image.makePixelBuffer()!, time: t))
                light.flush()
                t += 1 / fps
            }
        }
        feed(pageA, seconds: 6)
        let afterA = scanner.changes
        XCTAssertGreaterThanOrEqual(afterA.count, 2, "the label burnt out: the tone does change")
        XCTAssertEqual(moving.times, [], "the tone steps are not motion")
        XCTAssertEqual(triggers.times.count, 1, "the cover, photographed once")
        XCTAssertGreaterThan(triggers.times[0], try XCTUnwrap(afterA.last).time + 0.6 + 0.8 - 0.05,
                             "after its last tone step, and a still 0.8 s after it")
        XCTAssertLessThanOrEqual(afterA.count, 4)

        // Hands turn the page.
        feed(pageA, seconds: 1.2) { CGRect(x: 100 + 300 * $0, y: 150, width: 160, height: 200) }
        let turned = t
        feed(pageB, seconds: 8)
        XCTAssertEqual(triggers.times.count, 2, "the turned page, photographed")
        XCTAssertGreaterThan(triggers.times[1], turned)
        XCTAssertTrue(moving.times.allSatisfy { $0 < turned + 0.3 }, "motion only while the hands are there")
        XCTAssertLessThan(triggers.times[1], turned + 5)
        XCTAssertLessThanOrEqual(scanner.changes.count - afterA.count, 4)
        XCTAssertTrue(scanner.changes.allSatisfy { $0.time < 103 || ($0.time >= turned && $0.time < turned + 3) },
                      "the steps only just after a page appears; none while it lies still")
        light.restore()
        XCTAssertEqual(scanner.contrast, 11, "the scanner's own back")
    }
}

/// A simulated scanner over a light cover on the black mat, after what was measured on the development scanner: its
/// auto-exposure is fixed by the mat; its contrast (its own 11) stretches the tones about the middle grey after it,
/// and its gamma (its own 8) bends them, keeping black and white. The cover is mostly at a light of 0.70 (217 at the
/// scanner's own tone), with a lighter part (15 %) and a white label (5 %) burnt out.
private struct Scene {
    var paper = 0.70
    var light = 0.95
    var label = 1.2
    let mat = 0.003
    let size = (width: 640, height: 480)
    var cover = CGRect(x: 170, y: 90, width: 300, height: 300)
    /// Where the label is, from the cover's corner.
    var labelOrigin = CGPoint(x: 40, y: 40)

    func value(_ l: Double, _ s: PaperLightController.Setting) -> UInt8 {
        let u = 255 * pow(min(1.3, l), 1 / 2.2)
        let stretched = min(255, max(0, 128 + (u - 128) * (1 + 0.12 * Double(s.contrast - 11))))
        let v = 255 * pow(stretched / 255, pow(1.06, Double(8 - s.gamma)))
        return UInt8(min(255, max(0, v.rounded())))
    }

    func frame(_ s: PaperLightController.Setting) -> PixelImage {
        var image = TestImages.gray(width: size.width, height: size.height, value: value(mat, s))
        TestImages.fill(&image, cover, value: value(paper, s))
        // The lighter part, a band of 15 % of the cover, and the label, 5 %.
        TestImages.fill(&image, CGRect(x: cover.minX, y: cover.maxY - 45, width: cover.width, height: 45), value: value(light, s))
        TestImages.fill(&image, CGRect(x: cover.minX + labelOrigin.x, y: cover.minY + labelOrigin.y, width: 67, height: 67),
                        value: value(label, s))
        return image
    }

    /// The outline as the live view finds it (FrameHub: the analysis picture, in fractions).
    func liveLayout(_ frame: PixelImage) -> PageLayout? {
        let analysis = FrameSampler.sample(frame)
        let gray = GrayImage(width: analysis.width, height: analysis.height, data: analysis.pixels)
        guard let found = PageLayoutDetector.detect(inGray: gray, expectGutter: false) else { return nil }
        let fw = Double(analysis.width), fh = Double(analysis.height), p = found.paper
        return PageLayout(paper: CGRect(x: p.minX / fw, y: p.minY / fh, width: p.width / fw, height: p.height / fh))
    }

    struct Run {
        var controller: PaperLightController
        var measurements: [PaperMeasurement] = []
        var changes: [(time: Double, setting: PaperLightController.Setting)] = []
    }

    /// Four measurements a second, as FrameHub takes them, each on a frame made with the setting then applied.
    func run(seconds: Double) throws -> Run {
        var run = Run(controller: PaperLightController(start: .init(gamma: 8, contrast: 11), gammaRange: 0...15,
                                                       contrastRange: 0...15))
        var t = 0.0
        while t < seconds {
            let frame = frame(run.controller.setting)
            let layout = try XCTUnwrap(liveLayout(frame))
            let m = try XCTUnwrap(PaperMeter.measure(frame, corners: layout.corners))
            run.measurements.append(m)
            if let next = run.controller.update(m, moving: false, at: t) { run.changes.append((t, next)) }
            t += 0.25
        }
        return run
    }
}

/// The scanner's controls, simulated: its own contrast 11 and gamma 8 (0 to 15, as the development scanner),
/// auto-exposure on, and each change of contrast showing in the frames `latency` seconds after it is asked for (`now`,
/// set by the test).
private final class SimulatedScanner: ToneDevice, @unchecked Sendable {
    let latency: Double
    var now = 0.0
    private(set) var contrast = 11
    private(set) var gamma = 8
    private(set) var changes: [(time: Double, contrast: Int)] = []

    init(latency: Double) { self.latency = latency }

    /// The contrast the frames at this time show.
    func visibleContrast(at time: Double) -> Int {
        changes.last(where: { $0.time + latency <= time })?.contrast ?? 11
    }

    func supports(_ control: UVCControl) -> Bool { true }

    func get(_ control: UVCControl, _ request: UVCRequest) throws -> Int {
        switch (control, request) {
        case (.autoExposureMode, _): return 8
        case (_, .minimum): return 0
        case (_, .maximum): return 15
        case (.gamma, .defaultValue): return 8
        case (.gamma, _): return gamma
        case (_, .defaultValue): return 11
        default: return contrast
        }
    }

    func set(_ control: UVCControl, to value: Int) throws {
        switch control {
        case .gamma: gamma = value
        case .contrast:
            contrast = value
            changes.append((now, value))
        default: break
        }
    }
}

private final class Triggers: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var times: [Double] { lock.withLock { stored } }
    func add(_ time: Double) { lock.withLock { stored.append(time) } }
}
