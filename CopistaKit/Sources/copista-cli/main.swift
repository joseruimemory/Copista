// copista-cli: the capture pipeline without the application, for tests and scripting.

import CopistaKit
import CoreGraphics
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

/// `--name value` options and bare arguments.
struct Arguments {
    var positional: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ raw: [String], flags flagNames: Set<String> = []) {
        var i = 0
        while i < raw.count {
            let a = raw[i]
            if a.hasPrefix("--") {
                let name = String(a.dropFirst(2))
                if flagNames.contains(name) {
                    flags.insert(name)
                } else if i + 1 < raw.count {
                    options[name] = raw[i + 1]
                    i += 1
                } else {
                    fail("missing value for \(a)")
                }
            } else {
                positional.append(a)
            }
            i += 1
        }
    }
}

func parseMode(_ text: String?) -> CaptureMode {
    guard let text else { return .spread }
    guard let mode = CaptureMode(rawValue: text) else { fail("unknown mode \(text) (auto, spread, single, raw)") }
    return mode
}

func openOrCreateBook(_ path: String, title: String?) -> Book {
    let folder = URL(fileURLWithPath: path)
    if let book = try? Book.open(folder) { return book }
    do {
        return try Book.create(title: title ?? folder.lastPathComponent, in: folder.deletingLastPathComponent(),
                               application: "copista-cli")
    } catch {
        fail("cannot create book: \(error.localizedDescription)")
    }
}

func makeDewarper(bicubic: Bool = true) -> PageDewarping? {
    guard UVDocModel.isAvailable else {
        FileHandle.standardError.write(Data("warning: UVDoc model not found; pages will not be flattened\n".utf8))
        return nil
    }
    do {
        return UVDocDewarper(model: try UVDocModel(), interpolation: bicubic ? .bicubic : .bilinear)
    } catch {
        fail("cannot load UVDoc: \(error.localizedDescription)")
    }
}

func pickCamera(_ wanted: String?) -> CameraInfo {
    let cameras = CameraFrameSource.cameras()
    if let wanted {
        guard let match = cameras.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }) else {
            fail("no camera matching \"\(wanted)\"")
        }
        return match
    }
    guard let first = cameras.first else { fail("no cameras found") }
    return first
}

/// The light correction asked for: `--light-map latest` (the newest stored map), `--light-map FILE`, or none (the
/// pages are still levelled by their paper unless `--no-light`).
func configureLight(_ pipeline: CapturePipeline) {
    pipeline.settings.correctLight = !args.flags.contains("no-light")
    guard let wanted = args.options["light-map"] else { return }
    if wanted == "latest" {
        guard let field = LightFieldStore().latest() else { fail("no light map stored in \(LightFieldStore.defaultFolder.path)") }
        pipeline.lightField = field
    } else {
        do { pipeline.lightField = try LightFieldStore.load(URL(fileURLWithPath: wanted)) } catch {
            fail("cannot read the light map \(wanted): \(error.localizedDescription)")
        }
    }
}

func describe(_ record: CaptureRecord) -> String {
    let pages = record.pages.map { "\($0.file) \($0.width)x\($0.height)" }.joined(separator: ", ")
    let notes = record.notes.map { " notes: \($0.joined(separator: ","))" } ?? ""
    return "\(record.id) [\(record.mode.rawValue), \(record.engine)] \(pages)\(notes)"
}

let usage = """
copista-cli <command>

  cameras                                   list cameras and their largest video format
  watch [--camera NAME] [--seconds N]       open a camera and print frame size and rate
  capture --out FILE [--camera NAME] [--frames N]
                                            save one full-resolution picture (PNG or JPEG by extension)
  layout PHOTO [--rotate D]                 print where the paper, the gutter and the tilt are, and the pages
  classify BOOK...                          what the automatic mode decides for each photograph of the books
  dewarp PAGE OUT [--bilinear]              flatten one page crop with UVDoc
  process PHOTO... --book FOLDER [--mode auto|spread|single|raw] [--title T] [--role page|frontCover|backCover]
                                            add photographs to a book (created if needed); --role marks what they
                                            are, as by hand
  roles BOOK [--capture ID --set page|frontCover|backCover]
                                            what each capture is in the book: marked, or a cover assumed from its
                                            place; with --set, mark one by hand, as in the inspector
  simulate FOLDER --book FOLDER [--seconds N] [--hold S]
                                            play the pictures of a folder as a scanner, with automatic capture
  reprocess BOOK [--capture ID] [--mode auto|spread|single|raw]
                                            make the pages again from the untouched photographs
  export BOOK (--pdf FILE | --folder DIR)   export a book
  move BOOK --capture ID --position N       move a capture among the captures of its role (pages, front covers,
                                            back covers), to place N of them (1 is the first)
  move BOOK --capture ID --to BOOK [--keep-in-replaced]
                                            move a capture to the end of another book; its files in this book go to
                                            the Trash, or stay in its replaced/ folder with --keep-in-replaced
  light calibrate PHOTO [--scanner ID] [--dry | --out FILE]
                                            measure the scanner's light from a photograph of white paper over the mat
                                            and keep the map in Application Support (ID: vendor:product:serial)
  light list                                the light maps kept
  light correct PHOTO OUT [--light-map latest|FILE] [--level]
                                            the photograph with the scanner's light taken off (and levelled by its paper)
  light evenness IMAGE...                   how unevenly the paper of each picture is lit (3 × 3, 90th percentile)

  process and reprocess correct the light: with --light-map latest|FILE the scanner's map is taken off the
  photograph first; --no-light leaves the light as it is.
"""

