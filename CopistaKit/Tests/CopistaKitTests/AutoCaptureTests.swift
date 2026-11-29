import CoreGraphics
import XCTest
@testable import CopistaKit

final class AutoCaptureTests: XCTestCase {
    /// A frame in which `fraction` of the samples are changed by `delta`.
    private func changed(_ base: AnalysisFrame, fraction: Double, delta: Int, seed: Int) -> AnalysisFrame {
        var pixels = base.pixels
        let count = Int(Double(pixels.count) * fraction)
        for k in 0..<count {
            let i = (k * 7919 + seed * 104_729) % pixels.count
            pixels[i] = UInt8(max(0, min(255, Int(pixels[i]) + delta)))
        }
        return AnalysisFrame(width: base.width, height: base.height, pixels: pixels)
    }

    func testStillSceneNeverTriggers() {
        var detector = AutoCaptureDetector()
        let page = TestImages.frame(value: 120)
        for i in 0..<100 {
            XCTAssertFalse(detector.ingest(page, at: Double(i) * 0.1).shouldCapture)
        }
    }

    func testNoiseBelowThresholdDoesNotTrigger() {
        var detector = AutoCaptureDetector()
        let page = TestImages.frame(value: 120)
        for i in 0..<100 {
            // half the samples move by a few grey levels, as camera noise does
            let noisy = changed(page, fraction: 0.5, delta: (i % 2 == 0) ? 5 : -5, seed: i)
            XCTAssertFalse(detector.ingest(noisy, at: Double(i) * 0.1).shouldCapture)
        }
    }

    func testPageTurnThenStillnessTriggersOnce() {
        var config = AutoCaptureConfig()
        config.stillSeconds = 0.8
        var detector = AutoCaptureDetector(config: config)
        let first = TestImages.frame(value: 120)
        let second = changed(first, fraction: 0.4, delta: 60, seed: 3)
        var t = 0.0
        func feed(_ f: AnalysisFrame, _ n: Int) -> Int {
            var captures = 0
            for _ in 0..<n {
                if detector.ingest(f, at: t).shouldCapture { captures += 1 }
                t += 0.1
            }
            return captures
        }
        XCTAssertEqual(feed(first, 10), 0)
        // the hand and the page in the air: large changes on every frame
        var turning = 0
        for k in 0..<6 {
            if detector.ingest(changed(first, fraction: 0.3, delta: k % 2 == 0 ? 80 : -80, seed: k), at: t).shouldCapture {
                turning += 1
            }
            t += 0.1
        }
        XCTAssertEqual(turning, 0)
        // the new spread, still: one capture after about 0.8 s, then nothing more
        XCTAssertEqual(feed(second, 7), 0)
        XCTAssertEqual(feed(second, 30), 1)
    }

    func testReturningToTheCapturedSpreadIsNotCapturedAgain() {
        var detector = AutoCaptureDetector()
        let page = TestImages.frame(value: 120)
        var t = 0.0
        _ = detector.ingest(page, at: t)
        detector.noteCaptured(at: t)
        // a hand passes over the page and leaves
        for k in 0..<5 {
            t += 0.1
            _ = detector.ingest(changed(page, fraction: 0.3, delta: k % 2 == 0 ? 90 : -90, seed: k), at: t)
        }
        var captures = 0
        for _ in 0..<40 {
            t += 0.1
            if detector.ingest(page, at: t).shouldCapture { captures += 1 }
        }
        XCTAssertEqual(captures, 0)
    }

    func testArmingCapturesTheSceneAlreadyInPlace() {
        var detector = AutoCaptureDetector()
        let page = TestImages.frame(value: 120)
        var t = 0.0
        _ = detector.ingest(page, at: t)
        detector.arm()
        var captures = 0
        for _ in 0..<40 {
            t += 0.1
            if detector.ingest(page, at: t).shouldCapture { captures += 1 }
        }
        XCTAssertEqual(captures, 1)
    }

