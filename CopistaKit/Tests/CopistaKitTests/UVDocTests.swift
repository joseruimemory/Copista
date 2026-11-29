import CoreGraphics
import ImageIO
import XCTest
@testable import CopistaKit

/// Checks the converted model and the Swift image code against reference data computed with PyTorch
/// (see Fixtures/uvdoc/README.md).
final class UVDocTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/uvdoc")
        return try XCTUnwrap(url, "missing fixture \(name)")
    }

    /// Reads an 8-bit PNG straight from its bytes, without any colour matching.
    private func loadRaw(_ name: String) throws -> PixelImage {
        let url = try fixture(name)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.bitsPerComponent, 8)
        let data = try XCTUnwrap(image.dataProvider?.data) as Data
        let w = image.width, h = image.height, bpp = image.bitsPerPixel / 8, row = image.bytesPerRow
        let alphaFirst = [.first, .premultipliedFirst, .noneSkipFirst].contains(image.alphaInfo)
        var out = PixelImage(width: w, height: h)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let p = raw.bindMemory(to: UInt8.self)
            for y in 0..<h {
                for x in 0..<w {
                    let s = y * row + x * bpp + (alphaFirst ? 1 : 0)
                    let d = (y * w + x) * 4
                    // RGB in the file, BGR in PixelImage
                    out.data[d] = p[s + 2]; out.data[d + 1] = p[s + 1]; out.data[d + 2] = p[s]
                }
            }
        }
        return out
    }

    private func loadFloats(_ name: String) throws -> [Float] {
        let data = try Data(contentsOf: try fixture(name))
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    func testAreaResizeReproducesTheNetworkInput() throws {
        let page = try loadRaw("curved-page.png")
        let expected = try loadRaw("curved-input.png")
        let input = page.areaResized(width: UVDocModel.inputWidth, height: UVDocModel.inputHeight)
        XCTAssertEqual(input.width, expected.width)
        XCTAssertEqual(input.height, expected.height)
        var differing = 0, largest = 0
        for i in stride(from: 0, to: input.data.count, by: 4) {
            for c in 0..<3 {
                let d = abs(Int(input.data[i + c]) - Int(expected.data[i + c]))
                if d > 0 { differing += 1 }
                largest = max(largest, d)
            }
        }
        XCTAssertLessThanOrEqual(largest, 1)
        XCTAssertLessThan(Double(differing) / Double(input.width * input.height * 3), 0.001)
    }

    func testNetworkMatchesPyTorch() throws {
        try XCTSkipUnless(UVDocModel.isAvailable, "UVDoc model not built")
        let model = try UVDocModel(computeUnits: .cpuOnly)
        for name in ["mild", "curved"] {
            let input = try loadRaw("\(name)-input.png")
            let expected = try loadFloats("\(name)-grid2d.f32")
            let (grid, grid3D) = try model.predict(input: input)
            let got = grid.x + grid.y
            XCTAssertEqual(got.count, expected.count)
            let worst = zip(got, expected).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(worst, 1e-4, "\(name): grid2d differs by \(worst)")
            let expected3D = try loadFloats("\(name)-grid3d.f32")
            let worst3D = zip(grid3D, expected3D).map { abs($0 - $1) }.max() ?? 1
            XCTAssertLessThan(worst3D, 1e-4, "\(name): grid3d differs by \(worst3D)")
        }
    }

    func testRemapMatchesPyTorch() throws {
        let page = try loadRaw("curved-page.png")
        let reference = try loadRaw("curved-flat-ref.png")
        let grid = WarpGrid(rows: 45, cols: 31, planar: try loadFloats("curved-grid2d.f32"))
        let flat = GridRemap.remap(page, through: grid, outputWidth: page.width, outputHeight: page.height,
                                   interpolation: .bilinear)
        var largest = 0
        for i in stride(from: 0, to: flat.data.count, by: 4) {
            for c in 0..<3 { largest = max(largest, abs(Int(flat.data[i + c]) - Int(reference.data[i + c]))) }
        }
        XCTAssertLessThanOrEqual(largest, 1, "the reference truncates where the remap rounds: at most one level")
    }
}
