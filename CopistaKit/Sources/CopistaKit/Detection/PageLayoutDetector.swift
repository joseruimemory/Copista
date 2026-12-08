import CoreGraphics
import Foundation

/// Where the paper is in a capture, and where an open book folds.
public struct PageLayout: Codable, Equatable, Sendable {
    /// Bounding box of the paper, in pixels of the original capture.
    public var paper: CGRect
    /// The x coordinate of the gutter (the fold between the two pages), if the capture is an open book.
    public var gutterX: Double?
    /// How far the paper is turned from straight, in degrees, clockwise on the picture, from the two sides of the
    /// book. An open book is turned back by this much before it is cut, up to 15°.
    public var tiltDegrees: Double?
    /// The paper as it really lies when it is tilted: its four corners, in the same coordinates as `paper` (which is
    /// the upright box around it, as the cuts need it). Nil when the paper lies straight (under 0.2°) and when the
    /// outline was set by hand; then the paper is `paper` itself.
    public var outline: Quad?
    /// The left and right pages of an open book as far as each one's own paper reaches, in the same coordinates as
    /// `paper`, from its outer edge to the fold. A cover sheet larger than the block of leaves sticks out above,
    /// below or beyond `paper` (which is the block's box), and its page is cut whole (the inside back cover of the
    /// Cartilha lost its top rule, the volume numbers and its last line). Nil when the cut was set by
    /// hand or the layout is older: then each page is its half of `paper`.
    public var leftPage: CGRect?
    public var rightPage: CGRect?

    public init(paper: CGRect, gutterX: Double? = nil, tiltDegrees: Double? = nil, outline: Quad? = nil,
                leftPage: CGRect? = nil, rightPage: CGRect? = nil) {
        self.paper = paper
        self.gutterX = gutterX
        self.tiltDegrees = tiltDegrees
        self.outline = outline
        self.leftPage = leftPage
        self.rightPage = rightPage
    }

    /// The paper's four corners as it lies: the tilted outline, or the upright box.
    public var corners: Quad { outline ?? Quad(rect: paper) }

    /// The fold as it lies, from the top edge of the paper to the bottom one: through `gutterX` at the middle of the
    /// paper's height (where the gutter is measured), parallel to the sides of the paper.
    public var fold: (top: CGPoint, bottom: CGPoint)? {
        guard let gutterX else { return nil }
        guard let q = outline else {
            return (CGPoint(x: gutterX, y: paper.minY), CGPoint(x: gutterX, y: paper.maxY))
        }
        let through = CGPoint(x: gutterX, y: paper.midY)
        let side = CGPoint(x: (q.bottomLeft.x - q.topLeft.x + q.bottomRight.x - q.topRight.x) / 2,
                           y: (q.bottomLeft.y - q.topLeft.y + q.bottomRight.y - q.topRight.y) / 2)
        guard let top = Self.intersection(through, side, q.topLeft, q.topRight),
              let bottom = Self.intersection(through, side, q.bottomLeft, q.bottomRight) else { return nil }
        return (top, bottom)
    }

    /// The outline and the fold to draw on the photograph as it was taken (`width` × `height`), for a layout found
    /// on that photograph turned straight by `degrees` (`CapturePipeline` turns a tilted open book back before it cuts
    /// it, about the photograph's centre, and keeps the layout of the straightened one): turned the other way. With no
    /// straightening, the layout as it is.
    public func drawn(straightenedBy degrees: Double?, width: Int, height: Int)
        -> (corners: Quad, fold: (top: CGPoint, bottom: CGPoint)?)
    {
        guard let degrees, degrees != 0 else { return (corners, fold) }
        let centre = CGPoint(x: Double(width) / 2, y: Double(height) / 2)
        let back = { (p: CGPoint) in p.turned(byDegrees: degrees, about: centre) }
        return (corners.mapped(back), fold.map { (back($0.top), back($0.bottom)) })
    }

    /// Where the line through `point` along `direction` crosses the line through `a` and `b`.
    private static func intersection(_ point: CGPoint, _ direction: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGPoint? {
        let e = CGPoint(x: b.x - a.x, y: b.y - a.y)
        let den = direction.x * e.y - direction.y * e.x
        guard abs(den) > 1e-12 else { return nil }
        let t = ((a.x - point.x) * e.y - (a.y - point.y) * e.x) / den
        return CGPoint(x: point.x + t * direction.x, y: point.y + t * direction.y)
    }

    /// Crop rectangles for the left and right pages. A margin of background is kept around each page so that the
    /// dewarper can see the edge of the paper; on the gutter side each crop reaches slightly past the fold. Each page
    /// is cut to its own paper (`leftPage`, `rightPage`) when it is known, else to its half of `paper`.
    public func pageCrops(imageWidth: Int, imageHeight: Int, margin: Double = 40) -> (left: CGRect, right: CGRect)? {
        guard let gutterX else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        let lp = leftPage ?? paper, rp = rightPage ?? paper
        let left = CGRect(x: lp.minX - margin, y: lp.minY - margin,
                          width: (gutterX + margin / 2) - (lp.minX - margin), height: lp.height + 2 * margin)
        let right = CGRect(x: gutterX - margin / 2, y: rp.minY - margin,
                           width: (rp.maxX + margin) - (gutterX - margin / 2), height: rp.height + 2 * margin)
        let l = left.intersection(bounds).integral, r = right.intersection(bounds).integral
        guard !l.isEmpty, !r.isEmpty else { return nil }
        return (l, r)
    }

    /// Crop rectangle for a single sheet or cover, with the same margin of background.
    public func singleCrop(imageWidth: Int, imageHeight: Int, margin: Double = 40) -> CGRect {
        let bounds = CGRect(x: 0, y: 0, width: imageWidth, height: imageHeight)
        return paper.insetBy(dx: -margin, dy: -margin).intersection(bounds).integral
    }
}

/// Finds the paper against a dark background and the gutter of an open book.
///
/// The paper is what the dark mat surrounds (see `detect(inGray:)`), so dark drawings on a cover do not cut it short.
///
/// The gutter is the deepest narrow valley, between 40 % and 60 % of the paper's width, in the brightness that each
/// column keeps along most of its length: the level that 15 % of its rows reach or pass, over the paper's height but
/// a tenth at each end (a column runs along the sides of the book when it lies tilted). With a camera above the book the fold shows as a thin shadow from the top of the paper to its
/// bottom, so it stays dark in every row; the edge of a printed picture stops where the picture stops, and a column of
/// text or of numbers is broken by the paper between its lines, so both stay light at that level. (A mean over the
/// middle half of the height, as before, let the dark frame of a photograph on page 21 of the Cartilha
/// and the column of volume numbers on its inside back cover win over the fold.) The profile smoothed over 0.6 % of
/// the image width is compared with the same profile smoothed over 6 %, so that a dark wide band does not win over the
/// fold (dark and narrow), and with the paper on either side of it, so that the edge of a page printed black, dark
/// from top to bottom on one side only, is not a valley (one such edge pulled the fold 159 px to it). The
/// valley is then moved onto the crease itself: the darkest column, by the median of its
/// rows, within 0.6 % of the width (a fold shades one page more than the other, which pulls the valley to that side).
/// The profiles are measured at full resolution: reduced images blur the fold away.
///
/// Each page of an open book then gets its own box (`PageLayout.leftPage`, `rightPage`), as far as its own paper
/// reaches: see `Paper.pages(gutter:coverage:)`.
public enum PageLayoutDetector {
    public struct Options: Sendable {
        /// Analysis happens on an image about this wide.
        public var analysisWidth = 640
        /// Fraction of a column/row that must be paper.
        public var coverage = 0.75
        /// Search window for the gutter, as fractions of the paper width.
        public var gutterWindow: ClosedRange<Double> = 0.40...0.60
        /// The fold must stay dark in this fraction of the rows (see the type's description).
        public var foldLength = 0.85
        /// Minimum brightness difference between paper and background for the detection to be trusted.
        public var minimumContrast = 40.0
        /// The smallest paper, as a fraction of the picture.
        public var minimumArea = 0.03
        /// The paper's level is measured on the lightest part of the picture, this fraction of it (the paper of a book
        /// covers more), and the search for it starts at the mat plus `levelShare` of the way from the mat to that
        /// level (at least 18 levels over the mat).
        public var lightestFraction = 0.05
        public var levelShare = 0.15
        /// For `showsEmptyMat`: the edges of the picture are the mat when their level is at most this (the scanner's
        /// black mat reads 11 to 36 on photographs of books at a book's exposure, 73 empty, when the scanner's
        /// auto-exposure lifts it; a sheet or a page filling the picture, 200 and more). Mid-grey: a black mat, at any
        /// exposure the scanner chooses for it, is darker.
        public var emptyMatEdge = 128.0
        /// For `showsEmptyMat`: anything this much lighter than the mat, with a sharp outline, and covering this much
        /// of the picture is a book (a black cover 22 levels over the mat at a book's exposure; a booklet of 5 × 7 cm is
        /// 2 % of the picture). The search starts 18 levels over the mat, whatever is lightest in the picture (a glass
        /// weight's highlights), and is measured on the lightest half of that area.
        public var emptyMatContrast = 12.0
        public var emptyMatArea = 0.01
        /// For `showsEmptyMat`: the paper's edge stands out from the mat by at least this, in grey levels
        /// (`edgeStep(of:in:)`): less is the lamp's light on the empty mat (see `findPaper`).
        public var minimumEdgeStep = 12.0
        /// For `showsEmptyMat`: a region whose outline is soft is light on the mat, and the level is raised past it
        /// (`findPaper`), unless, each side of its box moved in or out to where it is sharpest, at least three sides stand
        /// out by `minimumEdgeStep` and by `minimumEdgeRatio` of the level outside them (`snappedSides`): a dark cover
        /// lying in the lamp's light makes one soft region with that light, and its own sides are a little way from the
        /// region's (a darkened cover of «A Horta Familiar»: 3 sides of 76 % to 276 %; the lamp's band on the empty mat
        /// 10 % at most). Off for the cut, which keeps the first region, or the paper above the lamp's light
        /// (`clearOfTheLamp`).
        public var raiseLevelPastSoftRegions = false
        public var minimumEdgeRatio = 0.12
        /// The smallest box, as a fraction of the picture, whose sides are moved to where they are sharpest (a cover of
        /// «A Horta Familiar» is 19 %; a glass weight 1 % to 2 %; a booklet small enough is sharp without moving).
        public var snapArea = 0.05
        /// For the cut: under this tilt, in degrees, a paper lies straight, and whole rows take the lamp's light off its
        /// ends (`softEnds`); from it on they cannot, and the paper is the one found above that light
        /// (`clearOfTheLamp`). Covers laid straight by hand lie within 1.2° (16 covers of the books scanned so far),
        /// and at 1.5° the wedge of lit mat the rows leave is one pixel of the picture a cover is searched on.
        public var straightTilt = 1.5
        /// A paper whose upright box loses more than half its width or its height to `coverage`, and whose sides are
        /// turned by this much or more, in degrees, is measured along its own sides (`paper(of:)`).
        public var turnedTilt = 10.0

        public init() {}
    }