    func testExposureDriftIsNotMotion() {
        let a = TestImages.frame(value: 120)
        let b = TestImages.frame(value: 135)  // the whole picture 15 levels brighter
        XCTAssertEqual(b.fractionChanged(from: a, threshold: 8), 0, accuracy: 0.0001)
    }

    func testSamplerAveragesBlocks() {
        // A 2 x 2 checkerboard of single pixels averages to mid-grey.
        var image = TestImages.gray(width: 64, height: 32, value: 0)
        for y in 0..<32 {
            for x in 0..<64 where (x + y) % 2 == 0 {
                let i = (y * 64 + x) * 4
                image.data[i + 1] = 200
            }
        }
        let frame = FrameSampler.sample(image, targetWidth: 16)
        XCTAssertEqual(frame.width, 16)
        XCTAssertEqual(frame.height, 8)
        XCTAssertTrue(frame.pixels.allSatisfy { abs(Int($0) - 100) <= 1 })
    }

    /// The same page nudged a few samples is not captured again; a different page is.
    func testNudgedPageIsNotCapturedAgainButANewPageIs() {
        var rng = SystemRandomNumberGenerator()
        let w = 160, h = 120
        func page(_ seed: Int) -> [UInt8] {      // blocks of text-like stripes with a layout that depends on the seed
            var p = [UInt8](repeating: 30, count: w * h)
            for y in 10..<110 { for x in 10..<150 where (y / 6 + seed) % 3 != 0 && (x / 30 + y / 40 + seed) % 4 != 1 { p[y * w + x] = 210 } }
            return p
        }
        func shifted(_ p: [UInt8], _ dx: Int, _ dy: Int) -> [UInt8] {
            var q = [UInt8](repeating: 30, count: w * h)
            for y in 0..<h { for x in 0..<w { let sx = x - dx, sy = y - dy
                if sx >= 0, sx < w, sy >= 0, sy < h { q[y * w + x] = p[sy * w + sx] } } }
            return q
        }
        _ = rng.next()
        let a = AnalysisFrame(width: w, height: h, pixels: page(0))
        let nudged = AnalysisFrame(width: w, height: h, pixels: shifted(page(0), 0, 0))
        let other = AnalysisFrame(width: w, height: h, pixels: page(1))
        let c = AutoCaptureConfig()
        XCTAssertLessThan(a.coarse(c.duplicateCoarse).shiftTolerantFractionChanged(
            from: nudged.coarse(c.duplicateCoarse), threshold: c.duplicatePixelThreshold, maxShift: c.duplicateShift), c.duplicateFraction)
        XCTAssertGreaterThan(a.coarse(c.duplicateCoarse).shiftTolerantFractionChanged(
            from: other.coarse(c.duplicateCoarse), threshold: c.duplicatePixelThreshold, maxShift: c.duplicateShift), c.duplicateFraction)

    }

    // MARK: - «Only new pages» (a plain-text booklet once lost most of its pages)

