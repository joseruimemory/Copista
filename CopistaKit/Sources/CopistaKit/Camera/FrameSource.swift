import CoreGraphics
import CoreVideo
import Foundation

/// One frame of live video. The pixel buffer is 32BGRA.
public struct VideoFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    /// Seconds on a monotonic clock.
    public let time: Double

    public init(pixelBuffer: CVPixelBuffer, time: Double) {
        self.pixelBuffer = pixelBuffer
        self.time = time
    }
}

public typealias FrameHandler = @Sendable (VideoFrame) -> Void

/// Anything that produces live frames: a camera, or a folder of pictures played back for tests and demos.
public protocol FrameSource: AnyObject, Sendable {
    /// A name to show to the user.
    var displayName: String { get }
    /// Starts delivering frames to `handler` on a background queue. Throws if the source cannot start.
    func start(_ handler: @escaping FrameHandler) async throws
    /// Stops delivering frames and releases the device.
    func stop()
    /// Called (on any queue) if the source stops by itself, for example when the camera is unplugged, with the
    /// reason as an error, so that an application can say it in its own words and language.
    var onInterruption: (@Sendable (Error) -> Void)? { get set }
}
