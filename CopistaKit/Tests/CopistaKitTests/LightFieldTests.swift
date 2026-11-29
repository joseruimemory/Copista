import CoreGraphics
import XCTest
@testable import CopistaKit

/// The scanner's light map and the levelling of each page by its paper, on synthetic lamps with a known fall-off and
/// cast; and, with COPISTA_PROBE=1, on real photographs of white sheets and covers.
final class LightFieldTests: XCTestCase {
    // MARK: - Synthetic lamps

    /// A lamp like the development scanner's, in linear light: about twice as strong in the middle as at the edges of the paper,
    /// off-centre, with a cast (red and blue weaker than green), and a little tilt so that the map is not symmetric.
    /// A polynomial of degree 4, as the map is, so that what the tests measure is the correction, not the fit.
    static func lamp(x: Double, y: Double) -> (r: Double, g: Double, b: Double) {
        let dx = x - 0.08, dy = y + 0.05, r2 = dx * dx + 0.8 * dy * dy
        let fall = 1 - 2.2 * r2 + 1.2 * r2 * r2 + 0.12 * x
        return (0.88 * fall, 0.95 * fall, 0.91 * fall)
    }

    /// A picture under the lamp: `reflect(x, y)` gives what the surface reflects in each channel (linear, 0–1), x and
    /// y from −0.5 to 0.5 across the picture. `window` is the part of the mat the picture shows (a page cut from a
    /// photograph shows part of it), in the lamp's coordinates.
    static func underLamp(width: Int = 1024, height: Int = 768, window: CGRect = CGRect(x: -0.5, y: -0.5, width: 1, height: 1),
                          _ reflect: (Double, Double) -> (Double, Double, Double)) -> PixelImage {
        var image = PixelImage(width: width, height: height)
        for py in 0..<height {
            for px in 0..<width {
                let x = (Double(px) + 0.5) / Double(width) - 0.5, y = (Double(py) + 0.5) / Double(height) - 0.5
                let light = lamp(x: window.minX + (x + 0.5) * window.width, y: window.minY + (y + 0.5) * window.height)
                let surface = reflect(x, y)
                let o = (py * width + px) * 4
                image.data[o + 2] = UInt8(min(255, SRGB.encoded(light.r * surface.0).rounded()))
                image.data[o + 1] = UInt8(min(255, SRGB.encoded(light.g * surface.1).rounded()))
                image.data[o] = UInt8(min(255, SRGB.encoded(light.b * surface.2).rounded()))
            }
        }
        return image
    }

    /// White paper over most of the black mat, as two A4 sheets lie on the scanner.
    static func whiteSheets() -> PixelImage {
        underLamp { x, y in
            abs(x) < 0.42 && abs(y) < 0.38 ? (1, 1, 1) : (0.01, 0.01, 0.01)
        }
    }

    func testTheMapTakesAwayTheFallOffAndTheCast() throws {
        let field = try LightField.measure(whiteSheet: Self.whiteSheets(), scanner: "1234:5678:TEST")
        XCTAssertLessThan(field.fitError, 0.01)
        XCTAssertGreaterThan(field.evennessBefore, 0.10, "the synthetic lamp is uneven")
        XCTAssertLessThan(field.evennessAfter, 0.01)
        XCTAssertEqual(field.scanner, "1234:5678:TEST")
        // The paper starts at 0.08 of the width; the map is measured four cells (64 pixels) inside it.
        XCTAssertEqual(field.paper.minX, 0.08 + 64 / 1024, accuracy: 0.02)

        // Grey paper anywhere the white paper was comes out one even, neutral grey.
        let grey = Self.underLamp { _, _ in (0.5, 0.5, 0.5) }
        let corrected = field.correct(grey)
        var reds: [Int] = [], greens: [Int] = [], blues: [Int] = []
        for (px, py) in [(200, 150), (512, 384), (850, 600), (180, 620), (840, 130)] {
            let o = (py * 1024 + px) * 4
            blues.append(Int(corrected.data[o])); greens.append(Int(corrected.data[o + 1])); reds.append(Int(corrected.data[o + 2]))
        }
        for channel in [reds, greens, blues] { XCTAssertLessThanOrEqual(channel.max()! - channel.min()!, 3, "\(channel)") }
        XCTAssertLessThanOrEqual(abs(reds[1] - greens[1]), 2)
        XCTAssertLessThanOrEqual(abs(blues[1] - greens[1]), 2)
    }

