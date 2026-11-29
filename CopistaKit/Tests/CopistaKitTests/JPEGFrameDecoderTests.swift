import CoreVideo
import XCTest
@testable import CopistaKit

final class JPEGFrameDecoderTests: XCTestCase {
    /// A frame of a motion-JPEG preview arrives as JPEG data; it must come out as a 32BGRA buffer of the same size and
    /// picture, which the live view and the motion detector take as they take the camera's.
    func testDecodesJPEGIntoBGRABuffer() throws {
        var image = TestImages.gray(width: 320, height: 240, value: 30)
        TestImages.fill(&image, CGRect(x: 80, y: 60, width: 160, height: 120), value: 220)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("copista-frame-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        try ImageFiles.write(image, to: file, format: .jpeg(quality: 0.95))
        let data = try Data(contentsOf: file)

        let decoder = JPEGFrameDecoder()
        let buffer = try XCTUnwrap(decoder.decode(data))
        XCTAssertEqual(CVPixelBufferGetPixelFormatType(buffer), kCVPixelFormatType_32BGRA)
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), 320)
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), 240)
        XCTAssertNotNil(CVPixelBufferGetIOSurface(buffer), "the preview layer shows the IOSurface directly")

        let pixels = try XCTUnwrap(PixelImage(pixelBuffer: buffer))
        func gray(_ x: Int, _ y: Int) -> Int { Int(pixels.data[(y * pixels.width + x) * 4 + 1]) }
        XCTAssertEqual(gray(160, 120), 220, accuracy: 6)
        XCTAssertEqual(gray(10, 10), 30, accuracy: 6)

        // A second frame of the same size reuses the pool; garbage is refused rather than crashing.
        XCTAssertNotNil(decoder.decode(data))
        XCTAssertNil(decoder.decode(Data([0xFF, 0xD8, 0x00, 0x01])))
    }
}
