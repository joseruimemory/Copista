import CoreGraphics
import Foundation

/// Choices that apply to every capture.
public struct PipelineSettings: Codable, Equatable, Sendable {
    /// How the untouched photographs are stored.
    public var originalFormat: ImageFileFormat = .jpeg(quality: 0.95)
    /// How the processed pages are stored.
    public var pageFormat: ImageFileFormat = .jpeg(quality: 0.92)
    /// Turn every photograph upside down (for a scanner used from the other side of the table).
    public var rotate180 = false
    /// Cubic resampling when flattening (sharper than bilinear).
    public var bicubic = true
    /// Margin of background, in pixels, kept around each page before flattening.
    public var cropMargin = 40.0
    /// Remove the slivers of dark background left at the edges of the pages.
    public var trimBorders = true
    /// Correct the light: the scanner's light map on the photograph, when the pipeline has one (`lightField`), and
    /// each page levelled by its own paper, with the paper at sRGB 238 (`PaperLevel`).
    public var correctLight = true

    public init() {}
}

/// Turns a photograph into the pages of a book: stores the untouched photograph, finds the pages, flattens or
/// straightens them, and writes them next to it.
public final class CapturePipeline: @unchecked Sendable {
    public var settings: PipelineSettings
    private let dewarper: PageDewarping?
    /// The light of the scanner's lamps, measured on white paper: taken off every photograph of its size before it
    /// is cut, when `settings.correctLight` is on. The untouched photograph is kept as it was taken.
    public var lightField: LightField?

    /// - Parameter dewarper: used for open-book captures; without one the pages are only split.
    public init(dewarper: PageDewarping?, settings: PipelineSettings = PipelineSettings()) {
        self.dewarper = dewarper
        self.settings = settings
    }

    /// The pages made from one photograph, before they are written to disk.
    public struct Pages {
        public var pages: [(image: PixelImage, side: PageSide)]
        public var layout: PageLayout?
        public var quad: Quad?
        public var engine: String
        public var notes: [String]
        /// The degrees the photograph was turned back by before it was cut (an open book lying tilted).
        public var straightened: Double? = nil
    }

    // MARK: - Photograph to pages (no disk access)

    /// A cut page made ready: the slivers of mat taken off its edges, then its light levelled by its own paper.
    /// `light` is the map the photograph was corrected with, if any.
    private func finish(_ page: PixelImage, side: PageSide = .single, light: LightField?) -> PixelImage {
        let trimmed = settings.trimBorders ? BorderTrim.trim(page, fold: side) : page
        guard settings.correctLight else { return trimmed }
        return PaperLevel.level(trimmed, white: light?.white ?? PaperLevel.uncorrectedWhite)
    }

    /// The map to correct this photograph with: the pipeline's, when the correction is on and the map was measured
    /// on photographs of this size.
    private func lightMap(for photo: PixelImage) -> LightField? {
        guard settings.correctLight, let field = lightField, field.fits(photo) else { return nil }
        return field
    }

    /// The photograph with the scanner's light taken off, for cutting (`turnedBy`: the degrees it was turned by).
    /// The paper is always found on the photograph as it was taken: the detection is tuned on it.
    private func pixels(_ photo: PixelImage, _ light: LightField?, turnedBy degrees: Double = 0) -> PixelImage {
        light?.correct(photo, turnedBy: degrees) ?? photo
    }

    /// What the empty mat gives (otherwise Vision can make a page of the empty mat): to a picture Auto took, no page,
    /// and the note that no book was found; to a picture taken by hand, the photograph kept whole, with the same note.
    /// A picture taken by hand is never thrown away for showing no book: the empty-mat test can be wrong (a very dark
    /// cover taken for the empty mat would lose a shot that could have been made a page of).
    static func nothingOnTheMat(_ photo: PixelImage, byAuto: Bool) -> Pages {
        Pages(pages: byAuto ? [] : [(photo, .single)], layout: nil, quad: nil, engine: "none", notes: ["page-not-found"])
    }