// A command line has no window to keep alive: it waits for another process's lock as long as any thread may.
Book.lockWait = (main: Book.lockWait.other, other: Book.lockWait.other)

let raw = Array(CommandLine.arguments.dropFirst())
guard let command = raw.first else {
    print(usage)
    exit(0)
}
let args = Arguments(Array(raw.dropFirst()), flags: ["bilinear", "dry", "level", "no-light", "keep-in-replaced"])

switch command {
case "cameras":
    for camera in CameraFrameSource.cameras() {
        print(String(format: "%@  %dx%d (%.1f MP) @ %.0f fps  %@  id=%@", camera.name, camera.maxWidth,
                     camera.maxHeight, camera.megapixels, camera.frameRateAtMax,
                     camera.isExternal ? "external" : "built-in", camera.id))
    }

case "watch":
    let camera = pickCamera(args.options["camera"])
    guard let source = CameraFrameSource(cameraID: camera.id) else { fail("camera vanished") }
    let hub = FrameHub()
    hub.onStatus = { status in
        var outline = ""
        if let p = status.layout?.paper {
            outline = String(format: "  paper y %.4f-%.4f x %.4f-%.4f", p.minY, p.maxY, p.minX, p.maxX)
        }
        print(String(format: "%dx%d  %.1f fps  moving %.4f  %@", status.frameWidth, status.frameHeight,
                     status.framesPerSecond, status.movingFraction, String(describing: status.state)) + outline)
    }
    do { try await source.start { hub.ingest($0) } } catch { fail("cannot start: \(error.localizedDescription)") }
    try? await Task.sleep(nanoseconds: UInt64((Double(args.options["seconds"] ?? "5") ?? 5) * 1e9))
    source.stop()

case "capture":
    guard let out = args.options["out"] else { fail("capture needs --out FILE") }
    let camera = pickCamera(args.options["camera"])
    guard let source = CameraFrameSource(cameraID: camera.id) else { fail("camera vanished") }
    let hub = FrameHub()
    do { try await source.start { hub.ingest($0) } } catch { fail("cannot start: \(error.localizedDescription)") }
    // Let the exposure settle before taking the picture.
    try? await Task.sleep(nanoseconds: 2_000_000_000)
    do {
        let started = Date()
        let image = try await hub.captureStill(frames: Int(args.options["frames"] ?? "1") ?? 1)
        let url = URL(fileURLWithPath: out)
        let format: ImageFileFormat = url.pathExtension.lowercased() == "png" ? .png : .jpeg(quality: 0.95)
        try ImageFiles.write(image, to: url, format: format)
        print(String(format: "%@: %dx%d from %@ in %.2f s", out, image.width, image.height, camera.name,
                     Date().timeIntervalSince(started)))
    } catch {
        fail("capture failed: \(error.localizedDescription)")
    }
    source.stop()

case "layout":
    guard let path = args.positional.first else { fail("layout needs a photo") }
    do {
        var photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
        // `--rotate D` turns the photograph first, clockwise, to check the measure of the tilt.
        if let turn = args.options["rotate"].flatMap(Double.init) {
            guard let turned = photo.rotated(byDegrees: turn) else { fail("cannot turn the photograph") }
            photo = turned
        }
        guard let layout = PageLayoutDetector.detect(in: photo, expectGutter: true) else { fail("no paper found") }
        let p = layout.paper
        print(String(format: "paper x %.0f-%.0f, y %.0f-%.0f, gutter x=%.0f (%.1f %% of the paper), tilt %.1f°",
                     p.minX, p.maxX, p.minY, p.maxY, layout.gutterX ?? -1,
                     100 * ((layout.gutterX ?? 0) - p.minX) / p.width, layout.tiltDegrees ?? .nan))
        let made = CapturePipeline(dewarper: nil).makePages(from: photo, mode: .spread)
        print("pages " + made.pages.map { "\($0.image.width)×\($0.image.height)" }.joined(separator: ", ")
              + (made.straightened.map { String(format: ", turned back %.1f°", $0) } ?? ""))
    } catch {
        fail(error.localizedDescription)
    }

case "classify":
    // One line per photograph, of books or loose: its name, then what the automatic mode decides, with the shape of
    // the paper (width over height) and where the fold is, as a fraction of the paper's width.
    guard !args.positional.isEmpty else { fail("classify needs books or photographs") }
    func classify(_ url: URL, label: String) throws {
        let layout = PageLayoutDetector.detect(in: try ImageFiles.loadPixels(url), expectGutter: true)
        let shape: String = layout.map { String(format: "%.2f", $0.paper.width / $0.paper.height) } ?? "-"
        var fold = "-"
        if let layout, let g = layout.gutterX { fold = String(format: "%.2f", (g - layout.paper.minX) / layout.paper.width) }
        print("\(label)\t\(CaptureMode.automatic(for: layout).rawValue)\twidth/height \(shape)\tfold \(fold)")
    }
    for path in args.positional {
        let url = URL(fileURLWithPath: path)
        do {
            if let book = try? Book.open(url) {
                let manifest = book.manifest
                for record in manifest.captures {
                    let label = "\(book.folder.lastPathComponent) \(record.id) \(manifest.role(of: record).rawValue), taken as \(record.mode.rawValue)"
                    try classify(book.url(for: record.original), label: label)
                }
            } else {
                try classify(url, label: url.lastPathComponent)
            }
        } catch {
            fail("\(path): \(error.localizedDescription)")
        }
    }

case "dewarp":
    guard args.positional.count == 2 else { fail("dewarp needs PAGE and OUT") }
    guard let dewarper = makeDewarper(bicubic: !args.flags.contains("bilinear")) else { fail("no model") }
    do {
        let page = try ImageFiles.loadPixels(URL(fileURLWithPath: args.positional[0]))
        let started = Date()
        let flat = try dewarper.dewarp(page)
        let seconds = Date().timeIntervalSince(started)
        let out = URL(fileURLWithPath: args.positional[1])
        try ImageFiles.write(flat, to: out, format: out.pathExtension.lowercased() == "png" ? .png : .jpeg(quality: 0.92))
        print(String(format: "%dx%d -> %dx%d in %.2f s", page.width, page.height, flat.width, flat.height, seconds))
    } catch {
        fail(error.localizedDescription)
    }

case "process":
    guard let bookPath = args.options["book"], !args.positional.isEmpty else { fail("process needs PHOTO... --book FOLDER") }
    let book = openOrCreateBook(bookPath, title: args.options["title"])
    let pipeline = CapturePipeline(dewarper: makeDewarper())
    configureLight(pipeline)
    let mode = parseMode(args.options["mode"])
    let role = PageRole(rawValue: args.options["role"] ?? "page") ?? .page
    for path in args.positional {
        do {
            let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
            let started = Date()
            let record = try pipeline.add(photo: photo, to: book, mode: mode, role: role)
            // A role asked for is a role marked: `--role page` keeps a first picture of one page from being taken for
            // the cover (`BookManifest.assumedCovers`).
            if args.options["role"] != nil { try book.setRole(role, forCapture: record.id) }
            print(String(format: "%@  (%.2f s)", describe(record), Date().timeIntervalSince(started)))
        } catch {
            fail("\(path): \(error.localizedDescription)")
        }
    }
    print("book: \(book.folder.path) — \(book.manifest.pageCount) pages")

case "roles":
    // One line per capture, in the order of the book (covers first and last): its id, its shape, its role in the book,
    // and whether that role was marked or is assumed from its place; the export, the strip and the warning of skipped
    // pages go by the same roles (`BookManifest.role(of:)`).
    guard let bookPath = args.positional.first else { fail("roles needs a book folder") }
    do {
        let book = try Book.open(URL(fileURLWithPath: bookPath))
        if let text = args.options["set"] {
            guard let id = args.options["capture"], let role = PageRole(rawValue: text) else {
                fail("roles --set needs --capture ID and page, frontCover or backCover")
            }
            try book.setRole(role, forCapture: id)
        }
        let manifest = book.manifest
        var seen = Set<String>()
        for entry in manifest.orderedPages where seen.insert(entry.capture.id).inserted {
            let how = manifest.roleIsAssumed(entry.capture.id) ? "assumed from its place" : entry.capture.roleIsGiven ? "marked" : "-"
            print("\(entry.capture.id)\t\(entry.capture.mode.rawValue)\t\(entry.role.rawValue)\t\(how)")
        }
    } catch {
        fail(error.localizedDescription)
    }

case "simulate":
    guard let folder = args.positional.first, let bookPath = args.options["book"] else {
        fail("simulate needs FOLDER --book FOLDER")
    }
    let urls = SimulatedFrameSource.images(in: URL(fileURLWithPath: folder))
    guard !urls.isEmpty else { fail("no pictures in \(folder)") }
    var timing = SimulatedFrameSource.Timing()
    timing.holdSeconds = Double(args.options["hold"] ?? "3") ?? 3
    let source = SimulatedFrameSource(imageURLs: urls, timing: timing)
    let book = openOrCreateBook(bookPath, title: args.options["title"])
    let pipeline = CapturePipeline(dewarper: makeDewarper())
    let hub = FrameHub()
    hub.autoCaptureEnabled = true
    hub.onAutoTrigger = {
        Task {
            do {
                let photo = try await hub.captureStill()
                let record = try pipeline.add(photo: photo, to: book, mode: .spread, byAuto: true)
                print("auto: " + describe(record))
            } catch {
                print("auto capture failed: \(error.localizedDescription)")
            }
        }
    }
    do { try await source.start { hub.ingest($0) } } catch { fail("cannot start: \(error.localizedDescription)") }
    let seconds = Double(args.options["seconds"] ?? "") ?? (Double(urls.count) * (timing.holdSeconds + timing.turnSeconds) + 4)
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9))
    source.stop()
    print("book: \(book.folder.path) — \(book.manifest.captures.count) captures, \(book.manifest.pageCount) pages")