    /// A page of plain text on a dark mat, 1020 samples wide like `PageMatch.detailWidth`: its lines at the same
    /// heights on every page, as in a printed book, and its words wherever `seed` puts them.
    private func textPage(_ seed: UInt64, width: Int = 1020, height: Int = 765) -> PixelImage {
        var image = TestImages.gray(width: width, height: height, value: 18)
        let paper = CGRect(x: 160, y: 110, width: 700, height: 540)
        TestImages.fill(&image, paper, value: 215)
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next(_ n: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(n))
        }
        for line in 0..<40 {
            let y = Int(paper.minY) + 30 + line * 12
            var x = Int(paper.minX) + 40
            while x < Int(paper.maxX) - 60 {
                let word = 12 + next(40)
                for letter in stride(from: 0, to: word, by: 4) where next(5) != 0 {
                    TestImages.fill(&image, CGRect(x: x + letter, y: y + next(2), width: 2, height: 6 + next(3)), value: 40)
                }
                x += word + 6 + next(6)
            }
        }
        return image
    }

    private func detail(_ image: PixelImage) -> AnalysisFrame { FrameSampler.sample(image, targetWidth: PageMatch.detailWidth) }

    /// Two pages of text with the same lines are different pages; the same page moved or turned a little is not.
    func testPageMatchTellsPagesOfTextApart() throws {
        let page = textPage(1), other = textPage(2)
        let a = detail(page)
        let paper = CGRect(x: 160.0 / 1020, y: 110.0 / 765, width: 700.0 / 1020, height: 540.0 / 765)
        let threshold = AutoCaptureConfig().newPageSimilarity
        let different = try XCTUnwrap(PageMatch.similarity(of: detail(other), to: a, paper: paper))
        XCTAssertLessThan(different, threshold)
        let moved = AnalysisFrame(width: a.width, height: a.height, pixels: shifted(a.pixels, a.width, a.height, 23, -11))
        XCTAssertGreaterThan(try XCTUnwrap(PageMatch.similarity(of: moved, to: a, paper: paper)), 0.9)
        for degrees in [0.7, -1.5] {
            let turned = detail(try XCTUnwrap(page.rotated(byDegrees: degrees)))
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(PageMatch.similarity(of: turned, to: a, paper: paper)), threshold,
                                        "turned by \(degrees)°")
        }
        // Blank paper says nothing: no answer, and the detector then takes the page as new.
        let blank = TestImages.gray(width: 1020, height: 765, value: 215)
        XCTAssertNil(PageMatch.similarity(of: detail(blank), to: detail(blank), paper: paper))
    }

    /// The detector with «Only new pages», given the fine frames as `FrameHub` gives them: the page is photographed,
    /// nudged it is not, the next page of text is.
    func testOnlyNewPagesSkipsANudgedPageButNotTheNextOne() {
        var config = AutoCaptureConfig()
        config.onlyNewPages = true
        var detector = AutoCaptureDetector(config: config)
        let first = textPage(1), second = textPage(2)
        let nudged = AnalysisFrame(width: 1020, height: 765, pixels: shifted(detail(first).pixels, 1020, 765, 9, 5))
        let paper = CGRect(x: 0.15, y: 0.14, width: 0.7, height: 0.72)
        var t = 0.0, captures: [String] = []
        func play(_ name: String, _ fine: AnalysisFrame) {
            let analysis = fine.coarse(3)
            // Hands: a large change, then the scene still for two seconds.
            for k in 0..<4 {
                t += 0.1
                _ = detector.ingest(changed(analysis, fraction: 0.3, delta: k % 2 == 0 ? 90 : -90, seed: k), at: t)
            }
            for _ in 0..<20 {
                t += 0.1
                if detector.ingest(analysis, at: t, scene: StillScene(paper: paper, detail: { fine })).shouldCapture {
                    captures.append(name)
                    detector.noteCaptured(at: t, detail: fine)
                }
            }
        }
        play("first", detail(first))
        play("nudged", nudged)
        play("second", detail(second))
        XCTAssertEqual(captures, ["first", "second"])
    }

    /// The real pages: two consecutive spreads of the Cartilha (plain text, scored 0.05 to 0.08 on the old layout) are
    /// different, and one of them turned by 1° is still itself.
    func testOnlyNewPagesOnTheCartilha() throws {
        let folder = RealPhotos.folder("cartilha-do-lavrador-87-88/originals")
        guard FileManager.default.fileExists(atPath: folder + "c0021.jpg") else { throw XCTSkip("not here: \(folder)") }
        let a = try ImageFiles.loadPixels(URL(fileURLWithPath: folder + "c0020.jpg"))
        let b = try ImageFiles.loadPixels(URL(fileURLWithPath: folder + "c0021.jpg"))
        let analysis = FrameSampler.sample(a)
        let layout = try XCTUnwrap(PageLayoutDetector.detect(
            inGray: GrayImage(width: analysis.width, height: analysis.height, data: analysis.pixels), expectGutter: false))
        let p = layout.paper, w = Double(analysis.width), h = Double(analysis.height)
        let paper = CGRect(x: p.minX / w, y: p.minY / h, width: p.width / w, height: p.height / h)
        let threshold = AutoCaptureConfig().newPageSimilarity
        XCTAssertLessThan(try XCTUnwrap(PageMatch.similarity(of: detail(b), to: detail(a), paper: paper)), threshold)
        let turned = detail(try XCTUnwrap(a.rotated(byDegrees: 1)))
        XCTAssertGreaterThan(try XCTUnwrap(PageMatch.similarity(of: turned, to: detail(a), paper: paper)), 0.5)
    }

    /// The empty mat (Auto once photographed it as soon as it was switched on): no picture over it, nor
    /// after a hand has passed; a cover laid on it is photographed.
    func testAutoTakesNoPictureOfTheEmptyMat() {
        final class Hits: @unchecked Sendable { var count = 0 }
        let hits = Hits()
        let hub = FrameHub()
        hub.onAutoTrigger = { hits.count += 1 }
        var mat = TestImages.gray(width: 640, height: 480, value: 14)
        TestImages.fill(&mat, CGRect(x: 160, y: 80, width: 320, height: 320), value: 26)
        var hand = mat
        TestImages.fill(&hand, CGRect(x: 300, y: 200, width: 90, height: 280), value: 150)
        var cover = mat
        TestImages.fill(&cover, CGRect(x: 230, y: 100, width: 180, height: 260), value: 220)
        TestImages.fill(&cover, CGRect(x: 260, y: 160, width: 120, height: 120), value: 90)
        var t = 0.0
        func play(_ image: PixelImage, seconds: Double) {
            for _ in 0..<Int(seconds * 10) {
                hub.ingest(VideoFrame(pixelBuffer: image.makePixelBuffer()!, time: t))
                t += 0.1
            }
        }
        hub.autoCaptureEnabled = true
        play(mat, seconds: 3)
        for k in 0..<10 { play(k % 2 == 0 ? hand : mat, seconds: 0.1) }
        play(mat, seconds: 3)
        XCTAssertEqual(hits.count, 0)
        for k in 0..<10 { play(k % 2 == 0 ? hand : cover, seconds: 0.1) }
        play(cover, seconds: 3)
        XCTAssertEqual(hits.count, 1)
    }

    /// When the book is lifted away, Auto must not photograph the mat, and must not need switching off.
    /// The mat as the scanner shows it then (lifted to grey by the auto-exposure, the lamp's light a soft band, the glass
    /// weights at the sides), the book lifted away, a hand passing, the mat again: no picture, and the state says it is
    /// waiting for the book. A book laid down next is photographed, once; lifted away again, nothing.
    func testAutoWaitsForTheBookWhenTheMatIsEmpty() {
        final class Seen: @unchecked Sendable { var hits = 0; var state = AutoCaptureState.idle }
        let seen = Seen()
        let hub = FrameHub()
        hub.onAutoTrigger = { seen.hits += 1 }
        hub.onStatus = { seen.state = $0.state }
        let mat = TestImages.liftedMat(width: 640, height: 480)
        var book = TestImages.gray(width: 640, height: 480, value: 16)
        TestImages.fill(&book, CGRect(x: 150, y: 60, width: 340, height: 360), value: 215)
        TestImages.fill(&book, CGRect(x: 317, y: 60, width: 6, height: 360), value: 120)
        // The next book: a cover, smaller and elsewhere (the same book laid back as it was is the page already taken).
        var next = TestImages.gray(width: 640, height: 480, value: 16)
        TestImages.fill(&next, CGRect(x: 220, y: 90, width: 200, height: 290), value: 205)
        TestImages.fill(&next, CGRect(x: 250, y: 140, width: 140, height: 60), value: 70)
        var hand = mat
        TestImages.fill(&hand, CGRect(x: 300, y: 200, width: 90, height: 280), value: 150)
        var t = 0.0
        func play(_ image: PixelImage, seconds: Double) {
            for _ in 0..<Int(seconds * 10) {
                hub.ingest(VideoFrame(pixelBuffer: image.makePixelBuffer()!, time: t))
                t += 0.1
            }
        }
        hub.autoCaptureEnabled = true
        play(book, seconds: 3)
        XCTAssertEqual(seen.hits, 1, "the book in place when Auto is switched on")
        // Lifted away: the hands, then the empty mat.
        for k in 0..<8 { play(k % 2 == 0 ? hand : book, seconds: 0.1) }
        play(mat, seconds: 4)
        XCTAssertEqual(seen.hits, 1, "the empty mat is not photographed")
        XCTAssertEqual(seen.state, .waitingForBook)
        for k in 0..<10 { play(k % 2 == 0 ? hand : mat, seconds: 0.1) }
        play(mat, seconds: 3)
        XCTAssertEqual(seen.hits, 1, "nor after a hand")
        XCTAssertEqual(seen.state, .waitingForBook)
        XCTAssertTrue(hub.autoCaptureEnabled, "Auto stays on")
        // The next book laid down, then lifted away too.
        for k in 0..<8 { play(k % 2 == 0 ? hand : next, seconds: 0.1) }
        play(next, seconds: 3)
        XCTAssertEqual(seen.hits, 2, "the next book is photographed")
        XCTAssertNotEqual(seen.state, .waitingForBook)
        for k in 0..<8 { play(k % 2 == 0 ? hand : next, seconds: 0.1) }
        play(mat, seconds: 3)
        XCTAssertEqual(seen.hits, 2)
        XCTAssertEqual(seen.state, .waitingForBook)
    }

    /// The emptiness shown is measured twice a second, and may be from before the book was laid down or lifted away: the
    /// decision to photograph asks about the frame itself.
    func testTheDecisionAsksAboutTheFrameItself() {
        var config = AutoCaptureConfig()
        config.stillSeconds = 0.5
        let still = TestImages.frame(value: 40)
        let moved = TestImages.frame(value: 40).pixels.enumerated().map { $0.offset % 3 == 0 ? UInt8(200) : $0.element }
        let moving = AnalysisFrame(width: still.width, height: still.height, pixels: moved)
        func run(shown: Bool, now: Bool) -> (captured: Bool, empty: Bool, state: AutoCaptureState) {
            var detector = AutoCaptureDetector(config: config)
            var t = 0.0
            for k in 0..<4 { _ = detector.ingest(k % 2 == 0 ? moving : still, at: t); t += 0.1 }
            var result = (captured: false, empty: false, state: AutoCaptureState.idle)
            for _ in 0..<12 {
                let d = detector.ingest(still, at: t, scene: StillScene(emptyMat: shown, emptyMatNow: { now }))
                if d.shouldCapture { result.captured = true }
                if d.emptyMat { result.empty = true; result.state = d.state }
                t += 0.1
            }
            return result
        }
        // Laid down: shown empty a moment ago, a book now.
        XCTAssertTrue(run(shown: true, now: false).captured)
        // Lifted away: shown with a book a moment ago, empty now.
        let lifted = run(shown: false, now: true)
        XCTAssertFalse(lifted.captured)
        XCTAssertTrue(lifted.empty)
        XCTAssertEqual(lifted.state, .waitingForBook)
    }

    private func shifted(_ p: [UInt8], _ w: Int, _ h: Int, _ dx: Int, _ dy: Int) -> [UInt8] {
        var q = [UInt8](repeating: 18, count: w * h)
        for y in 0..<h { for x in 0..<w {
            let sx = x - dx, sy = y - dy
            if sx >= 0, sx < w, sy >= 0, sy < h { q[y * w + x] = p[sy * w + sx] }
        } }
        return q
    }
}