    /// Below this tilt, in degrees, an open book is cut as it lies.
    public static let straighteningThreshold = 0.3
    /// Above this tilt, in degrees, the book is cut as it lies, and the live view asks for it to be straightened
    /// (tilts up to 15° were measured).
    public static let straighteningLimit = 15.0

    /// The mode a photograph is made in: the automatic mode decides from the paper and the fold found in it.
    public func resolve(_ mode: CaptureMode, for photo: PixelImage) -> CaptureMode {
        guard mode == .auto else { return mode }
        return CaptureMode.automatic(for: PageLayoutDetector.detect(in: photo, expectGutter: true))
    }

    /// Automatic detection. `byAuto`: the picture was taken by Auto (see `nothingOnTheMat`).
    public func makePages(from photo: PixelImage, mode: CaptureMode, byAuto: Bool = false) -> Pages {
        switch mode {
        case .auto:
            return makePages(from: photo, mode: resolve(.auto, for: photo), byAuto: byAuto)

        case .raw:
            // As it is: the scanner's light taken off, nothing cut, nothing levelled.
            return Pages(pages: [(pixels(photo, lightMap(for: photo)), .single)], layout: nil, quad: nil, engine: "none",
                         notes: [])

        case .single:
            // On the scanner's black mat the paper's own outline, tilted as it lies, gives the corners; they are
            // used as they are: snapping them (QuadRefiner) pulled the left side onto the cover's printed frame, a dark
            // line some 70 pixels in, and the edge cleaning that follows takes off any mat left. Vision is only the fallback where no mat surrounds the paper: twice on the
            // Cartilha cover it put the left side some 50 pixels inside the paper.
            // The empty mat first: the lamp's light on it can pass for paper.
            if PageLayoutDetector.showsEmptyMat(photo) { return Self.nothingOnTheMat(photo, byAuto: byAuto) }
            let light = lightMap(for: photo)
            if let layout = PageLayoutDetector.detect(in: photo, expectGutter: false),
               let cg = pixels(photo, light).makeCGImage() {
                return single(photo: photo, cgImage: cg, quad: layout.corners, light: light)
            }
            if let cg = photo.makeCGImage(), let found = FlatRectifier.detectQuad(in: cg) {
                let source = light == nil ? cg : (pixels(photo, light).makeCGImage() ?? cg)
                return single(photo: photo, cgImage: source, quad: QuadRefiner.refine(found, in: photo), light: light)
            }
            if let layout = PageLayoutDetector.detect(in: photo, expectGutter: false),
               let crop = pixels(photo, light).cropped(to: layout.singleCrop(imageWidth: photo.width,
                                                                             imageHeight: photo.height, margin: 0)) {
                return Pages(pages: [(finish(crop, light: light), .single)], layout: layout, quad: nil, engine: "crop",
                             notes: ["outline-not-found"])
            }
            return Pages(pages: [(photo, .single)], layout: nil, quad: nil, engine: "none", notes: ["page-not-found"])

        case .spread:
            if PageLayoutDetector.showsEmptyMat(photo) { return Self.nothingOnTheMat(photo, byAuto: byAuto) }
            guard let layout = PageLayoutDetector.detect(in: photo, expectGutter: true) else {
                return Pages(pages: [(photo, .single)], layout: nil, quad: nil, engine: "none", notes: ["page-not-found"])
            }
            // A book lying tilted is turned straight first, so that the cuts and the fold are straight too, and
            // the book need not be set parallel by laying a ruler against the scanner.
            let light = lightMap(for: photo)
            if let tilt = layout.tiltDegrees, abs(tilt) >= Self.straighteningThreshold, abs(tilt) <= Self.straighteningLimit,
               let straight = photo.rotated(byDegrees: -tilt),
               let turned = PageLayoutDetector.detect(in: straight, expectGutter: true) {
                var made = spread(photo: pixels(straight, light, turnedBy: -tilt), layout: turned, light: light)
                made.straightened = tilt
                return made
            }
            return spread(photo: pixels(photo, light), layout: layout, light: light)
        }
    }