case "reprocess":
    guard let bookPath = args.positional.first else { fail("reprocess needs a book folder") }
    do {
        let book = try Book.open(URL(fileURLWithPath: bookPath))
        let pipeline = CapturePipeline(dewarper: makeDewarper())
        configureLight(pipeline)
        let ids = args.options["capture"].map { [$0] } ?? book.manifest.captures.map(\.id)
        for id in ids {
            let started = Date()
            let record = try pipeline.reprocess(captureID: id, in: book, mode: args.options["mode"].map { parseMode($0) })
            print(String(format: "%@  (%.2f s)", describe(record), Date().timeIntervalSince(started)))
        }
    } catch {
        fail(error.localizedDescription)
    }

case "export":
    guard let bookPath = args.positional.first else { fail("export needs a book folder") }
    do {
        let book = try Book.open(URL(fileURLWithPath: bookPath))
        if let pdf = args.options["pdf"] {
            try BookExporter.exportPDF(book: book, to: URL(fileURLWithPath: pdf))
            print("wrote \(pdf)")
        } else if let folder = args.options["folder"] {
            let files = try BookExporter.exportFolder(book: book, to: URL(fileURLWithPath: folder))
            print("wrote \(files.count) files to \(folder)")
        } else {
            fail("export needs --pdf FILE or --folder DIR")
        }
    } catch {
        fail(error.localizedDescription)
    }