    public static func detect(in image: PixelImage, expectGutter: Bool, options: Options = Options()) -> PageLayout? {
        let factor = max(1, image.width / options.analysisWidth)
        let gray = image.gray(downscaledBy: factor)
        guard let found = findPaper(inGray: gray, options: options) else { return nil }
        var layout = found.layout
        let f = Double(factor)
        layout.paper = CGRect(x: layout.paper.minX * f, y: layout.paper.minY * f,
                              width: layout.paper.width * f, height: layout.paper.height * f)
        layout.outline = layout.outline?.scaled(x: f, y: f)
        guard expectGutter else { return layout }

        // The gutter, from full-resolution profiles of the paper's height.
        let p = layout.paper
        let rows = foldRows(top: p.minY, height: p.height, imageHeight: image.height)
        let w = image.width
        let slant = foldSlant(tilt: layout.tiltDegrees, through: p.midY)
        let levels = columnLevels(width: w, rows: rows, lightFraction: options.foldLength) { y, line in
            let s = slant(y), row = y * w
            image.data.withUnsafeBufferPointer { src in
                for x in 0..<w {
                    let i = (row + min(w - 1, max(0, x + s))) * 4
                    line[x] = UInt8((Int(src[i]) + 2 * Int(src[i + 1]) + Int(src[i + 2])) >> 2)
                }
            }
        }
        guard let valley = gutter(light: levels.light, middle: levels.middle, paperFrom: Int(p.minX), to: Int(p.maxX),
                                  options: options) else { return layout }
        let g = slantedCrease(in: image, rows: rows, near: valley, slant: slant, light: levels.light,
                              middle: levels.middle, paperFrom: Int(p.minX), to: Int(p.maxX), options: options)
        layout.gutterX = Double(g)
        if let pages = found.pages(gutter: Int((Double(g) / f).rounded()), coverage: options.coverage) {
            // Measured on the reduced picture; at the fold they meet at the gutter found at full resolution.
            let l = pages.left.scaled(by: f), r = pages.right.scaled(by: f), x = Double(g)
            layout.leftPage = CGRect(x: l.minX, y: l.minY, width: x - l.minX, height: l.height)
            layout.rightPage = CGRect(x: x, y: r.minY, width: r.maxX - x, height: r.height)
        }
        return layout
    }

    /// Where the column through x at the paper's middle row (`midY`) is, in row y, when the book lies tilted: x plus
    /// this. The fold runs along the book's sides, and in the live view the book is measured as it lies; a column
    /// read straight down would cross a fold tilted by 3° in a few rows, and the fold would not be dark along it.
    static func foldSlant(tilt: Double?, through midY: Double) -> (Int) -> Int {
        let t = tan((tilt ?? 0) * .pi / 180)
        guard t != 0 else { return { _ in 0 } }
        // An upright side turned clockwise leans to the left going down (see `sideAngle`).
        return { y in Int((-(Double(y) - midY) * t).rounded()) }
    }

    /// The crease near the fold found by `gutter` (`near`), looked for again on the photograph itself, as lines that may
    /// run on a slight slant across the rows.
    ///
    /// `gutter` takes the darkest column near its valley by the median of the rows. Next to the fold of a plate of
    /// «O Lavrador na Grande-Alemanha» the edge of a photograph printed 25 to 35 px short of the fold
    /// was darker by the median, and the fold went to it; and the tilt measured from the book's sides can be off by a
    /// few tenths of a degree (the outer edges of the pages are not quite parallel), enough for a crease slanted by
    /// 0.3° over the height of a page to be dark along no single column. The crease is dark from the top of the page to
    /// its bottom; the edge of a photograph is broken by the paper above and below it. So: lines through the columns
    /// within 1 % of the width of `near`, leaning up to 12 px either way over the rows (by 2 px), each with the level
    /// that 85 % of its rows are at or under (as `light` in `gutter`). When the darkest of them is another line (more
    /// than 0.15 % of the width from `near`) and clearly darker than the lines through `near`, by 8 % of the paper's
    /// level, the crease is there, where it crosses the middle row; otherwise `near` stays, as `gutter` found it.
    /// Measured on real books: the three plates 10 % to 17 % darker, 9 to 31 px away; four spreads of the Cartilha 9 %
    /// to 16 %, but 4 or 5 px away, where the crease itself wanders by more along the page (the median snap of
    /// `gutter` is closer to it there); every other spread 0 % to 7 % (so the folds of the Cartilha, the
    /// journal and the other photographs do not move).
    static func slantedCrease(in image: PixelImage, rows: Range<Int>, near: Int, slant: (Int) -> Int, light: [Double],
                              middle: [Double], paperFrom x0: Int, to x1: Int, options: Options) -> Int {
        let w = image.width
        guard rows.count >= 20, x1 - x0 >= 8, middle.count == w else { return near }
        // Only beside something printed dark over most of the page's height (a photograph): on one side of `near`,
        // from 0.6 % to 3 % of the width away, the median of the rows below 90 % of the paper's (measured: the three
        // plates 68 % to 84 %, spreads of text 94 % to 99 %). Beside paper on both sides `gutter`'s fold stays as it
        // is: on the Cartilha n.º 1 (c0002, c0010) the crease wanders by 20 px along the
        // page, and another straight line was no better, only different.
        let near0 = max(3, Int(Double(w) * 0.006)), far = max(near0 + 3, Int(Double(w) * 0.03))
        func side(_ a: Int, _ b: Int) -> Double {
            let a = max(0, min(w - 1, a)), b = max(a, min(w - 1, b))
            return middle[a...b].reduce(0, +) / Double(b - a + 1)
        }
        let papers = middle[max(0, x0)..<min(w, x1)].sorted()
        let paperMiddle = papers.isEmpty ? 0 : papers[papers.count * 3 / 4]
        guard min(side(near - far, near - near0), side(near + near0, near + far)) < 0.9 * paperMiddle else { return near }
        let reach = max(3, Int(Double(w) * 0.01))
        let lo = max(0, x0 + Int(Double(x1 - x0) * options.gutterWindow.lowerBound))
        let hi = min(w, max(lo + 1, x0 + Int(Double(x1 - x0) * options.gutterWindow.upperBound)))
        let columns = max(lo, near - reach)..<min(hi, near + reach + 1)
        guard columns.contains(near) else { return near }
        let paper = light[max(0, x0)..<min(w, x1)].sorted()
        let paperLevel = paper.isEmpty ? 0 : paper[paper.count * 3 / 4]
        let mid = Double(rows.lowerBound + rows.upperBound) / 2, span = Double(rows.count)
        let lightRank = max(1, Int((Double(rows.count) * options.foldLength).rounded(.up)))
        var counts = [Int](repeating: 0, count: 256)
        var atNear = Double.infinity
        var best = (level: Double.infinity, lean: 0, x: near)
        image.data.withUnsafeBufferPointer { src in
            for lean in stride(from: -12, through: 12, by: 2) {
                let shift = rows.map { slant($0) + Int((Double(lean) * (Double($0) - mid) / span).rounded()) }
                var level85 = [Double](repeating: 0, count: columns.count)
                for (c, x) in columns.enumerated() {
                    for i in 0..<256 { counts[i] = 0 }
                    for (i, y) in rows.enumerated() {
                        let j = (y * w + min(w - 1, max(0, x + shift[i]))) * 4
                        counts[(Int(src[j]) + 2 * Int(src[j + 1]) + Int(src[j + 2])) >> 2] += 1
                    }
                    var seen = 0, level = 0
                    while level < 255 { seen += counts[level]; if seen >= lightRank { break }; level += 1 }
                    level85[c] = Double(level)
                }
                // Smoothed over 0.1 % of the width, as `gutter` smooths its profiles.
                let fine = movingAverage(level85, width: max(3, Int(Double(w) * 0.001)))
                atNear = min(atNear, fine[near - columns.lowerBound])
                for (c, x) in columns.enumerated() where fine[c] < best.level || (fine[c] == best.level && abs(lean) < abs(best.lean)) {
                    best = (fine[c], lean, x)
                }
            }
        }
        let elsewhere = Double(abs(best.x - near)) > 0.0015 * Double(w)
        return elsewhere && atNear - best.level > 0.08 * paperLevel ? best.x : near
    }

    /// The rows the fold is measured on: the paper's height but a tenth at each end, where the pages bend away and a
    /// ruler may lie against them.
    static func foldRows(top: Double, height: Double, imageHeight: Int) -> Range<Int> {
        let a = max(0, Int(top + height * 0.1)), b = min(imageHeight, max(a + 1, Int(top + height * 0.9)))
        return a..<b
    }

    /// Whether the picture is the scanner's mat with no book on it: nothing to photograph (otherwise the empty mat can
    /// become a page, through Vision, Auto photographs it as soon as it is switched on, and again when the book is
    /// lifted away).
    ///
    /// Nothing on the mat stands out with a sharp, box-shaped outline: the search for the paper (`findPaper`) made more
    /// sensitive, from 18 levels above the mat, down to `emptyMatContrast` and to `emptyMatArea` of the picture, finds
    /// nothing. The lamp's light on the mat has no edge, and round things have none along the sides of a box (glass
    /// weights holding the pages: between a box's corners, its sides run over the mat or through the glass), so neither
    /// is a book; a black cover in the lamp's light, a dark cover at a book's exposure, a booklet of 5 × 7 cm are. An
    /// earlier test, the lightest hundredth less than `minimumContrast` above the mat, took the glass weights'
    /// highlights and the lamp's light, once the auto-exposure had lifted the empty mat to grey, for a book. A picture
    /// whose edges are lighter than `emptyMatEdge` (a sheet filling it, another camera over a light table) is not the
    /// empty mat. Measured on an empty mat: its edges at 73, the lamp's band to 150.
    public static func showsEmptyMat(inGray gray: GrayImage, options: Options = Options()) -> Bool {
        guard gray.width >= 16, gray.height >= 16 else { return false }
        guard matAndBright(gray).mat <= options.emptyMatEdge else { return false }
        var sensitive = options
        sensitive.minimumContrast = options.emptyMatContrast
        sensitive.minimumArea = options.emptyMatArea
        sensitive.lightestFraction = options.emptyMatArea / 2
        sensitive.levelShare = 0
        sensitive.raiseLevelPastSoftRegions = true
        return findPaper(inGray: gray, options: sensitive) == nil
    }

    /// The same, on a photograph (reduced as `detect(in:)` reduces it).
    public static func showsEmptyMat(_ image: PixelImage, options: Options = Options()) -> Bool {
        showsEmptyMat(inGray: image.gray(downscaledBy: max(1, image.width / options.analysisWidth)), options: options)
    }