    /// A cut set by hand.
    public func makePages(from photo: PixelImage, manual: ManualGeometry) -> Pages {
        let light = lightMap(for: photo)
        switch manual {
        case .spread(let paper, let gutterX):
            return spread(photo: pixels(photo, light), layout: PageLayout(paper: paper, gutterX: gutterX), light: light)
        case .single(let quad):
            guard let cg = pixels(photo, light).makeCGImage() else {
                return Pages(pages: [(photo, .single)], layout: nil, quad: quad, engine: "none", notes: [])
            }
            return single(photo: photo, cgImage: cg, quad: quad, light: light)
        case .raw(let crop):
            let source = pixels(photo, light)
            let page = source.cropped(to: crop) ?? source
            return Pages(pages: [(page, .single)], layout: PageLayout(paper: crop), quad: nil, engine: "none", notes: [])
        }
    }

    /// Vision finds the corners on a reduced picture and can put one well inside the paper (the first cover of the
    /// Cartilhas: the top left corner 58 pixels in, the left side cut and slanted). On the scanner's black
    /// mat the paper's own outline (`PageLayoutDetector`) is reliable: when the page lies straight (tilt under 1°) and
    /// a corner of the quad is more than 1 % of the width from the outline's corner, the outline is used instead.
    func checkedAgainstPaper(_ quad: Quad, photo: PixelImage) -> Quad {
        guard let layout = PageLayoutDetector.detect(in: photo, expectGutter: false), abs(layout.tiltDegrees ?? 0) < 1 else {
            return quad
        }
        let r = layout.paper
        let outline = Quad(rect: r)
        let tolerance = Double(photo.width) * 0.01
        let pairs = [(quad.topLeft, outline.topLeft), (quad.topRight, outline.topRight),
                     (quad.bottomRight, outline.bottomRight), (quad.bottomLeft, outline.bottomLeft)]
        let worst = pairs.map { hypot(Double($0.0.x - $0.1.x), Double($0.0.y - $0.1.y)) }.max() ?? 0
        return worst > tolerance ? outline : quad
    }

    /// One page straightened from `cgImage` (the photograph, its light corrected when there is a map) along `quad`.
    private func single(photo: PixelImage, cgImage: CGImage, quad: Quad, light: LightField?) -> Pages {
        guard let flat = FlatRectifier.rectify(cgImage, quad: quad), let pixels = PixelImage(cgImage: flat) else {
            return Pages(pages: [(photo, .single)], layout: nil, quad: quad, engine: "none", notes: ["page-not-found"])
        }
        let xs = [quad.topLeft.x, quad.topRight.x, quad.bottomRight.x, quad.bottomLeft.x]
        let ys = [quad.topLeft.y, quad.topRight.y, quad.bottomRight.y, quad.bottomLeft.y]
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        return Pages(pages: [(finish(pixels, light: light), .single)], layout: PageLayout(paper: box), quad: quad, engine: "vision",
                     notes: [])
    }

    /// The two pages of an open book cut from `photo` (its light corrected with `light`, when there is a map).
    private func spread(photo: PixelImage, layout: PageLayout, light: LightField?) -> Pages {
        guard let crops = layout.pageCrops(imageWidth: photo.width, imageHeight: photo.height, margin: settings.cropMargin),
              let left = photo.cropped(to: crops.left), let right = photo.cropped(to: crops.right)
        else {
            return Pages(pages: [(photo, .single)], layout: nil, quad: nil, engine: "none", notes: ["page-not-found"])
        }
        var notes: [String] = []
        var engine = "none"
        var out: [(PixelImage, PageSide)] = []
        let fold = layout.fold
        for (crop, rect, side) in [(left, crops.left, PageSide.left), (right, crops.right, PageSide.right)] {
            if let dewarper {
                do {
                    // The dewarper sees the page alone, so that the edges it finds are the page's own: the other page
                    // painted as mat past the fold (FoldMask: the corner at the spine was pulled in, and the page came
                    // out a trapezoid), and so are the leaves fanned out beyond its outer edge (LeafFan).
                    let alone = fold.map { FoldMask.masked(crop, side: side, fold: $0, origin: rect.origin) } ?? crop
                    let seen = LeafFan.masked(alone, side: side)
                    let page = finish(try dewarper.dewarp(seen), side: side, light: light)
                    // A page with a ruled frame (a full-page table) is squared by its rules, when they are sure.
                    out.append((RuleRectifier.rectify(page), side))
                    engine = dewarper.identifier
                    continue
                } catch {
                    notes.append("flattening-failed")
                }
            }
            out.append((crop, side))
        }
        return Pages(pages: out, layout: layout, quad: nil, engine: engine, notes: notes)
    }