case "move":
    guard let bookPath = args.positional.first, let id = args.options["capture"] else { fail("move needs a book folder and --capture ID") }
    do {
        let book = try Book.open(URL(fileURLWithPath: bookPath))
        if let other = args.options["to"] {
            let target = try Book.open(URL(fileURLWithPath: other))
            let keep = args.flags.contains("keep-in-replaced")
            let transfer = try Book.transferCapture(id: id, from: book, to: target, discard: keep ? { $0 } : Book.moveToTrash)
            print("\(transfer.formerID) → \(target.folder.lastPathComponent): \(describe(transfer.record))")
            print("files left: \(transfer.formerFiles?.path ?? "in \(book.folder.path)")")
        } else if let text = args.options["position"], let position = Int(text), position >= 1 {
            try book.moveCapture(id: id, toRunPosition: position - 1)
            print(book.manifest.orderedPages.map { $0.capture.id }.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
                .joined(separator: " "))
        } else {
            fail("move needs --position N (from 1) or --to BOOK")
        }
    } catch {
        fail(error.localizedDescription)
    }

case "hammer":
    // For the tests of the lock between processes (BookOwnershipTests), several processes writing one book at once:
    // `hammer BOOK MODE COUNT TAG` writes one book COUNT times from this process (MODE: append, rename, remove,
    // reorder) and prints what it did, one line each (ADD id, DEL id), then ERRORS n.
    guard args.positional.count == 4, let count = Int(args.positional[2]) else { fail("hammer BOOK MODE COUNT TAG") }
    let mode = args.positional[1], tag = args.positional[3]
    guard let book = try? Book.open(URL(fileURLWithPath: args.positional[0])) else { fail("no book") }
    var errors = 0
    for i in 0..<count {
        do {
            switch mode {
            case "append":
                let id = try book.reserveCaptureID()
                try book.append(CaptureRecord(id: id, date: Date(), mode: .raw, role: .page, engine: "none",
                                              original: "originals/\(id)-\(tag).jpg", originalWidth: 1, originalHeight: 1,
                                              pages: [PageRecord(id: id, file: "pages/\(id)-\(tag).jpg", side: .single,
                                                                 width: 1, height: 1)]))
                print("ADD \(id)")
            case "rename":
                if let id = book.manifest.captures.randomElement()?.id { try book.setName("\(tag)-\(i)", forCapture: id) }
            case "remove":
                if let id = book.manifest.captures.filter({ $0.engine == "none" }).randomElement()?.id {
                    try book.removeCapture(id: id)
                    print("DEL \(id)")
                }
            case "reorder":
                let pages = book.manifest.captures.map(\.id)
                if let id = pages.randomElement() { try book.moveCapture(id: id, toRunPosition: Int.random(in: 0..<pages.count)) }
            default:
                fail("hammer: unknown mode \(mode)")
            }
        } catch {
            errors += 1
        }
    }
    print("ERRORS \(errors)")