    /// The white paper is set at the map's peak, never at 255: what is brighter than the paper keeps its detail.
    func testTheCorrectionNeverPushesTheWhiteToTheTop() throws {
        let sheets = Self.whiteSheets()
        let field = try LightField.measure(whiteSheet: sheets)
        let corrected = field.correct(sheets)
        let middle = (384 * 1024 + 512) * 4
        XCTAssertLessThan(Int(corrected.data[middle + 1]), 250)
        XCTAssertEqual(Double(corrected.data[middle + 1]), SRGB.encoded(field.white), accuracy: 2)
    }

    /// An open book lying tilted is turned before it is cut: the map turns with it.
    func testTheMapTurnsWithATurnedPhotograph() throws {
        let field = try LightField.measure(whiteSheet: Self.whiteSheets())
        let paper = Self.underLamp { x, y in
            let ink = Int((x + 0.5) * 40) % 7 == 0 ? 0.2 : 0.8
            return (ink, ink * 0.95, ink * 0.9)
        }
        let degrees = 6.0
        let turnedThenCorrected = field.correct(try XCTUnwrap(paper.rotated(byDegrees: degrees)), turnedBy: degrees)
        let correctedThenTurned = try XCTUnwrap(field.correct(paper).rotated(byDegrees: degrees))
        var worst = 0
        for py in stride(from: 200, to: 568, by: 7) {
            for px in stride(from: 250, to: 774, by: 7) {
                let o = (py * 1024 + px) * 4
                worst = max(worst, abs(Int(turnedThenCorrected.data[o + 1]) - Int(correctedThenTurned.data[o + 1])))
            }
        }
        XCTAssertLessThanOrEqual(worst, 4)
        // Turned the other way, the map is wrong: the test can tell.
        let wrong = field.correct(try XCTUnwrap(paper.rotated(byDegrees: degrees)), turnedBy: -degrees)
        var differs = 0
        for py in stride(from: 100, to: 668, by: 11) {
            for px in stride(from: 100, to: 924, by: 11) {
                let o = (py * 1024 + px) * 4
                differs = max(differs, abs(Int(wrong.data[o + 1]) - Int(correctedThenTurned.data[o + 1])))
            }
        }
        XCTAssertGreaterThan(differs, worst + 2)
    }

    func testAPhotographOfAnotherSizeIsLeftAsItIs() throws {
        let field = try LightField.measure(whiteSheet: Self.whiteSheets())
        let other = TestImages.gray(width: 800, height: 600, value: 120)
        XCTAssertFalse(field.fits(other))
        XCTAssertEqual(field.correct(other).data, other.data)
    }

    func testNoPaperOrPrintedPaperIsNoCalibration() {
        XCTAssertThrowsError(try LightField.measure(whiteSheet: TestImages.gray(width: 1024, height: 768, value: 18))) {
            XCTAssertEqual($0 as? LightFieldError, .noWhitePaper)
        }
        // A sheet with large print on it: the map would carry the print.
        let printed = Self.underLamp { x, y in
            guard abs(x) < 0.42 && abs(y) < 0.38 else { return (0.01, 0.01, 0.01) }
            let band = Int((x + 0.5) * 6) % 2 == 0 ? 1.0 : 0.6
            return (band, band, band)
        }
        XCTAssertThrowsError(try LightField.measure(whiteSheet: printed)) {
            guard case .paperNotEven = $0 as? LightFieldError else { return XCTFail("\($0)") }
        }
    }

    // MARK: - The page's own paper

    /// A page of text under an uneven light: levelled, its paper is even and at 238.
    func testAPageIsLevelledByItsPaper() {
        let page = Self.underLamp(width: 800, height: 1100, window: CGRect(x: -0.25, y: -0.28, width: 0.3, height: 0.5)) { x, y in
            let line = Int((y + 0.5) * 1100) % 24 < 5 && abs(x) < 0.38 && Int((x + 0.5) * 800) % 9 < 6
            let v = line ? 0.05 : 0.75
            return (v, v * 0.97, v * 0.9)
        }
        XCTAssertGreaterThan(LightField.evenness(of: page), 0.08)
        let surface = try! XCTUnwrap(PaperLevel.surface(of: page, white: PaperLevel.uncorrectedWhite))
        XCTAssertEqual(surface.weight, 1)
        let levelled = PaperLevel.level(page, white: PaperLevel.uncorrectedWhite)
        XCTAssertLessThan(LightField.evenness(of: levelled), 0.015)
        // The paper's brightest channel (green, under this lamp) at 238, wherever it is.
        for (px, py) in [(20, 10), (400, 1090), (780, 600), (400, 540)] {
            XCTAssertEqual(Double(levelled.data[(py * 800 + px) * 4 + 1]), PaperLevel.target, accuracy: 3, "\(px), \(py)")
        }
    }