    /// For every column of a picture `width` wide, over the given rows: the level that `lightFraction` of its rows
    /// are at or under (with 0.85, the brightness it keeps in all but its lightest 15 % of rows), and the median.
    /// `row(y, &line)` writes the luma of row `y` into `line`.
    static func columnLevels(width: Int, rows: Range<Int>, lightFraction: Double,
                             row: (Int, inout [UInt8]) -> Void) -> (light: [Double], middle: [Double]) {
        guard width > 0, !rows.isEmpty else { return ([], []) }
        var counts = [UInt32](repeating: 0, count: width * 256)
        var line = [UInt8](repeating: 0, count: width)
        for y in rows {
            row(y, &line)
            counts.withUnsafeMutableBufferPointer { c in
                for x in 0..<width { c[x &* 256 &+ Int(line[x])] &+= 1 }
            }
        }
        let n = rows.count
        let lightRank = max(1, Int((Double(n) * lightFraction).rounded(.up))), middleRank = max(1, (n + 1) / 2)
        var light = [Double](repeating: 0, count: width), middle = [Double](repeating: 0, count: width)
        for x in 0..<width {
            var seen = 0, level = 0, gotMiddle = false
            while level < 256 {
                seen += Int(counts[x * 256 + level])
                if !gotMiddle && seen >= middleRank { middle[x] = Double(level); gotMiddle = true }
                if seen >= lightRank { light[x] = Double(level); break }
                level += 1
            }
        }
        return (light, middle)
    }

    /// The fold, from the profiles of `columnLevels`: the deepest narrow valley of `light` between 40 % and 60 % (by
    /// default) of the paper, moved to the darkest column of `middle` near it.
    static func gutter(light: [Double], middle: [Double], paperFrom x0: Int, to x1: Int, options: Options) -> Int? {
        let w = light.count
        guard x1 - x0 >= 8, w >= 8, middle.count == w else { return nil }
        let reach = max(3, Int(Double(w) * 0.006))
        let span = max(9, Int(Double(w) * 0.06))
        let narrow = movingAverage(light, width: reach)
        let wide = movingAverage(light, width: span)
        // The paper on either side of a column: the mean level from just past the valley to the end of the wide window.
        var prefix = [Double](repeating: 0, count: w + 1)
        for i in 0..<w { prefix[i + 1] = prefix[i] + light[i] }
        func shoulder(_ a: Int, _ b: Int) -> Double {
            let a = max(0, min(w - 1, a)), b = max(a, min(w - 1, b))
            return (prefix[b + 1] - prefix[a]) / Double(b - a + 1)
        }
        let lo = max(0, x0 + Int(Double(x1 - x0) * options.gutterWindow.lowerBound))
        let hi = min(w, max(lo + 1, x0 + Int(Double(x1 - x0) * options.gutterWindow.upperBound)))
        // A fold has paper on both sides: each side at least half as light as the paper (the level of the lightest
        // quarter of the paper's columns). The edge of a page printed black is dark on one side, and is passed over;
        // a cover darker than the leaves, like the inside back cover of the Cartilha, is still paper. When no such
        // valley is left (a page printed black up to the fold itself), every column is a candidate again.
        let columns = light[max(0, x0)..<min(w, x1)].sorted()
        let paperLevel = columns.isEmpty ? 0 : columns[columns.count * 3 / 4]
        func twoSided(_ x: Int) -> Bool {
            min(shoulder(x - span / 2, x - reach), shoulder(x + reach, x + span / 2)) >= 0.5 * paperLevel
        }
        var best = lo, bestValue = Double.infinity
        for x in lo..<hi where twoSided(x) {
            let valley = narrow[x] - wide[x]
            if valley < bestValue { bestValue = valley; best = x }
        }
        if bestValue > -0.02 * paperLevel {
            bestValue = .infinity
            for x in lo..<hi {
                let valley = narrow[x] - wide[x]
                if valley < bestValue { bestValue = valley; best = x }
            }
        }
        // The crease: the darkest column nearby, smoothed over 0.1 % of the width, and still inside the window.
        let fine = movingAverage(middle, width: max(3, Int(Double(w) * 0.001)))
        var crease = best
        for x in max(lo, best - reach)..<min(hi, best + reach + 1) where fine[x] < fine[crease] { crease = x }
        return crease
    }

    /// Centred moving average with the window clipped at the ends (like numpy's `convolve(..., "same")` divided
    /// by the number of samples actually inside the window).
    static func movingAverage(_ values: [Double], width: Int) -> [Double] {
        let n = values.count
        guard n > 0 else { return [] }
        var prefix = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { prefix[i + 1] = prefix[i] + values[i] }
        let before = (width - 1) / 2, after = width / 2
        var out = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let a = max(0, i - before), b = min(n - 1, i + after)
            out[i] = (prefix[b + 1] - prefix[a]) / Double(b - a + 1)
        }
        return out
    }

    /// The detection itself, in the coordinates of `gray`.
    ///
    /// The mat is measured where it surely is, along the edges of the picture; anything clearly brighter is the
    /// book. Dark areas inside the book (the drawing on a cover, a dark plate) are filled in, because the mat can
    /// only reach the book from the outside. The book is the largest region that is left; rows and columns at its
    /// ends that it covers less than three quarters (a ruler laid against it, narrower than the book) are taken off.
    public static func detect(inGray gray: GrayImage, expectGutter: Bool, options: Options = Options()) -> PageLayout? {
        guard let found = findPaper(inGray: gray, options: options) else { return nil }
        var layout = found.layout
        guard expectGutter else { return layout }

        // The gutter, on this (reduced) image: the same search as at full resolution.
        let p = layout.paper
        let w = gray.width
        let slant = foldSlant(tilt: layout.tiltDegrees, through: p.midY)
        let levels = columnLevels(width: w, rows: foldRows(top: p.minY, height: p.height, imageHeight: gray.height),
                                  lightFraction: options.foldLength) { y, line in
            let s = slant(y)
            for x in 0..<w { line[x] = gray[min(w - 1, max(0, x + s)), y] }
        }
        guard let g = gutter(light: levels.light, middle: levels.middle, paperFrom: Int(p.minX), to: Int(p.maxX),
                             options: options) else { return layout }
        layout.gutterX = Double(g)
        if let pages = found.pages(gutter: g, coverage: options.coverage) {
            layout.leftPage = pages.left
            layout.rightPage = pages.right
        }
        return layout
    }

    /// The paper found on a picture, with the region the mat does not reach, on which the pages are measured.
    struct Paper {
        var layout: PageLayout
        let width: Int, height: Int
        /// Whether each pixel belongs to the book.
        let inside: [Bool]
        /// The book's box, rows and columns inclusive (`layout.paper` in whole pixels).
        let x0: Int, x1: Int, y0: Int, y1: Int
        /// How sharply its outline stands out from the mat (`edgeStep(of:in:)`), in grey levels.
        let edgeStep: Double
        /// When something stood out beyond the book's sides (`standingOut`): its two sides, by row, and how near a
        /// side the paper's edge lies. A page then takes rows above or below the box only while its outer edge lies
        /// on the side: a glass lying over a corner, past the top or the bottom of the book, is not a cover larger
        /// than the block (without this, the left page of c0014, c0024 and c0027 grew 42 px into a glass).
        var sides: (left: (Int) -> Double, right: (Int) -> Double, near: Double)? = nil
        /// Whether the lamp's light on the mat is joined to it (`softEnds`): rows of it at its ends, taken off or too
        /// many to take off, or sides too soft to tell. For the cut, the paper is then looked for above that light
        /// (`clearOfTheLamp`).
        var lampLight = false
        /// Every pixel of the region the paper was found in, as the mat left it, before anything was taken off it
        /// (`inside` is what was kept), and the rows of it that were kept: without a ruler's, and without those
        /// `softEnds` took off for the lamp's light.
        var region: [Bool] = []
        var rows = 0...0

        /// Each page's own box, from the fold at `g` out, in the coordinates of the picture.
        ///
        /// The book's box is that of the block of leaves: rows covered by only one page are left out of it. A page
        /// takes the rows above and below that box while there is paper at its outer edge (the outer twentieth of the
        /// page), up to a tenth of its height: a sheet larger than the block, a cover, is held at the spine and sticks
        /// out most at its outer corners, while a ruler laid against the book lies across its middle (on the 1900
        /// journal, about half of each page) and stays out. The page's outer edge then moves out while the column is
        /// paper over `coverage` of the page's height, as for the book's box. A page never ends up smaller than its
        /// half of the book's box.
        func pages(gutter g: Int, coverage: Double) -> (left: CGRect, right: CGRect)? {
            guard g - x0 >= 8, x1 - g >= 8 else { return nil }
            let limit = max(1, (y1 - y0) / 10)
            func page(from a: Int, to b: Int, outerOnTheLeft: Bool) -> CGRect {
                let z = max(2, (b - a) / 20)
                let edge = outerOnTheLeft ? a..<(a + z) : (b - z + 1)..<(b + 1)
                func paperAtTheEdge(_ y: Int) -> Bool {
                    guard edge.contains(where: { inside[y * width + $0] }) else { return false }
                    guard let sides else { return true }
                    let row = (0..<width).filter { inside[y * width + $0] }
                    guard let end = outerOnTheLeft ? row.first : row.last else { return false }
                    return abs(Double(end) - (outerOnTheLeft ? sides.left(y) : sides.right(y))) <= sides.near
                }
                var top = y0, bottom = y1
                while top > 0, y0 - top < limit, paperAtTheEdge(top - 1) { top -= 1 }
                while bottom < height - 1, bottom - y1 < limit, paperAtTheEdge(bottom + 1) { bottom += 1 }
                func cover(_ x: Int) -> Double {
                    var n = 0
                    for y in top...bottom where inside[y * width + x] { n += 1 }
                    return Double(n) / Double(bottom - top + 1)
                }
                var first = a, last = b
                if outerOnTheLeft {
                    while first > 0, a - first < limit, cover(first - 1) >= coverage { first -= 1 }
                } else {
                    while last < width - 1, last - b < limit, cover(last + 1) >= coverage { last += 1 }
                }
                return CGRect(x: first, y: top, width: last - first, height: bottom - top)
            }
            return (page(from: x0, to: g, outerOnTheLeft: true), page(from: g, to: x1, outerOnTheLeft: false))
        }
    }

    /// The paper on `gray`, with its tilt and its outline as it lies (see `detect(inGray:)`).
    ///
    /// For the cut (`detect`), the region found at the first level, as it always was. For the question whether there is
    /// a book on the mat at all (`showsEmptyMat`, with `Options.raiseLevelPastSoftRegions`), its edge must also stand out
    /// sharply from the mat (`edgeStep`, `Options.minimumEdgeStep`, or three sides once moved to where they are sharpest,
    /// `snappedSides`). When the book is lifted away, the scanner's auto-exposure brightens the empty mat until the
    /// lamp's light on it, a broad soft band down the middle, rises above the level, and the band passed for paper: Auto
    /// photographed the empty mat (on such a frame the band's edge rises 5 grey levels over 2 % of the width, the edge
    /// of a page 100 to 180). A region with a soft edge is light on the mat: the level is
    /// raised past it, because a dark cover lying in that light makes one region with it (the cover's edge is sharp, the
    /// band's is not), and the search goes on until the region left is too small. The cut keeps the first region: raised
    /// past a pale book on a light surface, whose edge is soft too, the level left a strip of it (3 of 6 such books
    /// were cut worse than in 0.2.1, one to a strip of 245 px). It leaves the first region only for a paper with sharp
    /// sides found above the lamp's light, when that light is joined to the first (`clearOfTheLamp`).
    static func findPaper(inGray gray: GrayImage, options: Options) -> Paper? {
        guard gray.width >= 16, gray.height >= 16 else { return nil }
        let (mat, bright) = matAndBright(gray, lightest: options.lightestFraction)
        guard bright - mat >= options.minimumContrast else { return nil }
        var level = min(250, mat + max(18, options.levelShare * (bright - mat)))
        let rise = max(8, 0.1 * (bright - mat))
        guard options.raiseLevelPastSoftRegions else {
            guard level < bright else { return nil }
            return clearOfTheLamp(paper(inGray: gray, level: UInt8(level), options: options), in: gray, above: level,
                                  by: rise, under: (mat + bright) / 2, options: options)
        }
        while level < bright {
            guard let found = paper(inGray: gray, level: UInt8(level), options: options) else { return nil }
            if found.edgeStep >= options.minimumEdgeStep { return found }
            // Only a large region, lighter inside than out: a glass weight at the picture's edge is small, and hollow.
            let box = found.layout.paper
            if box.width * box.height >= options.snapArea * Double(gray.width * gray.height), found.edgeStep > 0,
               snappedSides(of: box, in: gray, options: options) >= 3 { return found }
            level += rise
        }
        return nil
    }