case "light":
    let sub = args.positional.first ?? ""
    let rest = Array(args.positional.dropFirst())
    let percent = { (v: Double) in String(format: "%.1f %%", v * 100) }
    switch sub {
    case "calibrate":
        guard let path = rest.first else { fail("light calibrate needs a photograph of white paper") }
        do {
            let photo = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
            let started = Date()
            let field = try LightField.measure(whiteSheet: photo, scanner: args.options["scanner"])
            print(String(format: "measured in %.2f s: paper over %.0f %% × %.0f %% of the picture, map %.1f %% from the paper",
                         Date().timeIntervalSince(started), field.paper.width * 100, field.paper.height * 100,
                         field.fitError * 100))
            print("evenness of the paper: \(percent(field.evennessBefore)) before, \(percent(field.evennessAfter)) after")
            print(String(format: "white at %.4f (sRGB %.1f)", field.white, 255 * pow(field.white, 1 / 2.4) * 1.055 - 0.055 * 255))
            if let out = args.options["out"] {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(field).write(to: URL(fileURLWithPath: out))
                print("written: \(out)")
            } else if !args.flags.contains("dry") {
                let url = try LightFieldStore().save(field)
                print("kept: \(url.path)")
            }
        } catch {
            fail(error.localizedDescription)
        }
    case "list":
        for field in LightFieldStore().all() {
            print("\(field.date)  \(field.scanner ?? "unknown scanner")  \(field.width)x\(field.height)  evenness \(percent(field.evennessBefore)) → \(percent(field.evennessAfter))  id \(field.id)")
        }
    case "correct":
        guard rest.count == 2 else { fail("light correct needs PHOTO and OUT") }
        let pipeline = CapturePipeline(dewarper: nil)
        configureLight(pipeline)
        do {
            var image = try ImageFiles.loadPixels(URL(fileURLWithPath: rest[0]))
            let started = Date()
            if let field = pipeline.lightField {
                guard field.fits(image) else { fail("the map was measured on \(field.width)x\(field.height) photographs") }
                image = field.correct(image)
            }
            let mapped = Date().timeIntervalSince(started)
            if args.flags.contains("level") {
                image = PaperLevel.level(image, white: pipeline.lightField?.white ?? PaperLevel.uncorrectedWhite)
            }
            let out = URL(fileURLWithPath: rest[1])
            try ImageFiles.write(image, to: out, format: out.pathExtension.lowercased() == "png" ? .png : .jpeg(quality: 0.95))
            print(String(format: "map %.3f s, all %.3f s; evenness %@", mapped, Date().timeIntervalSince(started),
                         percent(LightField.evenness(of: image))))
        } catch {
            fail(error.localizedDescription)
        }
    case "evenness":
        for path in rest {
            do {
                let image = try ImageFiles.loadPixels(URL(fileURLWithPath: path))
                print("\(percent(LightField.evenness(of: image)))\t\(path)")
            } catch {
                fail("\(path): \(error.localizedDescription)")
            }
        }
    default:
        fail("light calibrate | list | correct | evenness")
    }

default:
    print(usage)
    exit(command == "help" || command == "--help" ? 0 : 1)
}