    // MARK: - Photograph into a book

    /// Stores `photo` in the book as a new capture and writes its pages, found automatically or, with `manual`,
    /// cut where the user fixed the outline on the live picture.
    @discardableResult
    /// `byAuto`: the picture was taken by Auto, and the empty mat gives no page (`nothingOnTheMat`).
    public func add(photo input: PixelImage, to book: Book, mode: CaptureMode, role: PageRole = .page,
                    manual: ManualGeometry? = nil, byAuto: Bool = false) throws -> CaptureRecord {
        let photo = settings.rotate180 ? input.rotated180() : input
        let id = try book.reserveCaptureID()
        let dpi = book.manifest.dpi
        let original = "\(Book.originalsFolder)/\(id).\(settings.originalFormat.fileExtension)"
        try ImageFiles.write(photo, to: book.url(for: original), format: settings.originalFormat, dpi: dpi)

        // The automatic mode is decided here, and the capture records the mode that was used.
        let used = manual?.mode ?? resolve(mode, for: photo)
        let made = manual.map { makePages(from: photo, manual: $0) } ?? makePages(from: photo, mode: used, byAuto: byAuto)
        let records = try write(made.pages, captureID: id, to: book, dpi: dpi)
        var record = CaptureRecord(
            id: id, date: Date(), mode: used, role: role, engine: made.engine, original: original,
            originalWidth: photo.width, originalHeight: photo.height, layout: made.layout,
            notes: made.notes.isEmpty ? nil : made.notes, pages: records)
        record.quad = made.quad
        record.straightenedDegrees = made.straightened
        record.manual = manual == nil ? nil : true
        try book.append(record)
        return record
    }

    /// Makes the pages of an existing capture again from its untouched photograph: with the automatic detection
    /// in `mode`, or with a cut set by hand. The old pages go to `replaced/`.
    @discardableResult
    public func reprocess(captureID: String, in book: Book, mode: CaptureMode? = nil,
                          manual: ManualGeometry? = nil) throws -> CaptureRecord {
        guard let record = book.manifest.captures.first(where: { $0.id == captureID }) else {
            throw BookError.captureNotFound(captureID)
        }
        let photo = try ImageFiles.loadPixels(book.url(for: record.original))
        let made: Pages
        let usedMode: CaptureMode
        if let manual {
            made = makePages(from: photo, manual: manual)
            usedMode = manual.mode
        } else {
            usedMode = resolve(mode ?? record.mode, for: photo)
            made = makePages(from: photo, mode: usedMode)
        }
        try book.retirePages(of: record)
        let pages = try write(made.pages, captureID: captureID, to: book, dpi: book.manifest.dpi)
        // Only what the pipeline makes is written, on the record as it is now: a name, a role or a place in the book
        // given while the pages were being made stay. The printed numbers, the one chosen and every one read, stay with
        // the side they were read on.
        return try book.updateCapture(id: captureID) { now in
            now.pages = pages.map { page in
                var page = page
                let before = now.pages.first { $0.side == page.side }
                page.printedNumber = before?.printedNumber
                page.printedCandidates = before?.printedCandidates
                return page
            }
            now.mode = usedMode
            now.manual = manual == nil ? nil : true
            now.engine = made.engine
            now.layout = made.layout
            now.quad = made.quad
            now.straightenedDegrees = made.straightened
            now.notes = made.notes.isEmpty ? nil : made.notes
        }
    }