    /// For the cut: `first`, the paper found at the first level, or the paper found above the lamp's light.
    ///
    /// The first level is the mat's, measured at the edges of the picture, plus `levelShare` of the way to the paper:
    /// low, so that a dark cover is paper. A lamp beside the scanner lights a band of the mat to about that very level
    /// (around a cover of «Cultura do Tomateiro»: the mat at 20, the first level at 39 to 43, the band at 40 to 55), so
    /// the band joins the paper's region, and how much of it does changes with a single grey level. `softEnds` takes
    /// the band off by whole rows, which is right for a paper lying straight and not otherwise:
    ///
    /// - on a tilted paper, the rows between its two upper corners are part band and part paper, and stay: the outline
    ///   kept a wedge of lit mat above the top edge, a quarter of the paper's width times the tangent of the tilt (the
    ///   cut 26 px off at 5°, 47 at 10°, 85 at 20°), and the band running down one side bent the tilt of the live
    ///   outline (2.2° for a cover lying at 3.7°, a corner 55 px off);
    /// - when the band runs along both ends of the paper's rows, `softEnds` cannot tell the paper's own sides, and when
    ///   it would take off more than half the rows it takes off none: the box was the band's, 660 px off, or the
    ///   paper's, by one grey level (the same photograph through another JPEG decoder).
    ///
    /// Above the band, the region is the paper alone. So when `softEnds` found the lamp's light on the first region
    /// (`Paper.lampLight`), or no paper could be made of the first level's region, the level is raised by `rise` at a
    /// time until a paper is found with sharp sides and no such light, under `ceiling` (half way from the mat to the
    /// paper: the lamp's light is nearer the mat). That paper is the answer when it lies tilted (`straightTilt`), or
    /// when the first one is not the same paper (a corner more than 3 pixels from its own, in x or in y). A paper lying
    /// straight that the higher level confirms stays as the first level found it, to the pixel: its edge is a pixel or
    /// two further out there (0 to 2.3 pixels on the 47 outlines of real photographs where both were
    /// found; 3 to 95 where the first was wrong). With no such paper above (a dark cover, which is below the higher
    /// level; a pale book on a light surface, whose strip has soft sides too) the first stays, as before. What is
    /// found above must be part of the first region, not something else lying on the mat. It must not have taken back
    /// the light `softEnds` took off the first one (`takesTheLightBack`). And what the higher level took off must be
    /// light, not paper (`onlyLight(beyond:of:in:options:)`): the darker half of a cover, or one page of a book that a
    /// higher level splits at its fold, would otherwise pass for the whole.
    static func clearOfTheLamp(_ first: Paper?, in gray: GrayImage, above level: Double, by rise: Double,
                               under ceiling: Double, options: Options) -> Paper? {
        if let first, !first.lampLight { return first }
        var level = level + rise
        var clear: Paper?
        while clear == nil, level < ceiling, let found = paper(inGray: gray, level: UInt8(level), options: options) {
            let light = found.lampLight || (first.map { takesTheLightBack(found, from: $0, in: gray, dim: ceiling) } ?? false)
            if light { level += rise } else { clear = found }
        }
        guard let clear else { return first }
        guard let first else { return clear }
        // Part of the first region: its middle lies in it.
        guard first.region[(clear.y0 + clear.y1) / 2 * first.width + (clear.x0 + clear.x1) / 2] else { return first }
        let straight = max(abs(first.layout.tiltDegrees ?? 0), abs(clear.layout.tiltDegrees ?? 0)) < options.straightTilt
        let same = zip(first.layout.corners.points, clear.layout.corners.points).allSatisfy {
            abs($0.x - $1.x) <= 3 && abs($0.y - $1.y) <= 3
        }
        if straight && same { return first }
        return onlyLight(beyond: clear, of: first, in: gray, options: options) ? clear : first
    }

    /// Whether `found`, a paper found at a higher level, still has rows of the lamp's light that `softEnds` took off
    /// `first`.
    ///
    /// At a higher level the band's rows can be sharp enough at their ends to stay: above a dark cover, whose own sides
    /// stand out by little, `softEnds` calls soft only what steps by less than `minimumEdgeStep`, and nearer its
    /// middle the band steps by more (a dark cover of «A Horta Familiar» turned by 4°: found whole at the first level,
    /// and with the band back in its outline, to the top of the picture, at the next). The rows the first paper lost
    /// that are its own (the tip of a tilted paper's corner goes with the band's rows) are paper from end to end at
    /// the higher level; the band's are nearer the mat than the paper (`dim`: half way between them, as in
    /// `softEnds`). Three such rows: the light is still there.
    static func takesTheLightBack(_ found: Paper, from first: Paper, in gray: GrayImage, dim: Double) -> Bool {
        let w = found.width
        var rows = 0
        for y in found.rows where !first.rows.contains(y) {
            var a = -1, b = -1
            for x in 0..<w where found.inside[y * w + x] {
                if a < 0 { a = x }
                b = x
            }
            guard a >= 0 else { continue }
            var sum = 0
            for x in a...b { sum += Int(gray[x, y]) }
            if Double(sum) / Double(b - a + 1) < dim { rows += 1 }
        }
        return rows >= 3
    }