    /// A dark cover has no paper to level: it is left as it is.
    func testADarkCoverIsLeftAsItIs() {
        let cover = Self.underLamp(width: 600, height: 800) { x, y in
            let v = 0.04 + 0.02 * sin(x * 30) * cos(y * 20)
            return (v, v * 1.2, v * 1.5)
        }
        let surface = PaperLevel.surface(of: cover, white: PaperLevel.uncorrectedWhite)
        XCTAssertEqual(surface?.weight ?? 0, 0)
        XCTAssertEqual(PaperLevel.level(cover, white: PaperLevel.uncorrectedWhite).data, cover.data)
    }

    /// A yellow cover is levelled by its brightest channel: red and green at 238, nothing clipped (the mean of the
    /// three channels, as in the prototype, pushed red and green past 255).
    func testAYellowCoverIsNotClipped() {
        let cover = Self.underLamp(width: 600, height: 800, window: CGRect(x: -0.2, y: -0.33, width: 0.4, height: 0.66)) { _, _ in (0.95, 0.9, 0.25) }
        let levelled = PaperLevel.level(cover, white: PaperLevel.uncorrectedWhite)
        var top = 0
        for i in stride(from: 0, to: levelled.data.count, by: 4) { top = max(top, Int(levelled.data[i + 2])) }
        XCTAssertLessThanOrEqual(top, 245)
        XCTAssertGreaterThanOrEqual(top, 234)
    }

    // MARK: - The pipeline

    /// An open book under the lamp: with the map, its pages come out even and neutral; with the correction off, they
    /// are what they were before the correction existed, to the byte.
    func testThePipelineCorrectsTheLightOfTheCutPages() throws {
        let field = try LightField.measure(whiteSheet: Self.whiteSheets())
        let photo = Self.underLamp { x, y in
            guard abs(x) < 0.33 && abs(y) < 0.3 else { return (0.008, 0.008, 0.008) }
            if abs(x + 0.02) < 0.004 { return (0.1, 0.1, 0.1) }   // the fold
            let line = Int((y + 0.5) * 768) % 18 < 3 && abs(x + 0.02) > 0.04 && abs(x) < 0.3 && abs(y) < 0.27
            let v = line ? 0.06 : 0.78
            return (v, v * 0.96, v * 0.88)
        }
        var settings = PipelineSettings()
        settings.correctLight = false
        let plain = CapturePipeline(dewarper: nil, settings: settings).makePages(from: photo, mode: .single)
        let corrected = CapturePipeline(dewarper: nil)
        corrected.lightField = field
        let made = corrected.makePages(from: photo, mode: .single)
        XCTAssertEqual(made.layout?.paper, plain.layout?.paper, "the paper is found on the photograph as it was taken")
        let before = LightField.evenness(of: plain.pages[0].image), after = LightField.evenness(of: made.pages[0].image)
        XCTAssertGreaterThan(before, 0.08)
        XCTAssertLessThan(after, 0.03)

        // Off: the pages of a pipeline that has a map are the old ones, byte for byte.
        corrected.settings.correctLight = false
        XCTAssertEqual(corrected.makePages(from: photo, mode: .single).pages[0].image.data, plain.pages[0].image.data)
    }

    // MARK: - Keeping the maps

    func testEveryCalibrationIsKeptAndTheNewestIsUsed() throws {
        let folder = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = LightFieldStore(folder: folder)
        let sheets = Self.whiteSheets()
        let old = try LightField.measure(whiteSheet: sheets, scanner: "1234:5678:SERIAL0001", date: Date(timeIntervalSince1970: 1_790_000_000))
        let new = try LightField.measure(whiteSheet: sheets, scanner: "1234:5678:SERIAL0001", date: Date(timeIntervalSince1970: 1_790_100_000))
        let other = try LightField.measure(whiteSheet: sheets, scanner: "1234:5678:OTHER", date: Date(timeIntervalSince1970: 1_790_050_000))
        let first = try store.save(old)
        try store.save(new)
        try store.save(other)
        XCTAssertEqual(first.deletingLastPathComponent().lastPathComponent, "1234-5678-SERIAL0001")
        XCTAssertEqual(store.all().count, 3)
        XCTAssertEqual(store.latest(for: "1234:5678:SERIAL0001")?.id, new.id)
        XCTAssertEqual(store.latest(for: "1234:5678:OTHER")?.id, other.id)
        XCTAssertNil(store.latest(for: "1234:5678:NONE"))
        XCTAssertEqual(store.latest()?.id, new.id)
        XCTAssertEqual(try LightFieldStore.load(first), old)
        // A map of a format this build does not know is left alone.
        var future = new
        future.version = LightField.formatVersion + 1
        try store.save(future)
        XCTAssertEqual(store.all().count, 3)
    }