    /// Makes the pages of a capture again as it was cut: a cut set by hand stays where it was set, and otherwise the
    /// paper is found again in the mode the capture was made in. For pages made again with the light corrected
    /// (the scans made before the calibration, such as the Cartilha). The old pages go to `replaced/`.
    @discardableResult
    public func remake(captureID: String, in book: Book) throws -> CaptureRecord {
        guard let record = book.manifest.captures.first(where: { $0.id == captureID }) else {
            throw BookError.captureNotFound(captureID)
        }
        if record.manual == true, let cut = Self.cut(of: record) {
            return try reprocess(captureID: captureID, in: book, manual: cut)
        }
        return try reprocess(captureID: captureID, in: book)
    }

    /// The cut set by hand that a capture was made with, from what its record keeps.
    static func cut(of record: CaptureRecord) -> ManualGeometry? {
        switch record.mode {
        case .spread:
            guard let layout = record.layout, let fold = layout.gutterX else { return nil }
            return .spread(paper: layout.paper, gutterX: fold)
        case .single: return record.quad.map { .single(quad: $0) }
        case .raw: return record.layout.map { .raw(crop: $0.paper) }
        case .auto: return nil
        }
    }

    /// Adds a capture whose pages were made elsewhere (by another program): the files are copied into the book.
    /// `notes` are kept with the capture, like the pipeline's own ("page-not-found"...).
    @discardableResult
    public func addExternal(original: URL, pages: [(url: URL, side: PageSide)], extras: [URL] = [], engine: String,
                            to book: Book, mode: CaptureMode, role: PageRole = .page,
                            notes: [String] = []) throws -> CaptureRecord {
        let fm = FileManager.default
        let id = try book.reserveCaptureID()
        let originalPath = "\(Book.originalsFolder)/\(id).\(original.pathExtension.lowercased())"
        try fm.copyItem(at: original, to: book.url(for: originalPath))
        var extraPaths: [String] = []
        for extra in extras {
            let path = "\(Book.originalsFolder)/\(id)-\(extra.lastPathComponent)"
            try fm.copyItem(at: extra, to: book.url(for: path))
            extraPaths.append(path)
        }
        var records: [PageRecord] = []
        for page in pages {
            let suffix = Self.suffix(for: page.side)
            let path = "\(Book.pagesFolder)/\(id)\(suffix).\(page.url.pathExtension.lowercased())"
            try fm.copyItem(at: page.url, to: book.url(for: path))
            let size = ImageFiles.pixelSize(of: book.url(for: path))
            var record = PageRecord(id: "\(id)\(suffix)", file: path, side: page.side,
                                    width: size?.width ?? 0, height: size?.height ?? 0)
            if let pixels = try? ImageFiles.loadPixels(book.url(for: path)) {
                record.sharpness = Quality.sharpness(of: pixels)
                record.glare = Quality.glare(of: pixels)
            }
            records.append(record)
        }
        let size = ImageFiles.pixelSize(of: book.url(for: originalPath))
        let record = CaptureRecord(
            id: id, date: Date(), mode: mode, role: role, engine: engine, original: originalPath,
            originalWidth: size?.width ?? 0, originalHeight: size?.height ?? 0,
            extras: extraPaths.isEmpty ? nil : extraPaths, notes: notes.isEmpty ? nil : notes, pages: records)
        try book.append(record)
        return record
    }

    // MARK: - Writing pages

    private static func suffix(for side: PageSide) -> String {
        switch side {
        case .left: return "-L"
        case .right: return "-R"
        case .single: return ""
        }
    }

    private func write(_ pages: [(image: PixelImage, side: PageSide)], captureID: String, to book: Book,
                       dpi: Double?) throws -> [PageRecord] {
        var records: [PageRecord] = []
        for (image, side) in pages {
            let suffix = Self.suffix(for: side)
            let path = "\(Book.pagesFolder)/\(captureID)\(suffix).\(settings.pageFormat.fileExtension)"
            try ImageFiles.write(image, to: book.url(for: path), format: settings.pageFormat, dpi: dpi)
            records.append(PageRecord(
                id: "\(captureID)\(suffix)", file: path, side: side, width: image.width, height: image.height,
                sharpness: Quality.sharpness(of: image), glare: Quality.glare(of: image)))
        }
        return records
    }
}