    /// Whether what the region of `first` has beyond the paper `clear`, found in it at a higher level, is the lamp's
    /// light on the mat and not paper: beyond no side of `clear` is there a straight edge parallel to it.
    ///
    /// The lamp's light fades into the mat; a paper's edge is a step, however dark the paper, and it runs parallel to
    /// the side of what is left of it. The darker lower half of an album's cover is under the higher level, and so is
    /// one page of an open book when the fold between its pages is: both come off the region with the light, and
    /// what is left has sharp sides. So, out from each side of `clear` along its normal (from the points `sideSteps`
    /// measures it on), pixel by pixel while at least half those points are still in the region of `first` (the
    /// region as the mat left it: the rows `softEnds` took off for light may be a dark part of the paper, which is
    /// what is being asked): from 5 pixels out, the median over those points of the level there minus the level 5
    /// pixels further out. A median of `minimumEdgeStep` at any distance is an edge of the paper beyond that side.
    /// The median along the side, because the mat has a grain: between two single pixels, 5 apart, it differs by 12
    /// levels somewhere along most ways out. Measured: 4 levels at most beyond a cover at 50 tilts with the lamp's
    /// light joined to it, the first level moved by up to 3 grey levels either way; 14 to 28 on covers drawn with a
    /// darker lower half beside lamps of three strengths; 28 to 210 where a higher level took off half an album's
    /// cover, a page of an open book or most of a pale book, on 136 real photographs. A page printed black
    /// to its edge has no step against the black mat (0), and passes for light: the other conditions keep it.
    static func onlyLight(beyond clear: Paper, of first: Paper, in gray: GrayImage, options: Options) -> Bool {
        let w = first.width, h = first.height
        let p = clear.layout.corners.points
        let cx = p.map { Double($0.x) }.reduce(0, +) / 4, cy = p.map { Double($0.y) }.reduce(0, +) / 4
        func pixel(_ x: Double, _ y: Double) -> Int? {
            let ix = Int(x.rounded()), iy = Int(y.rounded())
            return ix >= 0 && iy >= 0 && ix < w && iy < h ? iy * w + ix : nil
        }
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4]
            let len = hypot(Double(b.x - a.x), Double(b.y - a.y))
            guard len >= 4 else { continue }
            // The normal of the side, pointing away from the paper's centre.
            var nx = -Double(b.y - a.y) / len, ny = Double(b.x - a.x) / len
            if nx * (Double(a.x + b.x) / 2 - cx) + ny * (Double(a.y + b.y) / 2 - cy) < 0 { nx = -nx; ny = -ny }
            let n = Int(len)
            let points = ((n / 10)..<max(n / 10 + 1, n - n / 10)).map { j -> (x: Double, y: Double) in
                let t = Double(j) / Double(n)
                return (Double(a.x) + Double(b.x - a.x) * t, Double(a.y) + Double(b.y - a.y) * t)
            }
            var going = [Bool](repeating: true, count: points.count)
            var d = 1.0
            while true {
                var steps: [Double] = [], still = 0
                for (k, q) in points.enumerated() where going[k] {
                    guard let here = pixel(q.x + nx * d, q.y + ny * d), first.region[here] else { going[k] = false; continue }
                    still += 1
                    if d >= 5, let further = pixel(q.x + nx * (d + 5), q.y + ny * (d + 5)) {
                        steps.append(Double(gray.data[here]) - Double(gray.data[further]))
                    }
                }
                guard 2 * still >= points.count else { break }
                if 2 * steps.count >= points.count {
                    steps.sort()
                    if steps[steps.count / 2] >= options.minimumEdgeStep { return false }
                }
                d += 1
            }
        }
        return true
    }

    /// The level of the mat, the median of a band 3 % wide along the four edges, and the level that the lightest
    /// part of the picture reaches (5 % of it by default).
    static func matAndBright(_ gray: GrayImage, lightest: Double = 0.05) -> (mat: Double, bright: Double) {
        let w = gray.width, h = gray.height
        let band = max(1, min(w, h) * 3 / 100)
        var border: [UInt8] = []
        border.reserveCapacity(2 * band * (w + h))
        for y in 0..<h {
            for x in 0..<w where x < band || x >= w - band || y < band || y >= h - band { border.append(gray[x, y]) }
        }
        border.sort()
        var all = gray.data
        all.sort()
        // As `count * 95 / 100` for 5 %, whatever the rounding of 0.95.
        let index = min(all.count - 1, Int(Double(all.count) * (1 - lightest) + 1e-6))
        return (Double(border[border.count / 2]), Double(all[index]))
    }

    /// How sharply the paper outlined by `corners` stands out from what is around it: along its four sides, but a tenth
    /// at each end of each, the median of the level 1 % of the picture's width inside the side minus the level as far
    /// outside it (points outside the picture are left out). Grey levels; about 0 when there is no edge there.
    static func edgeStep(of corners: Quad, in gray: GrayImage) -> Double {
        let all = sideSteps(of: corners, in: gray).flatMap { $0 }.sorted()
        return all.isEmpty ? 0 : all[all.count / 2]
    }

    /// The same steps, side by side (top, right, bottom, left as the corners go): a side outside the picture has none.
    static func sideSteps(of corners: Quad, in gray: GrayImage) -> [[Double]] {
        let w = gray.width, h = gray.height
        let k = max(2.0, (Double(w) * 0.01).rounded())
        let p = corners.points
        let cx = p.map { Double($0.x) }.reduce(0, +) / 4, cy = p.map { Double($0.y) }.reduce(0, +) / 4
        var sides: [[Double]] = []
        for i in 0..<4 {
            var steps: [Double] = []
            defer { sides.append(steps) }
            let a = p[i], b = p[(i + 1) % 4]
            let len = hypot(Double(b.x - a.x), Double(b.y - a.y))
            guard len >= 4 else { continue }
            // The normal of the side, pointing away from the paper's centre.
            var nx = -Double(b.y - a.y) / len, ny = Double(b.x - a.x) / len
            let mx = Double(a.x + b.x) / 2, my = Double(a.y + b.y) / 2
            if nx * (mx - cx) + ny * (my - cy) < 0 { nx = -nx; ny = -ny }
            let n = Int(len)
            for j in (n / 10)..<max(n / 10 + 1, n - n / 10) {
                let t = Double(j) / Double(n)
                let x = Double(a.x) + Double(b.x - a.x) * t, y = Double(a.y) + Double(b.y - a.y) * t
                let ix = Int((x - nx * k).rounded()), iy = Int((y - ny * k).rounded())
                let ox = Int((x + nx * k).rounded()), oy = Int((y + ny * k).rounded())
                guard ix >= 0, iy >= 0, ix < w, iy < h, ox >= 0, oy >= 0, ox < w, oy < h else { continue }
                steps.append(Double(gray[ix, iy]) - Double(gray[ox, oy]))
            }
        }
        return sides
    }

    /// How many sides of `box` stand out sharply once each is moved in or out, up to 30 % of the box across it, to where
    /// its step is highest: the median, along the side but a tenth at each end, of the level 1 % of the picture's width
    /// inside minus the level as far outside, at least `minimumEdgeStep` and `minimumEdgeRatio` of the level outside.
    /// A side with too few points inside the picture does not count.
    static func snappedSides(of box: CGRect, in gray: GrayImage, options: Options) -> Int {
        let w = gray.width, h = gray.height
        let k = max(2, Int((Double(w) * 0.01).rounded()))
        let x0 = Int(box.minX), x1 = Int(box.maxX), y0 = Int(box.minY), y1 = Int(box.maxY)
        guard x1 - x0 >= 8, y1 - y0 >= 8 else { return 0 }
        // Each side: where it lies, which way is inside, what it runs along, whether it is upright, the box across it.
        let sides: [(at: Int, inward: Int, along: ClosedRange<Int>, upright: Bool, across: Int)] = [
            (y0, 1, x0...x1, false, y1 - y0), (x1, -1, y0...y1, true, x1 - x0),
            (y1, -1, x0...x1, false, y1 - y0), (x0, 1, y0...y1, true, x1 - x0)]
        var sharp = 0
        var steps: [Double] = [], outside: [Double] = []
        for side in sides {
            let reach = max(3, Int(0.3 * Double(side.across)))
            let n = side.along.count, a0 = side.along.lowerBound + n / 10, a1 = side.along.upperBound - n / 10
            guard a1 > a0 else { continue }
            var found = false
            for d in -reach...reach where !found {
                let p = side.at + d
                steps.removeAll(keepingCapacity: true); outside.removeAll(keepingCapacity: true)
                for t in a0...a1 {
                    let (ix, iy, ox, oy) = side.upright ? (p + side.inward * k, t, p - side.inward * k, t)
                        : (t, p + side.inward * k, t, p - side.inward * k)
                    guard ix >= 0, iy >= 0, ix < w, iy < h, ox >= 0, oy >= 0, ox < w, oy < h else { continue }
                    steps.append(Double(gray[ix, iy]) - Double(gray[ox, oy]))
                    outside.append(Double(gray[ox, oy]))
                }
                guard steps.count > n / 2 else { continue }
                steps.sort(); outside.sort()
                let step = steps[steps.count / 2], out = outside[outside.count / 2]
                found = step >= options.minimumEdgeStep && step >= options.minimumEdgeRatio * max(1, out)
            }
            if found { sharp += 1 }
        }
        return sharp
    }

    /// The paper the mat surrounds, with everything at or below `level` taken for the mat (see `findPaper`): the largest
    /// region the mat does not reach. For the cut, when that region's edge is soft and a smaller one's is sharp, the
    /// smaller one: a booklet lying beside the lamp's light, which is larger and soft (0.2.1 cut the light). When no
    /// region is sharp, the largest, as always (a pale book on a light surface). The question whether there is a book (`Options.raiseLevelPastSoftRegions`) looks at the largest only.
    static func paper(inGray gray: GrayImage, level: UInt8, options: Options) -> Paper? {
        let w = gray.width, h = gray.height
        let (labels, sizes) = regions(inGray: gray, level: level)
        let candidates = sizes.filter { Double($0.value) / Double(w * h) > options.minimumArea }
            .sorted { $0.value > $1.value || ($0.value == $1.value && $0.key < $1.key) }
        guard let largest = candidates.first,
              let first = paper(of: largest.key, size: largest.value, labels: labels, in: gray, options: options) else { return nil }
        guard !options.raiseLevelPastSoftRegions, first.edgeStep < options.minimumEdgeStep else { return first }
        for other in candidates.dropFirst() {
            if let sharp = paper(of: other.key, size: other.value, labels: labels, in: gray, options: options),
               sharp.edgeStep >= options.minimumEdgeStep { return sharp }
        }
        return first
    }

    /// Everything the mat cannot reach from the edges of the picture (a flood fill over what is at or below `level`),
    /// in connected regions: each pixel's region (0 for the mat), and each region's size.
    static func regions(inGray gray: GrayImage, level: UInt8) -> (labels: [Int32], sizes: [Int32: Int]) {
        let w = gray.width, h = gray.height
        var reached = [Bool](repeating: false, count: w * h)
        var stack: [Int] = []
        stack.reserveCapacity(w * h / 4)
        func push(_ x: Int, _ y: Int) {
            let i = y * w + x
            if !reached[i] && gray.data[i] <= level { reached[i] = true; stack.append(i) }
        }
        for x in 0..<w { push(x, 0); push(x, h - 1) }
        for y in 0..<h { push(0, y); push(w - 1, y) }
        while let i = stack.popLast() {
            let x = i % w, y = i / w
            if x > 0 { push(x - 1, y) }
            if x + 1 < w { push(x + 1, y) }
            if y > 0 { push(x, y - 1) }
            if y + 1 < h { push(x, y + 1) }
        }
        var label = [Int32](repeating: 0, count: w * h)
        var sizes: [Int32: Int] = [:]
        var current: Int32 = 0
        for start in 0..<(w * h) where !reached[start] && label[start] == 0 {
            current += 1
            var size = 0
            stack.append(start)
            label[start] = current
            while let i = stack.popLast() {
                size += 1
                let x = i % w, y = i / w
                if x > 0, !reached[i - 1], label[i - 1] == 0 { label[i - 1] = current; stack.append(i - 1) }
                if x + 1 < w, !reached[i + 1], label[i + 1] == 0 { label[i + 1] = current; stack.append(i + 1) }
                if y > 0, !reached[i - w], label[i - w] == 0 { label[i - w] = current; stack.append(i - w) }
                if y + 1 < h, !reached[i + w], label[i + w] == 0 { label[i + w] = current; stack.append(i + w) }
            }
            sizes[current] = size
        }
        return (label, sizes)
    }

    /// The paper of region `target` (`size` pixels) of `labels`: its box, tilt and outline (see `detect(inGray:)`).
    static func paper(of target: Int32, size: Int, labels: [Int32], in gray: GrayImage, options: Options) -> Paper? {
        let w = gray.width, h = gray.height
        var label = labels
        let bestLabel = target
        var bestSize = size

        // Its bounding box, then the thin ends taken off. The rows of a ruler laid against its top or its bottom are
        // not paper: left out of the box and of the pages (the outline of a tilted book trims them itself).
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for y in 0..<h {
            for x in 0..<w where label[y * w + x] == bestLabel {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        let whole = (x0: x0, x1: x1, y0: y0, y1: y1)
        var paperRows = whole.y0...whole.y1
        var first = [Int](repeating: -1, count: y1 - y0 + 1), last = first
        for y in y0...y1 {
            for x in x0...x1 where label[y * w + x] == bestLabel {
                if first[y - y0] < 0 { first[y - y0] = x }
                last[y - y0] = x
            }
        }
        let ruler = rulerBands(first: first, last: last)
        if ruler.top > 0 || ruler.bottom > 0 {
            let rows = (whole.y0 + ruler.top)...(whole.y1 - ruler.bottom)
            x0 = first[(rows.lowerBound - whole.y0)...(rows.upperBound - whole.y0)].min()!
            x1 = last[(rows.lowerBound - whole.y0)...(rows.upperBound - whole.y0)].max()!
            y0 = rows.lowerBound; y1 = rows.upperBound
            paperRows = rows
        }
        // The lamp's light on the mat, joined to the top or the bottom of the paper, is not paper either: those rows
        // are taken off the region (see `softEnds`), so that neither the box nor the outline nor the tilt takes them in.
        let soft = softEnds(first: Array(first[(paperRows.lowerBound - whole.y0)...(paperRows.upperBound - whole.y0)]),
                            last: Array(last[(paperRows.lowerBound - whole.y0)...(paperRows.upperBound - whole.y0)]),
                            from: paperRows.lowerBound, in: gray, options: options)
        if soft.top > 0 || soft.bottom > 0 {
            let rows = (paperRows.lowerBound + soft.top)...(paperRows.upperBound - soft.bottom)
            for y in paperRows where !rows.contains(y) {
                for x in whole.x0...whole.x1 where label[y * w + x] == bestLabel { label[y * w + x] = 0; bestSize -= 1 }
            }
            let kept = (rows.lowerBound - whole.y0)...(rows.upperBound - whole.y0)
            x0 = first[kept].filter { $0 >= 0 }.min() ?? x0
            x1 = last[kept].max() ?? x1
            y0 = rows.lowerBound; y1 = rows.upperBound
            paperRows = rows
        }
        // Things lying against the book's sides, such as glass weights, are not paper: what stands out beyond a side
        // is taken off the region (see `standingOut`), and those rows do not measure the tilt.
        let out = standingOut(first: Array(first[(paperRows.lowerBound - whole.y0)...(paperRows.upperBound - whole.y0)]),
                              last: Array(last[(paperRows.lowerBound - whole.y0)...(paperRows.upperBound - whole.y0)]))
        // The outline of a tilted book is found on the region as it was (`turnedBox` takes off by itself what covers few
        // rows or columns, and a ruler): cut at the sides, the rows of a ruler wider than the paper just past its
        // band would no longer stand out on both sides, and would stay on top of the outline.
        let uncut = out == nil ? nil : label
        if let out {
            x0 = w; x1 = -1; y0 = h; y1 = -1
            for y in paperRows {
                let k = y - paperRows.lowerBound
                let a = Int(out.left.at(k) - out.reach), b = Int(out.right.at(k) + out.reach)
                for x in whole.x0...whole.x1 where label[y * w + x] == bestLabel {
                    if x < a || x > b { label[y * w + x] = 0; bestSize -= 1; continue }
                    x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                }
            }
            guard x1 - x0 >= 8, y1 - y0 >= 8 else { return nil }
        }
        func rowCover(_ y: Int) -> Double {
            var n = 0
            for x in x0...x1 where label[y * w + x] == bestLabel { n += 1 }
            return Double(n) / Double(x1 - x0 + 1)
        }
        func columnCover(_ x: Int) -> Double {
            var n = 0
            for y in y0...y1 where label[y * w + x] == bestLabel { n += 1 }
            return Double(n) / Double(y1 - y0 + 1)
        }
        let minimum = options.coverage
        let untrimmed = (x0: x0, x1: x1, y0: y0, y1: y1)
        while y0 < y1 && rowCover(y0) < minimum { y0 += 1 }
        while y1 > y0 && rowCover(y1) < minimum { y1 -= 1 }
        while x0 < x1 && columnCover(x0) < minimum { x0 += 1 }
        while x1 > x0 && columnCover(x1) < minimum { x1 -= 1 }
        // A paper turned far from straight covers no row of its upright box to three quarters: a row crosses it over
        // its width divided by the cosine of the turn, and the box is its width times the cosine plus its height times
        // the sine (a cover of 1220 × 1880 px: 76 % at 15°, 73 % at 20°, 71 % at 30°). Its box lost every row, or kept a
        // strip: no paper, and so «the empty mat» for a cover lying at 20°, or a strip taken for an open book. When
        // more than half the box goes that way and the sides say the paper is turned (`turnedTilt`), the paper is
        // measured along its own sides instead: the box as it was, the tilt of the sides, and below, as for any tilted
        // paper, the outline along them (`turnedBox`, which takes the thin ends off by itself).
        var turned: Double?
        if 2 * (x1 - x0) < untrimmed.x1 - untrimmed.x0 || 2 * (y1 - y0) < untrimmed.y1 - untrimmed.y0,
           let along = tiltAlongTheSides(first: Array(first[(paperRows.lowerBound - whole.y0)...(paperRows.upperBound - whole.y0)]),
                                         last: Array(last[(paperRows.lowerBound - whole.y0)...(paperRows.upperBound - whole.y0)])),
           abs(along) >= options.turnedTilt {
            turned = along
            (x0, x1, y0, y1) = untrimmed
        }
        guard x1 - x0 >= 8, y1 - y0 >= 8 else { return nil }

        var paper = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        // The tilt, from the two sides of the book: in each row of the middle of the paper, where the paper begins
        // and ends. Its top and bottom are left out, where a ruler lies against the book and where the rows that
        // a tilted book covers only in part were taken off the box.
        var left: [CGPoint] = [], right: [CGPoint] = []
        let skip = (y1 - y0) / 10
        for y in (y0 + skip)...max(y0 + skip, y1 - skip) where turned == nil {
            var first = -1, last = -1
            for x in 0..<w where label[y * w + x] == bestLabel {
                if first < 0 { first = x }
                last = x
            }
            guard first >= 0 else { continue }
            let k = y - paperRows.lowerBound
            if out?.followsLeft(k, first) ?? true { left.append(CGPoint(x: first, y: y)) }
            if out?.followsRight(k, last) ?? true { right.append(CGPoint(x: last, y: y)) }
        }
        let tilt = turned ?? sideAngle(left, right)
        // The paper as it lies, when it lies tilted: the same box, found along the paper's own sides.
        var outline: Quad?
        if let tilt, abs(tilt) >= 0.2 {
            func box(_ labels: [Int32]) -> Quad? {
                var region: [(Int, Int)] = []
                region.reserveCapacity(bestSize)
                for y in whole.y0...whole.y1 {
                    for x in whole.x0...whole.x1 where labels[y * w + x] == bestLabel { region.append((x, y)) }
                }
                return turnedBox(of: region, degrees: tilt, centre: CGPoint(x: paper.midX, y: paper.midY), coverage: minimum)
            }
            // With something taken off the sides, the outline on the region as it was and as it is now, and the smaller
            // of the two: what lies beside the book only ever adds to it. Two glasses on one side cover three quarters
            // of its height, and stay in an outline of the whole region (455 px); a ruler
            // wider than the paper, its ends cut at the sides, would stay in the other.
            outline = box(label)
            if let uncut, let whole = box(uncut), let cut = outline {
                func area(_ q: Quad) -> Double {
                    let p = q.points
                    return abs(zip(p, p.dropFirst() + [p[0]]).reduce(0.0) { $0 + $1.0.x * $1.1.y - $1.1.x * $1.0.y }) / 2
                }
                if area(whole) < area(cut) { outline = whole }
            }
        }
        if turned != nil {
            // Its box: the upright one around the outline, inside the picture.
            guard let p = outline?.points else { return nil }
            x0 = max(0, Int(p.map(\.x).min()!.rounded(.down))); x1 = min(w - 1, Int(p.map(\.x).max()!.rounded(.up)))
            y0 = max(0, Int(p.map(\.y).min()!.rounded(.down))); y1 = min(h - 1, Int(p.map(\.y).max()!.rounded(.up)))
            paper = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
        var inside = [Bool](repeating: false, count: w * h)
        for i in 0..<(w * h) where label[i] == bestLabel && paperRows.contains(i / w) { inside[i] = true }
        let layout = PageLayout(paper: paper, tiltDegrees: tilt, outline: outline)
        var found = Paper(layout: layout, width: w, height: h, inside: inside, x0: x0, x1: x1, y0: y0, y1: y1,
                          edgeStep: edgeStep(of: layout.corners, in: gray))
        found.lampLight = soft.light
        found.region = labels.map { $0 == target }
        found.rows = paperRows
        if let out {
            let from = paperRows.lowerBound, near = max(2, 2 * out.near)
            found.sides = ({ out.left.at($0 - from) }, { out.right.at($0 - from) }, near)
        }
        return found
    }

    /// How many rows at the top and at the bottom of a region are the lamp's light on the mat, not paper, from where
    /// each row of the region begins (`first`) and ends (`last`), from top to bottom, the first of them row `y0` of `gray`.
    ///
    /// A lamp beside the scanner lights a broad, soft band of the mat. When it reaches the book and is lighter than the
    /// level the mat is cut at, it joins the paper's region: on the Cartilha do Lavrador nº 11, a darker cover (its
    /// lightest twentieth at 183, where the earlier covers reached 224 to 234) put that level at 43, under the band
    /// (50 to 60) that ran from the cover's top to the top of the picture, and the outline went up to the edge of the
    /// picture, tilted by the band's sides, in the live view and in the cut. The band's edge is soft: across it the
    /// mat rises a few grey levels; the paper's edge rises 100 and more. So a row whose ends are both soft, 1 % of the
    /// picture's width inside against as far outside (under `minimumEdgeStep`, and under a quarter of the paper's own
    /// sides), is light on the mat; the rows at either end of the region that are, up to the first two sharp rows in a
    /// row, are taken off when they are at least a fiftieth of the rows and nearer the mat beside the paper than the
    /// paper itself, in their mean level (the band 50 to 60, the mat 18, the cover's rows 150 and more). Only when the
    /// paper's own sides are sharp (the median over the middle half of the rows, three times `minimumEdgeStep`): a pale
    /// book on a light surface stays as it was. Never more than half the rows, both ends together. A row whose ends
    /// reach the sides of the picture cannot be measured, and stops the count. The earlier covers had the band joined
    /// too, narrower than the cover: the rows covered less than `coverage` took it off, as they still do.
    ///
    /// `light`: whether the lamp's light is on this region, as far as rows can tell: rows of it at its ends, whether
    /// they were taken off or were more than half the rows, or sides too soft to be a paper's (the band running along
    /// both ends of the paper's rows, or a pale book). For the cut the paper is then looked for above that light
    /// (`clearOfTheLamp`), which is how a tilted paper is rid of it.
    static func softEnds(first: [Int], last: [Int], from y0: Int, in gray: GrayImage,
                         options: Options) -> (top: Int, bottom: Int, light: Bool) {
        let n = first.count
        guard n >= 20, last.count == n else { return (0, 0, false) }
        let w = gray.width
        let k = max(2, Int((Double(w) * 0.01).rounded()))
        // The sharper of the row's two ends; inside, the row's middle when the row is narrower than twice `k`. And
        // the level just outside the row, and the row's mean level from end to end.
        var outside = [Double](repeating: .nan, count: n), level = [Double](repeating: .nan, count: n)
        func step(_ i: Int) -> Double? {
            let a = first[i], b = last[i], y = y0 + i
            guard a >= 0, b >= a, y >= 0, y < gray.height else { return nil }
            var sum = 0
            for x in a...b { sum += Int(gray[x, y]) }
            level[i] = Double(sum) / Double(b - a + 1)
            let middle = (a + b) / 2
            var sharpest: Double?
            if a - k >= 0 {
                sharpest = Double(gray[min(a + k, middle), y]) - Double(gray[a - k, y])
                outside[i] = Double(gray[a - k, y])
            }
            if b + k < w {
                sharpest = max(sharpest ?? -.infinity, Double(gray[max(b - k, middle), y]) - Double(gray[b + k, y]))
                outside[i] = outside[i].isNaN ? Double(gray[b + k, y]) : min(outside[i], Double(gray[b + k, y]))
            }
            return sharpest
        }
        let steps = (0..<n).map(step)
        let rows = (n / 4)..<(n - n / 4)
        func median(_ values: ArraySlice<Double>) -> Double? {
            let v = values.filter { !$0.isNaN }.sorted()
            return v.isEmpty ? nil : v[v.count / 2]
        }
        guard let sides = median(steps[rows].map { $0 ?? .nan }[...]) else { return (0, 0, false) }
        guard sides >= 3 * options.minimumEdgeStep, let paper = median(level[rows]), let mat = median(outside[rows])
        else { return (0, 0, true) }
        // Soft: under `minimumEdgeStep`, or under a quarter of the paper's own sides (where the band meets the paper,
        // its last rows rise a little more, 12 to 34 levels, against 150 to 180 at the cover's edge). And lamp's light,
        // nearer the mat than the paper: the bottom of a pale book's pages, soft at its ends too, is paper (taking
        // those rows off cut it to a strip).
        let limit = max(options.minimumEdgeStep, 0.25 * sides), dim = (mat + paper) / 2
        func soft(_ i: Int) -> Bool { (steps[i].map { $0 < limit } ?? false) && level[i] < dim }
        // A band is at least a fiftieth of the rows (3 at least): the row or two where the paper's edge is half in the
        // row, between mat and paper, are soft too, and stay.
        let least = max(3, n / 50)
        func run(_ order: [Int]) -> Int {
            var j = 0
            while j < order.count {
                if !soft(order[j]) && (j + 1 == order.count || !soft(order[j + 1])) { break }
                if steps[order[j]] == nil { break }
                j += 1
            }
            return j >= least ? j : 0
        }
        let top = run(Array(0..<n)), bottom = run(Array((0..<n).reversed()))
        // Never more than half the rows, both ends together.
        return top + bottom <= n / 2 ? (top, bottom, top > 0 || bottom > 0) : (0, 0, true)
    }

    /// How many rows at the top and at the bottom of a region are a ruler laid against the paper, from where each row
    /// of the region begins (`first`) and ends (`last`), from top to bottom (without this, a ruler wider than the
    /// cover of «O Lavrador na Grande Alemanha» made the box the ruler's, 314 × 34, and the cover passed for a tilted
    /// open book; a ruler narrower than the Bilal cover, but more than three quarters of it, stayed on as paper).
    ///
    /// The paper's sides are the straight lines fitted to `first` and `last` over the middle half of the rows, so that
    /// a tilted book is followed. The paper begins where a fiftieth of the height in a row follows one of its sides
    /// (within 4 % of its width). What comes before it is a ruler if it is a fiftieth to a fifth of the height, if four
    /// fifths of its rows are off both sides (a ruler wider or narrower than the paper; the corner of a tilted book
    /// follows one side, and a row of paper with a rounded corner is off one side by less), and if it is straight
    /// itself: where it begins or where it ends (the other end may be cut slantwise by the edge of the picture)
    /// varies by no more than 2 % along the band, but for a tenth of its rows at either end, where a ruler's corners
    /// are rounded. The top of a book that bulges in the middle slides on both ends, and stays paper. A cover larger
    /// than the block of an open book shares one side with it, and the corner of a tilted book follows one of the
    /// sides, so neither is taken for a ruler.
    ///
    /// Glass weights standing on the page edges join the book's region and stand out beyond both its sides in the
    /// middle rows (`standingOut`), and the least squares are pulled out by them: the book's own rows above or below
    /// the glasses are then «off both sides» and straight, like a ruler. On c0032 of «Cultura do Tomateiro», an open
    /// book under two glasses, the lines lay 19 and 23 pixels outside the book's top corners (twice the tolerance:
    /// 14.7), and the top 42 rows of the book, page numbers and first line, were taken off as a ruler; c0031, the same
    /// book under the same glasses, kept them only because its «band» ran past a fifth of the height (83 rows of 273).
    /// So when a band is found and something stands out, the bands are found again on the straight lines most rows
    /// follow, as `standingOut` measures them, which the glasses do not pull out, and the smaller is kept: a ruler is
    /// off those sides too (a ruler wider than the paper is itself what stands out), and the book's own rows are given
    /// back. Those sides never take a band that the least squares did not: on covers with the lamp's light joined at
    /// the top, wider than the cover, they would take its rows, and move outlines that were right.
    static func rulerBands(first: [Int], last: [Int]) -> (top: Int, bottom: Int) {
        let n = first.count
        guard n >= 20, last.count == n else { return (0, 0) }
        func line(_ values: [Int]) -> (Int) -> Double {
            let rows = (n / 4)..<(n - n / 4)
            let m = Double(rows.count), my = Double(rows.reduce(0, +)) / m
            let mx = rows.reduce(0.0) { $0 + Double(values[$1]) } / m
            var num = 0.0, den = 0.0
            for i in rows { num += (Double(i) - my) * (Double(values[i]) - mx); den += (Double(i) - my) * (Double(i) - my) }
            let slope = den > 0 ? num / den : 0
            return { mx + slope * (Double($0) - my) }
        }
        func bands(left: (Int) -> Double, right: (Int) -> Double) -> (top: Int, bottom: Int) {
            let width = right(n / 2) - left(n / 2)
            guard width > 8 else { return (0, 0) }
            let tolerance = max(2, 0.02 * width)
            func band(_ rows: [Int]) -> Int {
                func off(_ i: Int) -> Bool {
                    abs(Double(first[i]) - left(i)) > 2 * tolerance && abs(Double(last[i]) - right(i)) > 2 * tolerance
                }
                // The paper begins at the first of `run` rows in a row that follow it on at least one side.
                let run = max(3, n / 50)
                var count = 0, along = 0
                for (k, i) in rows.enumerated() {
                    along = off(i) ? 0 : along + 1
                    if along == run { count = k + 1 - run; break }
                }
                guard count >= max(2, n / 50), count <= n / 5 else { return 0 }
                let inBand = Array(rows.prefix(count))
                // Four fifths of its rows off both sides (a ruler cut slantwise by the picture's edge crosses one of them).
                guard inBand.filter(off).count * 5 >= count * 4 else { return 0 }
                func straight(_ values: [Int], _ side: (Int) -> Double) -> Bool {
                    // Measured against the paper's side, so that a ruler lying along a tilted book is straight too, and
                    // without the tenth of the rows at either end of the band, where a ruler's corners are rounded.
                    let offsets = inBand.map { Double(values[$0]) - side($0) }.sorted()
                    let cut = offsets.count / 10
                    return offsets[offsets.count - 1 - cut] - offsets[cut] <= tolerance
                }
                // Straight along one end at least: the other may be cut slantwise by the edge of the picture.
                return straight(first, left) || straight(last, right) ? count : 0
            }
            return (band(Array(0..<n)), band(Array((0..<n).reversed())))
        }
        let found = bands(left: line(first), right: line(last))
        guard found.top > 0 || found.bottom > 0 else { return found }
        // `standingOut` takes a negative start for a row with no pixel, and the ends of a turned region (`turnedBox`,
        // which gives no empty row) are centred on the paper, negative on its left: they are shifted to start at 0
        // first. Without this, the outline found on the region with the glasses kept (c0033 and c0036 of «Cultura do
        // Tomateiro», lying at 0.3° and 0.2°) still lost 27 and 36 rows, and was the smaller of the two outlines.
        let shift = min(0, first.min() ?? 0)
        guard let out = standingOut(first: first.map { $0 - shift }, last: last.map { $0 - shift }) else { return found }
        let along = bands(left: { out.left.at($0) + Double(shift) }, right: { out.right.at($0) + Double(shift) })
        return (min(found.top, along.top), min(found.bottom, along.bottom))
    }

    /// A side of the paper: x = `at(k)` in row k of the rows it was found on.
    struct SideLine {
        let x: Double, slope: Double, mid: Double
        func at(_ k: Int) -> Double { x + slope * (Double(k) - mid) }
    }

    /// What stands out beyond the paper's sides (see `standingOut`).
    struct StandingOut {
        let left: SideLine, right: SideLine
        /// How far beyond its side the region may reach and still be paper.
        let reach: Double
        /// How near its side the end of a row lies when it is the paper's own edge.
        let near: Double
        let onTheLeft: Bool, onTheRight: Bool
        /// Whether row k's first pixel, at x, measures the left side: when it lies near the side's line. (A glass on
        /// one side may also bulge the other side, by less than `reach`: c0023 of the Lavrador measured −1.1° from
        /// the rows beside a glass on the right, with the glass on the left taken off.)
        func followsLeft(_ k: Int, _ x: Int) -> Bool { abs(Double(x) - left.at(k)) <= near }
        func followsRight(_ k: Int, _ x: Int) -> Bool { abs(Double(x) - right.at(k)) <= near }
    }

    /// Whether something lies against the paper's sides, from where each row of the region begins (`first`) and ends
    /// (`last`), from top to bottom; nil when nothing does, and then the region is the paper, as before.
    ///
    /// The pages of «O Lavrador na Grande-Alemanha» were held flat with glass weights. A glass is
    /// transparent: through it the mat shows, ringed by its bright rim and its reflections. The rim touches the paper,
    /// so the glass joins the book's region; the mat seen through it is closed in by the rim, where the mat's flood
    /// fill from the edges cannot reach, so it is filled in like a dark drawing on a cover. Every pixel of the region
    /// was paper: the glasses bent the sides that the tilt is measured on (a straight book measured 4° to 9°, and 34°
    /// once), the book was turned back by that much, and the fold was searched for on a slant, in a box widened by the
    /// glass: eleven pages lost the ends of their lines or the tops of their plates.
    ///
    /// A book's sides are straight. Each side is the straight line that most rows' ends follow, over the rows but a
    /// tenth at each end (`dominantLine`: within a band of 0.5 % of the paper's width, slopes up to 45°). What reaches
    /// more than 3 % of the width beyond it, in at least a fiftieth of the rows, stands out: a glass, a hand. Beyond
    /// that, the region is cut at the side; and the tilt is measured only on the rows whose ends lie on the lines (a
    /// glass lying on a page's corner hides the edge under it, and bulges the side by less than 3 %). A book with
    /// nothing against its sides has no row standing out, and is found as before, to the pixel. A cover larger than the block sticks out above and below, along the same sides; a ruler lying across
    /// the top or the bottom is taken off before (`rulerBands`).
    static func standingOut(first: [Int], last: [Int]) -> StandingOut? {
        let n = first.count
        guard n >= 20, last.count == n else { return nil }
        let middle = ((n / 10)..<(n - n / 10)).filter { first[$0] >= 0 }
        guard middle.count >= 10 else { return nil }
        let widths = middle.map { last[$0] - first[$0] }.sorted()
        let width = Double(widths[widths.count / 2])
        guard width > 16 else { return nil }
        // The sides are measured on rows across the book: not on the rows of an arm reaching in from below, or of a
        // narrow thing past the top or the bottom of the book, whose ends are no sides of it.
        let rows = middle.filter { Double(last[$0] - first[$0]) >= 0.5 * width }
        guard rows.count >= 10 else { return nil }
        let band = max(2, 0.005 * width)
        let reach = max(3, 0.03 * width)
        guard let left = dominantLine(first, rows: rows, band: band, near: band, inward: 1, apart: reach, within: 0.5 * width),
              let right = dominantLine(last, rows: rows, band: band, near: band, inward: -1, apart: reach, within: 0.5 * width)
        else { return nil }
        var onTheLeft = 0, onTheRight = 0
        for k in 0..<n where first[k] >= 0 {
            if Double(first[k]) < left.at(k) - reach { onTheLeft += 1 }
            if Double(last[k]) > right.at(k) + reach { onTheRight += 1 }
        }
        let least = max(2, n / 50)
        guard onTheLeft >= least || onTheRight >= least else { return nil }
        return StandingOut(left: left, right: right, reach: reach, near: band,
                           onTheLeft: onTheLeft >= least, onTheRight: onTheRight >= least)
    }

    /// The straight line that most of `values` follow over `rows`: the slope (up to 45° either way, by half degrees)
    /// and the place with the most rows within a `band` (narrow: a glass bulging a side smoothly is followed for a
    /// while by any slant, an edge of paper by one), then fitted by least squares on the rows `near` it. Rows that something lies against stray from it, and are outvoted.
    static func dominantLine(_ values: [Int], rows: [Int], band: Double, near: Double, inward: Double = 0,
                             apart: Double = .infinity, within: Double = .infinity) -> SideLine? {
        guard rows.count >= 10 else { return nil }
        let mid = Double(rows[rows.count / 2])
        var best = (count: 0, step: 0, x: 0.0)
        // Lines that a quarter of the rows follow, each slope's best, for the innermost one (see below).
        var lines: [(count: Int, step: Int, x: Double)] = []
        var places = [Double](repeating: 0, count: rows.count)
        for step in -90...90 {
            let t = tan(Double(step) * 0.5 * .pi / 180)
            for (i, k) in rows.enumerated() { places[i] = Double(values[k]) - t * (Double(k) - mid) }
            places.sort()
            // The most places within `band` of one another (a window sliding along them).
            var a = 0
            var runs: [(count: Int, x: Double)] = []
            for b in 0..<places.count {
                while places[b] - places[a] > band { a += 1 }
                let n = b - a + 1
                if n > best.count || (n == best.count && abs(step) < abs(best.step)) {
                    best = (n, step, (places[a] + places[b]) / 2)
                }
                if inward != 0, n * 4 >= rows.count { runs.append((n, (places[a] + places[b]) / 2)) }
            }
            if let inner = runs.max(by: { inward * $0.x < inward * $1.x }) { lines.append((inner.count, step, inner.x)) }
        }
        // Something straight lying along a side, a ruler, is outward of the paper; when more rows follow it than the
        // paper's own edge (a ruler along 40 % to 60 % of the left side turned the book 0.9°
        // to 2.2° and lost the fold), the paper's edge is the innermost line that a quarter of the rows follow, when it
        // lies further in than `apart` (two lines, not one seen at two slopes), but no further than `within` (an arm
        // reaching in from below the book is no side of it).
        let inside = lines.filter { inward * ($0.x - best.x) > apart && inward * ($0.x - best.x) <= within }
        if inward != 0, let inner = inside.max(by: { inward * $0.x < inward * $1.x || (inward * $0.x == inward * $1.x && $0.count < $1.count) }) {
            best = inner
        }
        guard best.count > 0 else { return nil }
        let t = tan(Double(best.step) * 0.5 * .pi / 180)
        let following = rows.filter { abs(Double(values[$0]) - (best.x + t * (Double($0) - mid))) <= near }
        guard following.count >= 5 else { return SideLine(x: best.x, slope: t, mid: mid) }
        let m = Double(following.count)
        let mk = following.reduce(0.0) { $0 + Double($1) } / m, mx = following.reduce(0.0) { $0 + Double(values[$1]) } / m
        var num = 0.0, den = 0.0
        for k in following { num += (Double(k) - mk) * (Double(values[k]) - mx); den += (Double(k) - mk) * (Double(k) - mk) }
        let slope = den > 0 ? num / den : t
        return SideLine(x: mx + slope * (mid - mk), slope: slope, mid: mid)
    }

    /// The tilt of a paper turned far from straight (see `paper(of:)`), in degrees, clockwise on the picture, from where
    /// each row of its region begins (`first`) and ends (`last`): that of the straight line most rows' ends follow
    /// (`dominantLine`, over the rows `standingOut` measures the sides on), on the side that more rows follow. The
    /// least squares of `sideAngle` take every row for a side, and on a paper turned by 20° a fifth of the rows end on
    /// its top or its bottom edge instead (a cover lying at 20° measured 12°); and the lamp's light running down one
    /// side gives that side a line of its own, which fewer rows follow than follow the clean side (one side said −0.9°
    /// with 77 rows of 109, the other 20.4° with 105, for a cover lying at 20.3°).
    static func tiltAlongTheSides(first: [Int], last: [Int]) -> Double? {
        let n = first.count
        guard n >= 20, last.count == n else { return nil }
        let middle = ((n / 10)..<(n - n / 10)).filter { first[$0] >= 0 }
        guard middle.count >= 10 else { return nil }
        let widths = middle.map { last[$0] - first[$0] }.sorted()
        let width = Double(widths[widths.count / 2])
        guard width > 16 else { return nil }
        let rows = middle.filter { Double(last[$0] - first[$0]) >= 0.5 * width }
        let band = max(2, 0.005 * width)
        guard let left = dominantLine(first, rows: rows, band: band, near: band),
              let right = dominantLine(last, rows: rows, band: band, near: band) else { return nil }
        func following(_ values: [Int], _ line: SideLine) -> Int {
            rows.filter { abs(Double(values[$0]) - line.at($0)) <= band }.count
        }
        let side = following(first, left) > following(last, right) ? left : right
        // An upright side turned clockwise leans to the left going down (see `sideAngle`).
        let degrees = -atan(side.slope) * 180 / .pi
        guard abs(degrees) <= 45 else { return nil }
        return (degrees * 10).rounded() / 10
    }

    /// The box of a tilted region along its own sides: the pixels turned straight about `centre` (by −`degrees`), the
    /// box around them with the rows and columns covered less than `coverage` taken off its ends, as for the upright
    /// box, and its corners turned back. In the coordinates of the pixels.
    static func turnedBox(of pixels: [(Int, Int)], degrees: Double, centre: CGPoint, coverage: Double) -> Quad? {
        guard !pixels.isEmpty else { return nil }
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        // Turned straight: u along the paper's top edge, v along its sides, in whole pixels.
        var uv: [(Int, Int)] = []
        uv.reserveCapacity(pixels.count)
        var u0 = Int.max, u1 = Int.min, v0 = Int.max, v1 = Int.min
        for (x, y) in pixels {
            let dx = Double(x) - centre.x, dy = Double(y) - centre.y
            let u = Int((dx * c + dy * s).rounded()), v = Int((-dx * s + dy * c).rounded())
            uv.append((u, v))
            u0 = min(u0, u); u1 = max(u1, u); v0 = min(v0, v); v1 = max(v1, v)
        }
        // A turned pixel counts for the row and the column it falls on, so some rows get a pixel more or less than
        // their length: each is compared with the typical row (the median: most rows cross the whole paper) rather
        // than with the box's size.
        func typical(_ counts: [Int]) -> Double { Double(counts.sorted()[counts.count / 2]) }
        var rows = [Int](repeating: 0, count: v1 - v0 + 1)
        var starts = [Int](repeating: Int.max, count: rows.count), ends = [Int](repeating: Int.min, count: rows.count)
        for (u, v) in uv {
            rows[v - v0] += 1
            starts[v - v0] = min(starts[v - v0], u); ends[v - v0] = max(ends[v - v0], u)
        }
        let fullRow = typical(rows)
        // A ruler laid against the top or the bottom of the paper is not paper (see `rulerBands`).
        let ruler = starts.contains(Int.max) ? (top: 0, bottom: 0) : rulerBands(first: starts, last: ends)
        var top = ruler.top, bottom = rows.count - 1 - ruler.bottom
        while top < bottom && Double(rows[top]) < coverage * fullRow { top += 1 }
        while bottom > top && Double(rows[bottom]) < coverage * fullRow { bottom -= 1 }
        var columns = [Int](repeating: 0, count: u1 - u0 + 1)
        for (u, v) in uv where v - v0 >= top && v - v0 <= bottom { columns[u - u0] += 1 }
        let fullColumn = typical(columns)
        var first = 0, last = columns.count - 1
        while first < last && Double(columns[first]) < coverage * fullColumn { first += 1 }
        while last > first && Double(columns[last]) < coverage * fullColumn { last -= 1 }
        guard last - first >= 8, bottom - top >= 8 else { return nil }

        func back(_ u: Int, _ v: Int) -> CGPoint {
            let fu = Double(u + u0), fv = Double(v + v0)
            return CGPoint(x: centre.x + fu * c - fv * s, y: centre.y + fu * s + fv * c)
        }
        return Quad(topLeft: back(first, top), topRight: back(last, top),
                    bottomRight: back(last, bottom), bottomLeft: back(first, bottom))
    }

    /// The tilt of a book from its two sides, in degrees, clockwise on the picture: the slope of a straight line
    /// fitted to each side (least squares), averaged. A book that lies straight has upright sides. Measured up to
    /// 45°: the pipeline straightens up to 15° and says «too tilted» beyond; past 45° the sides are not sides.
    static func sideAngle(_ sides: [CGPoint]...) -> Double? {
        var slopes: [Double] = []
        for side in sides where side.count >= 8 {
            let n = Double(side.count)
            let my = side.reduce(0) { $0 + $1.y } / n, mx = side.reduce(0) { $0 + $1.x } / n
            var num = 0.0, den = 0.0
            for p in side { num += (p.y - my) * (p.x - mx); den += (p.y - my) * (p.y - my) }
            if den > 0 { slopes.append(num / den) }
        }
        guard !slopes.isEmpty else { return nil }
        // An upright side turned clockwise by a leans to the left going down: x falls by tan(a) for each row.
        let degrees = -atan(slopes.reduce(0, +) / Double(slopes.count)) * 180 / .pi
        guard abs(degrees) <= 45 else { return nil }
        return (degrees * 10).rounded() / 10
    }

    /// Otsu's threshold: the grey level that best separates the histogram in two classes.
    public static func otsuThreshold(_ gray: GrayImage) -> UInt8 {
        var histogram = [Int](repeating: 0, count: 256)
        for v in gray.data { histogram[Int(v)] += 1 }
        let total = Double(gray.data.count)
        var sumAll = 0.0
        for i in 0..<256 { sumAll += Double(i) * Double(histogram[i]) }
        var sumBack = 0.0, weightBack = 0.0, bestVariance = -1.0, best = 0
        for t in 0..<256 {
            weightBack += Double(histogram[t])
            if weightBack == 0 { continue }
            let weightFore = total - weightBack
            if weightFore == 0 { break }
            sumBack += Double(t) * Double(histogram[t])
            let meanBack = sumBack / weightBack, meanFore = (sumAll - sumBack) / weightFore
            let between = weightBack * weightFore * (meanBack - meanFore) * (meanBack - meanFore)
            if between > bestVariance { bestVariance = between; best = t }
        }
        return UInt8(best)
    }
}

extension Quad {
    /// The corners in drawing order: top left, top right, bottom right, bottom left.
    public var points: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// Every corner moved by `transform`.
    public func mapped(_ transform: (CGPoint) -> CGPoint) -> Quad {
        Quad(topLeft: transform(topLeft), topRight: transform(topRight),
             bottomRight: transform(bottomRight), bottomLeft: transform(bottomLeft))
    }

    /// The same outline with x and y multiplied by these factors.
    public func scaled(x sx: Double, y sy: Double) -> Quad {
        mapped { CGPoint(x: $0.x * sx, y: $0.y * sy) }
    }
}

extension CGRect {
    /// The same rectangle with every coordinate multiplied by `factor`.
    func scaled(by factor: Double) -> CGRect {
        CGRect(x: minX * factor, y: minY * factor, width: width * factor, height: height * factor)
    }
}

extension CGPoint {
    /// This point turned by `degrees`, clockwise on the picture (y pointing down), about `centre`: where it goes when
    /// the picture is turned as `PixelImage.rotated(byDegrees:)` turns it.
    public func turned(byDegrees degrees: Double, about centre: CGPoint) -> CGPoint {
        let a = degrees * .pi / 180, c = cos(a), s = sin(a)
        let dx = x - centre.x, dy = y - centre.y
        return CGPoint(x: centre.x + dx * c - dy * s, y: centre.y + dx * s + dy * c)
    }
}
