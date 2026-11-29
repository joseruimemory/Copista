import AVFoundation
import CoreMedia
import Foundation

/// A camera as shown in the camera picker.
public struct CameraInfo: Identifiable, Hashable, Sendable {
    /// `AVCaptureDevice.uniqueID`.
    public let id: String
    public let name: String
    public let isExternal: Bool
    /// The largest picture the camera delivers as video.
    public let maxWidth: Int
    public let maxHeight: Int
    public let frameRateAtMax: Double
    /// A USB device is really connected where the camera's ID says (`UVCCamera.isConnected`), read when the cameras
    /// are listed.
    public var isOnUSB = false

    public var megapixels: Double { Double(maxWidth * maxHeight) / 1_000_000 }

    /// Whether this camera can be the scanner, which an application starts by itself: a USB Video Class camera that is
    /// really on the Mac's USB, and not Apple's. The Mac's own camera, a display's camera, an iPhone through Continuity
    /// Camera and virtual cameras are used only when they are chosen.
    public var canBeScanner: Bool {
        guard isExternal, isOnUSB, let usb = UVCCamera.location(ofCamera: id) else { return false }
        return usb.vendor != Self.appleVendorID
    }

    /// Apple's USB vendor ID, which its displays' cameras have.
    static let appleVendorID: UInt16 = 0x05ac
}

/// What went wrong with a camera. The descriptions are in English, for developers and the command-line tool; an
/// application with its own languages tells the cases apart and words them itself.
public enum CameraError: Error, LocalizedError {
    case notFound
    case notAuthorized
    /// AVFoundation refused the camera or one of its settings. The reason is AVFoundation's, already in the
    /// user's language.
    case cannotConfigure(String)
    /// The capture session would not take the camera or its video output, or did not start. The detail is for
    /// developers.
    case sessionFailed(String)
    /// The camera was unplugged while it was in use.
    case disconnected
    /// The capture session stopped with an error. The reason, when there is one, is AVFoundation's, already in the
    /// user's language.
    case interrupted(String?)
    /// A simulated scanner with no pictures to play.
    case noPictures

    public var errorDescription: String? {
        switch self {
        case .notFound: return "The camera was not found."
        case .notAuthorized: return "Copista is not allowed to use the camera."
        case .cannotConfigure(let why): return "The camera could not be configured: \(why)"
        case .sessionFailed(let why): return "The camera could not be started: \(why)"
        case .disconnected: return "The camera was disconnected."
        case .interrupted(let why?): return "The camera stopped: \(why)"
        case .interrupted(.none): return "The camera stopped."
        case .noPictures: return "There are no pictures to play."
        }
    }
}

public enum CameraAccess {
    public static var isAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .video) == .authorized }
    public static var isDenied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }
    public static func request() async -> Bool { await AVCaptureDevice.requestAccess(for: .video) }
}

/// Live video from a camera through AVFoundation, at the largest size the camera offers.
///
/// Overhead book scanners that follow the USB Video Class show up as ordinary cameras, so no vendor software is needed
/// for this.
public final class CameraFrameSource: NSObject, FrameSource, AVCaptureVideoDataOutputSampleBufferDelegate,
    @unchecked Sendable
{
    public let displayName: String
    public var onInterruption: (@Sendable (Error) -> Void)?

    private let device: AVCaptureDevice
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "copista.camera.session")
    private let videoQueue = DispatchQueue(label: "copista.camera.video", qos: .userInitiated)
    private var handler: FrameHandler?
    private var observers: [NSObjectProtocol] = []

    private static var discovery: AVCaptureDevice.DiscoverySession {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera, .continuityCamera],
            mediaType: .video, position: .unspecified)
    }

    /// The cameras connected now, external ones first.
    public static func cameras() -> [CameraInfo] {
        discovery.devices.map { device in
            let best = largestFormat(of: device)
            let usb = UVCCamera.location(ofCamera: device.uniqueID)
            return CameraInfo(
                id: device.uniqueID, name: device.localizedName, isExternal: device.deviceType == .external,
                maxWidth: best?.width ?? 0, maxHeight: best?.height ?? 0, frameRateAtMax: best?.frameRate ?? 0,
                isOnUSB: usb.map { UVCCamera.isConnected(locationID: $0.locationID, vendor: $0.vendor, product: $0.product) }
                    ?? false)
        }
        .sorted { ($0.isExternal ? 0 : 1, $0.name) < ($1.isExternal ? 0 : 1, $1.name) }
    }

    public init?(cameraID: String) {
        guard let device = Self.discovery.devices.first(where: { $0.uniqueID == cameraID }) else { return nil }
        self.device = device
        self.displayName = device.localizedName
        super.init()
    }

    private struct FormatChoice {
        let format: AVCaptureDevice.Format
        let width: Int
        let height: Int
        let frameRate: Double
    }

    /// The format with the most pixels; among equals, the one with the highest frame rate.
    private static func largestFormat(of device: AVCaptureDevice) -> FormatChoice? {
        var best: FormatChoice?
        for format in device.formats {
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            let rate = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
            let candidate = FormatChoice(format: format, width: Int(dimensions.width), height: Int(dimensions.height),
                                         frameRate: rate)
            guard let current = best else { best = candidate; continue }
            let a = candidate.width * candidate.height, b = current.width * current.height
            if a > b || (a == b && candidate.frameRate > current.frameRate) { best = candidate }
        }
        return best
    }

    public func start(_ handler: @escaping FrameHandler) async throws {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            _ = await CameraAccess.request()
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            sessionQueue.async {
                do {
                    try self.configureAndRun(handler)
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureAndRun(_ handler: @escaping FrameHandler) throws {
        guard CameraAccess.isAuthorized else { throw CameraError.notAuthorized }
        self.handler = handler

        let input: AVCaptureDeviceInput
        do { input = try AVCaptureDeviceInput(device: device) } catch {
            throw CameraError.cannotConfigure(error.localizedDescription)
        }
        session.beginConfiguration()
        guard session.canAddInput(input) else {
            session.commitConfiguration()
            throw CameraError.sessionFailed("cannot add the camera to the session")
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else {
            session.commitConfiguration()
            throw CameraError.sessionFailed("cannot add the video output to the session")
        }
        session.addOutput(output)
        session.commitConfiguration()

        // On macOS a session preset would override the format chosen here unless the device stays locked while
        // the session starts, so the lock is held across startRunning().
        do { try device.lockForConfiguration() } catch {
            throw CameraError.cannotConfigure(error.localizedDescription)
        }
        if let best = Self.largestFormat(of: device) {
            device.activeFormat = best.format
            if let range = best.format.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) {
                device.activeVideoMinFrameDuration = range.minFrameDuration
                device.activeVideoMaxFrameDuration = range.minFrameDuration
            }
        }
        session.startRunning()
        device.unlockForConfiguration()
        guard session.isRunning else { throw CameraError.sessionFailed("the session did not start") }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
            [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
            self?.onInterruption?(CameraError.interrupted(error?.localizedDescription))
        })
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) {
            [weak self] _ in
            self?.onInterruption?(CameraError.disconnected)
        })
    }

    public func stop() {
        sessionQueue.async {
            for observer in self.observers { NotificationCenter.default.removeObserver(observer) }
            self.observers.removeAll()
            if self.session.isRunning { self.session.stopRunning() }
            for input in self.session.inputs { self.session.removeInput(input) }
            for output in self.session.outputs { self.session.removeOutput(output) }
            self.handler = nil
        }
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                              from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
        handler?(VideoFrame(pixelBuffer: pixelBuffer, time: time.isFinite ? time : ProcessInfo.processInfo.systemUptime))
    }
}
