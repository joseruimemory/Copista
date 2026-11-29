import CoreGraphics
import XCTest
@testable import CopistaKit

/// The PDF pages share one size, and each book page fits in it whole.
final class UniformPageTests: XCTestCase {
    func testMedianSizeAndWholeFit() {
        let sizes = [CGSize(width: 1390, height: 1990), CGSize(width: 1240, height: 1990),
                     CGSize(width: 1400, height: 1944), CGSize(width: 1380, height: 2010)]
        let common = BookExporter.uniformSize(of: sizes)
        XCTAssertEqual(common.width, 1385)
        XCTAssertEqual(common.height, 1990)
        let box = CGRect(origin: .zero, size: common)
        for size in sizes {
            let r = BookExporter.fitted(size, in: box)
            XCTAssertTrue(box.insetBy(dx: -0.001, dy: -0.001).contains(r))
            XCTAssertEqual(r.width / r.height, size.width / size.height, accuracy: 1e-9)
            XCTAssertTrue(abs(r.width - box.width) < 0.001 || abs(r.height - box.height) < 0.001)
        }
    }
}