    func testTheScannerIsKnownByItsUSBIdentity() {
        // Without the device the serial number is not found: vendor and product remain.
        XCTAssertTrue(ScannerIdentity.of(cameraID: "0x0000000112345678")?.hasPrefix("1234:5678") == true)
        XCTAssertNil(ScannerIdentity.of(cameraID: "FaceTime HD Camera"))
    }

    /// Making all the pages again keeps each capture's cut: one set by hand stays where it was set.
    func testMakingThePagesAgainKeepsACutSetByHand() throws {
        let library = TestImages.temporaryFolder()
        defer { try? FileManager.default.removeItem(at: library) }
        let book = try Book.create(title: "Again", in: library, application: "tests")
        let pipeline = CapturePipeline(dewarper: nil)
        let photo = TestImages.openBook(paper: CGRect(x: 300, y: 200, width: 1000, height: 800), gutterX: 820)
        let byHand = ManualGeometry.spread(paper: CGRect(x: 350, y: 250, width: 900, height: 700), gutterX: 790)
        let manual = try pipeline.add(photo: photo, to: book, mode: .spread, manual: byHand)
        let found = try pipeline.add(photo: photo, to: book, mode: .auto)
        let again = try pipeline.remake(captureID: manual.id, in: book)
        XCTAssertEqual(again.manual, true)
        XCTAssertEqual(again.layout?.paper, CGRect(x: 350, y: 250, width: 900, height: 700))
        XCTAssertEqual(again.pages.map(\.width), manual.pages.map(\.width))
        let foundAgain = try pipeline.remake(captureID: found.id, in: book)
        XCTAssertNil(foundAgain.manual)
        XCTAssertEqual(foundAgain.mode, found.mode)
        XCTAssertEqual(foundAgain.layout?.paper, found.layout?.paper)
        XCTAssertEqual(foundAgain.pages.map(\.width), found.pages.map(\.width))
    }

    // MARK: - Probe on the real photographs (COPISTA_PROBE=1)

    func testProbeOnTheScannersOwnLight() throws {
        guard ProcessInfo.processInfo.environment["COPISTA_PROBE"] == "1" else { throw XCTSkip("probe") }
        let sheets = URL(fileURLWithPath: RealPhotos.path("folhas-brancas-luz-maxima-20261126.png"))
        guard FileManager.default.fileExists(atPath: sheets.path) else { throw XCTSkip("the white sheets are not here") }
        let photo = try ImageFiles.loadPixels(sheets)
        var started = Date()
        let field = try LightField.measure(whiteSheet: photo, scanner: "1234:5678:SERIAL0001")
        print("PROBE measure \(String(format: "%.2f", Date().timeIntervalSince(started))) s, fit \(field.fitError), evenness \(field.evennessBefore) → \(field.evennessAfter), white \(field.white)")
        XCTAssertLessThan(field.fitError, 0.015, "0.9 % in the prototype")
        XCTAssertGreaterThan(field.evennessBefore, 0.10)
        XCTAssertLessThan(field.evennessAfter, 0.02)
        started = Date()
        _ = field.correct(photo)
        let seconds = Date().timeIntervalSince(started)
        print("PROBE correct 5104×3828: \(String(format: "%.3f", seconds)) s")
        XCTAssertLessThan(seconds, 1)

        // The covers and the Cartilha's first cover, cut as the app cuts them, without and with the correction.
        let covers = ["original-1", "original-2", "original-3", "teste"].map { RealPhotos.path("luz/" + $0 + ".jpg") }
            + [RealPhotos.path("cartilha-do-lavrador-87-88/originals/c0001.jpg")]
        var off = PipelineSettings()
        off.correctLight = false
        let plain = CapturePipeline(dewarper: nil, settings: off)
        let corrected = CapturePipeline(dewarper: nil)
        corrected.lightField = field
        for path in covers where FileManager.default.fileExists(atPath: path) {
            let original = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
            let before = plain.makePages(from: original, mode: .single).pages[0].image
            started = Date()
            let after = corrected.makePages(from: original, mode: .single).pages[0].image
            let seconds = Date().timeIntervalSince(started)
            let surface = PaperLevel.surface(of: before, white: PaperLevel.uncorrectedWhite)
            print("PROBE \((path as NSString).lastPathComponent): evenness \(String(format: "%.1f", 100 * LightField.evenness(of: before))) % → \(String(format: "%.1f", 100 * LightField.evenness(of: after))) %, weight of the levelling \(surface.map { String(format: "%.2f", $0.weight) } ?? "-"), \(String(format: "%.2f", seconds)) s")
        }
    }
}
