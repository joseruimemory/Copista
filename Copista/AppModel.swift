import AVFoundation
import AppKit
import CopistaKit
import CoreVideo
import Foundation
import ImageIO
import Observation
import os

/// Where Copista keeps its settings: the user's own defaults (`com.duodsgn.Copista`) in use; in a check (`-moveCheck`,
/// `-watchCheck`), a domain of the checks' own, emptied when the check starts and when it quits. A check changes the
/// scans' folder, the scan open and the simulated scanner's folder as it goes, and until 0.2.2 those went into the
/// user's settings: Copista then opened on a check's folder, with a scan in a temporary folder. The launch arguments
/// (`-libraryPath FOLDER`) are read in both. Every setting of the app, and every `@AppStorage`, goes through `store`.
enum CopistaDefaults {
    /// The checks' own domain.
    static let checkDomain = "com.duodsgn.Copista.checks"

    /// Copista is running a check (`-moveCheck FOLDER` or `-watchCheck FOLDER`, read from the launch arguments).
    static let isCheck = checkFolder != nil

    /// The folder a check works in, from its launch argument.
    static var checkFolder: URL? {
        ["moveCheck", "watchCheck"].lazy.compactMap { UserDefaults.standard.string(forKey: $0) }.first { !$0.isEmpty }
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    static let store: UserDefaults = {
        guard isCheck, let checks = UserDefaults(suiteName: checkDomain) else { return .standard }
        // What an earlier check left is not this one's.
        checks.removePersistentDomain(forName: checkDomain)
        return checks
    }()

    /// At the end of a check: nothing of it is kept.
    static func forgetCheck() {
        guard isCheck else { return }
        store.removePersistentDomain(forName: checkDomain)
    }
}

/// Where the live picture comes from.
enum SourceChoice: Hashable {
    case camera(String)
    case simulator
}

enum CameraState: Equatable {
    case off
    case starting
    case running(String)
    /// The scanner is not connected. Copista waits for it calmly, and starts it by itself when it is plugged in.
    case noScanner
    /// The camera could not start, or stopped: said on the glass, with Try Again.
    case failed(String)
}

/// A message about something the user did that failed (an export, a book that would not open), shown in an alert
/// until it is dismissed. Each has its own identity: the alert shows one message from start to end.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    let text: String
}

enum DewarperState: Equatable {
    case loading
    case ready
    case missing(String)
}

/// The latest live frame, handed from the video queue to the preview view without going through SwiftUI.
final class PreviewBridge: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer: CVPixelBuffer?
    var onNewFrame: (@Sendable () -> Void)?

    func publish(_ pixelBuffer: CVPixelBuffer) {
        lock.lock()
        buffer = pixelBuffer
        lock.unlock()
        onNewFrame?()
    }

    func latest() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    func clear() {
        lock.lock()
        buffer = nil
        lock.unlock()
    }
}

/// A photograph in a scan: the scan's folder, and the photograph's number there.
struct CapturePlace: Hashable, Sendable {
    let folder: String
    let id: String

    init(_ folder: URL, _ id: String) {
        self.folder = Self.key(folder)
        self.id = id
    }

    var url: URL { URL(fileURLWithPath: folder, isDirectory: true) }

    static func key(_ folder: URL) -> String { folder.standardizedFileURL.path }
}

/// Where each photograph moved to another scan went, under its new number. An undo or a redo names a photograph
/// where it was when the step was made, and finds it through here, however often it has moved since. Written on the
/// processing queue as each move is made, read anywhere.
final class CaptureTrail: @unchecked Sendable {
    private let lock = NSLock()
    private var next: [CapturePlace: CapturePlace] = [:]

    func moved(_ from: CapturePlace, to: CapturePlace) {
        lock.withLock { next[from] = to }
    }

    /// Where the photograph that was at `place` is now. Numbers are never reused in a scan, so the trail has no loops.
    func current(_ place: CapturePlace) -> CapturePlace {
        lock.withLock {
            var here = place
            for _ in 0..<10_000 {
                guard let later = next[here] else { break }
                here = later
            }
            return here
        }
    }
}

/// One move of a photograph to another scan: dropped (or chosen in the page's menu), redone, or moved back by an undo.
/// Its undo (or redo) is registered at once, with this object as the target, and the move is made later, on the
/// processing queue; what the step after it needs is filled in here as it happens.
final class PageMove: @unchecked Sendable {
    /// The photograph where it was first known (found where it is now through `CaptureTrail`), and the two scans.
    let photo: CapturePlace
    let from: URL
    let to: URL
    /// For the move back of an undo: the move it undoes, whose photograph goes back to the place it had.
    let undoing: PageMove?

    private let lock = NSLock()
    private var transfer: Book.Transfer?
    /// The move as made (on the processing queue).
    var result: Book.Transfer? {
        get { lock.withLock { transfer } }
        set { lock.withLock { transfer = newValue } }
    }

    // On the main thread only.
    var isDone = false
    var failed = false
    /// Where the scan it left went in the Trash, when it was its last photograph.
    var sourceInTrash: URL?
    var waiting: [() -> Void] = []

    init(photo: CapturePlace, from: URL, to: URL, undoing: PageMove?) {
        self.photo = photo
        self.from = from
        self.to = to
        self.undoing = undoing
    }
}

/// A value filled in later, by a step that has not been done yet.
final class Box<Value> {
    var value: Value?
}

/// The state of the application. Everything the views show comes from here.
@MainActor
@Observable
final class AppModel {
    // MARK: Settings (kept in UserDefaults)

    var libraryURL: URL {
        didSet { CopistaDefaults.store.set(libraryURL.path, forKey: Keys.library); reloadLibrary(); watchLibrary() }
    }
    var simulatorFolder: URL? {
        didSet { CopistaDefaults.store.set(simulatorFolder?.path, forKey: Keys.simulator) }
    }
    var rotate180: Bool {
        didSet { CopistaDefaults.store.set(rotate180, forKey: Keys.rotate); pipeline.settings.rotate180 = rotate180 }
    }
    var stillSeconds: Double {
        didSet {
            CopistaDefaults.store.set(stillSeconds, forKey: Keys.stillSeconds)
            var config = hub.autoCaptureConfig
            config.stillSeconds = stillSeconds
            hub.autoCaptureConfig = config
        }
    }
    /// Auto takes a picture only of a page that differs from the last one (`AutoCaptureConfig.onlyNewPages`);
    /// off, every movement followed by stillness is a picture.
    var autoOnlyNewPages: Bool {
        didSet {
            CopistaDefaults.store.set(autoOnlyNewPages, forKey: Keys.onlyNewPages)
            var config = hub.autoCaptureConfig
            config.onlyNewPages = autoOnlyNewPages
            hub.autoCaptureConfig = config
        }
    }
    /// Frames averaged per picture (1, 2 or 4): more frames, less noise, a little slower.
    var framesPerPicture: Int {
        didSet { CopistaDefaults.store.set(framesPerPicture, forKey: Keys.frames) }
    }
    var keepOriginalsAsPNG: Bool {
        didSet {
            CopistaDefaults.store.set(keepOriginalsAsPNG, forKey: Keys.png)
            pipeline.settings.originalFormat = keepOriginalsAsPNG ? .png : .jpeg(quality: 0.95)
        }
    }
    var playSound: Bool {
        didSet { CopistaDefaults.store.set(playSound, forKey: Keys.sound) }
    }
    /// The scanner's picture set from the light on the paper, not from the black mat its auto-exposure mostly sees:
    /// a light cover is no longer burnt out. On by default until the
    /// light is calibrated, off by default after: the map is measured with the scanner's own tone, which this changes,
    /// and the pages are then levelled anyway. Off, the scanner as it is.
    var measureLightOnPaper: Bool {
        didSet {
            CopistaDefaults.store.set(measureLightOnPaper, forKey: Keys.paperExposure)
            if measureLightOnPaper { attachPaperLight() } else { detachPaperLight() }
        }
    }
    /// Correct the light of the pages: the scanner's light map, when the light has been calibrated, taken off every
    /// photograph before it is cut, and each page levelled by its own paper, with the paper at sRGB 238. On by
    /// default; the untouched photographs are never changed.
    var correctLight: Bool {
        didSet {
            CopistaDefaults.store.set(correctLight, forKey: Keys.correctLight)
            pipeline.settings.correctLight = correctLight
        }
    }
    /// The light map of the scanner connected now (or, with none connected, the newest one, for making pages again),
    /// from Application Support. Nil until the light is calibrated.
    private(set) var lightField: LightField? {
        didSet { pipeline.lightField = lightField }
    }
    /// The light is being measured on white paper.
    private(set) var isCalibratingLight = false
    /// Scale applied to new books (pixels per inch), from the last calibration.
    var defaultDPI: Double? {
        didSet { CopistaDefaults.store.set(defaultDPI, forKey: Keys.dpi) }
    }

    // MARK: Capture controls

    /// The automatic mode by default: each photograph is made into an open book or a single page, as it is.
    var mode: CaptureMode = .auto
    /// Copista's own detector takes the picture when the page is still.
    var autoCapture = false {
        didSet { applyAutoCapture() }
    }
    var showGrid = true
    var showOutline = true
    /// An outline fixed by hand on the live picture (in fractions of the picture). While it is set, every picture
    /// is cut there instead of where the paper is detected.
    var fixedLayout: PageLayout?

    // MARK: Live state

    var cameras: [CameraInfo] = []
    /// What Copista takes the pictures with instead of the scanner: a camera or the simulator picked in the camera
    /// menu, until the app quits. It is never saved and never taken by itself: Copista starts the scanner and nothing
    /// else (a saved choice could open an iPhone through Continuity Camera while the scanner is unplugged).
    private(set) var pickedSource: SourceChoice?
    var cameraState: CameraState = .off
    var liveStatus = LiveStatus()
    var dewarperState: DewarperState = .loading
    var isTakingPicture = false
    var pendingProcessing = 0
    /// The alert: a message about an action of the user's that failed. It changes only from nothing to a message, and
    /// back when the user dismisses it; a message that comes meanwhile waits for its turn. SwiftUI crashes (macOS
    /// 26.5) when the model clears the message of an alert on screen: the sheet closes in the middle of an update.
    /// Problems of the camera never come here: they are said on the glass, or on the status row.
    private(set) var notice: Notice?
    /// A passing problem while the picture runs (a picture not taken, say), said on the status row for a few seconds.
    private(set) var liveNotice: String?
    var flash = false

    // MARK: Books

    var books: [BookSummary] = []
    private(set) var book: Book?
    var manifest: BookManifest?
    var selectedCaptureID: String?
    /// When set, the next picture replaces this capture instead of being added at the end.
    var replacingCaptureID: String?
    /// The capture whose cut is being adjusted by hand (shows the crop editor).
    var croppingCaptureID: String?

    // MARK: Machinery

    let hub = FrameHub()
    let preview = PreviewBridge()
    @ObservationIgnored private var frameSource: FrameSource?
    /// Sets the scanner's tone from the paper while the camera has the scanner (`measureLightOnPaper`).
    @ObservationIgnored private var paperLight: PaperLight?
    /// The camera taking the pictures now, when it is a camera (for the light on the paper).
    @ObservationIgnored private var runningCameraID: String?
    /// The start or stop of the sources under way: they follow one another, never overlap.
    @ObservationIgnored private var switching: Task<Void, Never>?
    @ObservationIgnored private var pipeline: CapturePipeline
    @ObservationIgnored private let lightStore = LightFieldStore()
    @ObservationIgnored private let processingQueue = DispatchQueue(label: "copista.processing", qos: .userInitiated)
    @ObservationIgnored private var deviceObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var waitingNotices: [Notice] = []
    @ObservationIgnored private var noticeClosing = false
    @ObservationIgnored private var liveNoticeTask: Task<Void, Never>?
    /// The start by itself when the scanner is plugged in, and when the last one was.
    @ObservationIgnored private var automaticStart: Task<Void, Never>?
    @ObservationIgnored private var lastAutomaticStart = Date.distantPast
    /// For checks without unplugging the scanner (`-hideScannerSeconds N`): until then, the scanner is left out of the
    /// cameras, as if it were not connected.
    @ObservationIgnored private var scannerHiddenUntil: Date?
    /// The moves to other scans asked for and not done yet, and what waits for none to be under way.
    @ObservationIgnored private var movesUnderWay = 0
    @ObservationIgnored private var afterMoves: [() -> Void] = []
    @ObservationIgnored let trail = CaptureTrail()
    /// What is being written to each scan (by folder), and what waits for nothing to be (`hold`).
    @ObservationIgnored private var writesUnderWay: [String: Int] = [:]
    @ObservationIgnored private var afterWrites: [String: [() -> Void]] = [:]
    /// The scans on their way to the Trash: not opened again.
    @ObservationIgnored private var goingToTrash: Set<String> = []
    /// The scans' folder and the open scan's folder, watched for changes made in the Finder (`watchLibrary`).
    @ObservationIgnored private var libraryWatch: FolderWatch?
    @ObservationIgnored private var volumeObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var bookWatch: FolderWatch?
    /// Where the pictures of a scan that went away while they were being made are kept (`rescue`).
    @ObservationIgnored nonisolated let rescues = RescuedPictures()
    /// The main window's undo manager (`ContentView`): the menu's «Move to Trash» registers its undo there.
    @ObservationIgnored weak var windowUndoManager: UndoManager?
    /// The disk the open scan is on, and a scan closed because its disk went: opened again when the disk comes back.
    @ObservationIgnored private var openBookVolume: URL?
    @ObservationIgnored private var waitingForDisk: URL?
    /// For the checks only (`-watchCheck`): runs on the processing queue before a picture is made into its scan.
    @ObservationIgnored var checkBeforeStoring: (@Sendable () -> Void)?

    /// For the checks: whether a move to another scan is under way, and where the last scan put in the Trash went.
    var movesPending: Int { movesUnderWay }
    @ObservationIgnored private(set) var lastTrashed: URL?

    /// Copista is running a check (`-moveCheck`), hidden: no alert is shown, and its window is never seen. Its settings
    /// are kept apart from the user's (`CopistaDefaults`).
    static let isCheck = CopistaDefaults.isCheck

    static let log = Logger(subsystem: "com.duodsgn.Copista", category: "app")

    private enum Keys {
        static let warnSkipped = "warnSkippedPages"
        static let library = "libraryPath"
        static let simulator = "simulatorFolder"
        static let rotate = "rotate180"
        static let stillSeconds = "stillSeconds"
        static let frames = "framesPerPicture"
        static let onlyNewPages = "autoOnlyNewPages"
        static let png = "originalsAsPNG"
        static let sound = "playSound"
        static let dpi = "defaultDPI"
        static let lastBook = "lastBookPath"
        static let paperExposure = "measureLightOnPaper"
        static let correctLight = "correctLight"
    }

    init() {
        let defaults = CopistaDefaults.store
        if let path = defaults.string(forKey: Keys.library) {
            libraryURL = URL(fileURLWithPath: path, isDirectory: true)
        } else if let folder = CopistaDefaults.checkFolder {
            // A check without `-libraryPath` works in its own folder, never in the user's scans.
            libraryURL = folder
        } else {
            libraryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Copista", isDirectory: true)
        }
        simulatorFolder = defaults.string(forKey: Keys.simulator).map { URL(fileURLWithPath: $0, isDirectory: true) }
        rotate180 = defaults.bool(forKey: Keys.rotate)
        stillSeconds = defaults.object(forKey: Keys.stillSeconds) as? Double ?? 0.8
        framesPerPicture = defaults.object(forKey: Keys.frames) as? Int ?? 1
        autoOnlyNewPages = defaults.bool(forKey: Keys.onlyNewPages)
        keepOriginalsAsPNG = defaults.bool(forKey: Keys.png)
        playSound = defaults.object(forKey: Keys.sound) as? Bool ?? true
        warnSkippedPages = defaults.object(forKey: Keys.warnSkipped) as? Bool ?? true
        // `bool(forKey:)` also reads «NO» given as an argument (`-measureLightOnPaper NO`), which is a string there.
        // Without a choice of the user's: on until the light is calibrated, off after.
        measureLightOnPaper = defaults.object(forKey: Keys.paperExposure) == nil
            ? LightFieldStore().latest() == nil : defaults.bool(forKey: Keys.paperExposure)
        let correctsLight = defaults.object(forKey: Keys.correctLight) == nil ? true : defaults.bool(forKey: Keys.correctLight)
        correctLight = correctsLight
        defaultDPI = defaults.object(forKey: Keys.dpi) as? Double

        var settings = PipelineSettings()
        settings.rotate180 = defaults.bool(forKey: Keys.rotate)
        settings.originalFormat = defaults.bool(forKey: Keys.png) ? .png : .jpeg(quality: 0.95)
        settings.correctLight = correctsLight
        pipeline = CapturePipeline(dewarper: nil, settings: settings)

        var config = AutoCaptureConfig()
        config.stillSeconds = stillSeconds
        config.onlyNewPages = autoOnlyNewPages
        hub.autoCaptureConfig = config

        let bridge = preview
        hub.onPreviewFrame = { bridge.publish($0) }
        hub.onStatus = { [weak self] status in
            Task { @MainActor in self?.liveStatus = status }
        }
        hub.onAutoTrigger = { [weak self] in
            Task { @MainActor in await self?.takePicture(automatic: true) }
        }

        reloadLibrary()
        watchLibrary()
        observeUndoForTheMenu()
        if let last = defaults.string(forKey: Keys.lastBook), let opened = try? Book.open(URL(fileURLWithPath: last)) {
            setBook(opened)
        }
        loadDewarper()
        // For checks of the «no scanner» path with the scanner plugged in: `-hideScannerSeconds N` leaves the scanner
        // out of the cameras for N seconds, then lists it as if it had just been plugged in. Nothing is stored.
        let hidden = defaults.double(forKey: "hideScannerSeconds")
        if hidden > 0 {
            scannerHiddenUntil = Date().addingTimeInterval(hidden)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(hidden * 1_000_000_000))
                self.scannerHiddenUntil = nil
                Self.log.info("check: the scanner is listed again, as if just plugged in")
                self.camerasChanged()
            }
        }
        refreshCameras()
        observeDevices()
        // For screenshots and checks: `-showColumnGridAtLaunch YES` (or NO) switches the column grid once, at launch.
        // It is written to the stored key, so the Dev menu and the toolbar can still switch the grid: an argument
        // named like the stored key would shadow every change for as long as the app runs.
        if defaults.object(forKey: "showColumnGridAtLaunch") != nil {
            defaults.set(defaults.bool(forKey: "showColumnGridAtLaunch"), forKey: ColumnGrid.defaultsKey)
        }
        // For screenshots and checks: `-fixOutline YES` starts with a fixed outline in the middle of the picture.
        if defaults.bool(forKey: "fixOutline") {
            fixedLayout = PageLayout(paper: CGRect(x: 0.25, y: 0.06, width: 0.5, height: 0.88), gutterX: 0.5)
        }
        // For screenshots and checks: `-openCropEditor c0004` opens the crop editor on that capture.
        if let id = defaults.string(forKey: "openCropEditor"), manifest?.captures.contains(where: { $0.id == id }) == true {
            selectedCaptureID = id
            croppingCaptureID = id
        }
        // For checks of moving pages without the mouse: `-moveCheck FOLDER` moves photographs among the scans copied
        // into FOLDER, undoes and redoes, writes what it found to FOLDER/resultado.txt and quits (`MoveCheck.swift`).
        // Only on copies, and with a build of its own bundle identifier, which keeps its own settings.
        if let folder = defaults.string(forKey: "moveCheck"), !folder.isEmpty {
            Task { await self.runMoveCheck(in: URL(fileURLWithPath: folder, isDirectory: true)) }
        }
        // `-watchCheck FOLDER`: the scans' folder watched, scans renamed and taken away while open and while a picture
        // is being made, «Move to Trash» from the menu, and «Move Right» refused for a page moving out
        // (`WatchCheck.swift`); hidden, on copies, as `-moveCheck`.
        if let folder = defaults.string(forKey: "watchCheck"), !folder.isEmpty {
            Task { await self.runWatchCheck(in: URL(fileURLWithPath: folder, isDirectory: true)) }
        }
        // For screenshots: `-showSettingsTabs "capture scale"` opens the settings on each of these tabs in turn, six
        // seconds each, and leaves the last one open. The tab is stored, as when it is clicked: end on the one shown
        // before.
        if let tabs = defaults.string(forKey: "showSettingsTabs")?.split(separator: " ").map(String.init), !tabs.isEmpty {
            Task { await self.showSettingsTabs(tabs) }
        }
    }

    // MARK: - Dewarper

    private func loadDewarper() {
        guard UVDocModel.isAvailable else {
            dewarperState = .missing(String(localized: "The UVDoc model is not in this build; pages are split but not flattened."))
            return
        }
        let settings = pipeline.settings
        Task.detached(priority: .userInitiated) {
            do {
                let dewarper = UVDocDewarper(model: try UVDocModel())
                await MainActor.run {
                    self.pipeline = CapturePipeline(dewarper: dewarper, settings: settings)
                    self.pipeline.settings = settings
                    self.dewarperState = .ready
                }
            } catch {
                await MainActor.run { self.dewarperState = .missing(error.userMessage) }
            }
        }
    }

    // MARK: - Cameras

    /// The scanner among the cameras, when it is connected: the first camera that can be one (`CameraInfo.canBeScanner`,
    /// a USB camera that is not Apple's).
    var scanner: CameraInfo? { cameras.first(where: Self.isScanner) }

    static func isScanner(_ camera: CameraInfo) -> Bool { camera.canBeScanner }

    /// Lists the cameras connected now. Listing them starts none.
    func refreshCameras() {
        var found = CameraFrameSource.cameras()
        if let until = scannerHiddenUntil, Date() < until { found.removeAll(where: Self.isScanner) }
        cameras = found
        chooseLightField()
    }

    /// The light map for the pictures: the newest one of the scanner connected, by its USB identity (none if it has not
    /// been calibrated); with no scanner connected, the newest of all, so that pages can be made again.
    private func chooseLightField() {
        let chosen: LightField?
        if let scanner, let identity = ScannerIdentity.of(cameraID: scanner.id) {
            chosen = lightStore.latest(for: identity)
        } else {
            chosen = lightStore.latest()
        }
        if chosen?.id != lightField?.id { lightField = chosen }
        pipeline.lightField = chosen
    }

    private func observeDevices() {
        let center = NotificationCenter.default
        for name in [NSNotification.Name.AVCaptureDeviceWasConnected, .AVCaptureDeviceWasDisconnected] {
            deviceObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.camerasChanged() }
            })
        }
    }

    /// A camera came or went. When Copista is waiting for the scanner and it is plugged in, it is started by itself.
    /// Nothing else starts by itself: not another camera, and not a start that failed, which waits for Try Again.
    private func camerasChanged() {
        refreshCameras()
        guard cameraState == .noScanner, scanner != nil, automaticStart == nil else { return }
        // At most one start by itself every 5 seconds, should the scanner come and go.
        let delay = max(0, lastAutomaticStart.addingTimeInterval(5).timeIntervalSinceNow)
        automaticStart = Task {
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            await self.serialized {
                guard self.cameraState == .noScanner, self.scanner != nil else { return }
                self.lastAutomaticStart = Date()
                Self.log.info("the scanner is connected: starting it by itself")
                await self.startSources()
            }
            self.automaticStart = nil
        }
    }

    /// A camera or the simulator picked in the camera menu: Copista takes the pictures with it until the app quits. The
    /// choice is not saved: next time, Copista starts the scanner again. Choosing a camera is choosing to take the
    /// pictures with it; a camera that is on changes to this one.
    func choose(_ choice: SourceChoice) {
        if case .camera(let id) = choice, cameras.first(where: { $0.id == id }).map(Self.isScanner) == true {
            pickedSource = nil
        } else {
            pickedSource = choice
        }
        if cameraState != .off {
            Task { await startCamera() }
        }
    }

    /// Whether Copista uses this camera: the one picked, or else the scanner.
    func isChosen(_ camera: CameraInfo) -> Bool {
        if let pickedSource { return pickedSource == .camera(camera.id) }
        return Self.isScanner(camera)
    }

    /// Starts the camera picked, or else the scanner.
    func startCamera() async {
        await serialized { await self.startSources() }
    }

    /// Stops whatever is taking the pictures, and lets go of the scanner.
    func stopCamera() {
        Task { await serialized { await self.stopSources() } }
    }

    /// Runs one start or stop after the one before it has finished: the camera must have let go of the scanner before
    /// it can be taken again.
    @discardableResult
    private func serialized<T>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = switching
        let task = Task { @MainActor () -> T in
            await previous?.value
            return await work()
        }
        switching = Task { @MainActor in _ = await task.value }
        return await task.value
    }

    /// Starts the camera picked, or else the scanner: without it, the calm notice on the glass, and the scanner starts
    /// by itself when it is plugged in.
    private func startSources() async {
        await stopSources()
        if pickedSource == nil, scanner == nil {
            cameraState = .noScanner
            return
        }
        await startCameraSource()
    }

    /// The camera picked, or else the scanner.
    private func startCameraSource() async {
        let choice: SourceChoice
        if let pickedSource {
            choice = pickedSource
        } else if let scanner {
            choice = .camera(scanner.id)
        } else {
            cameraState = .noScanner
            return
        }
        let newSource: FrameSource
        switch choice {
        case .camera(let id):
            // Right after another program lets go of the scanner, its camera can be missing for a moment: wait for it.
            var found = CameraFrameSource(cameraID: id)
            var waited = 0
            while found == nil, waited < 24 {
                if waited == 0 { cameraState = .starting }
                try? await Task.sleep(nanoseconds: 250_000_000)
                waited += 1
                found = CameraFrameSource(cameraID: id)
            }
            if waited > 0 {
                Self.log.info("waited \(Double(waited) * 0.25, format: .fixed(precision: 2)) s for the camera (found: \(found != nil))")
            }
            guard let camera = found else {
                cameraState = pickedSource == nil ? .noScanner : .failed(String(localized: "The camera is not connected."))
                return
            }
            Self.log.info("starting the camera \(camera.displayName, privacy: .public) (\(id, privacy: .public))")
            newSource = camera
        case .simulator:
            guard let folder = simulatorFolder else {
                cameraState = .failed(String(localized: "Choose a folder of pictures for the simulator in Settings."))
                return
            }
            let urls = SimulatedFrameSource.images(in: folder)
            guard !urls.isEmpty else {
                cameraState = .failed(String(localized: "The simulator folder has no pictures."))
                return
            }
            newSource = SimulatedFrameSource(imageURLs: urls, name: String(localized: "Simulated scanner"))
        }
        cameraState = .starting
        hub.reset()
        let usesScanner = pickedSource == nil
        newSource.onInterruption = { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                Self.log.error("the camera stopped: \(error.localizedDescription, privacy: .public)")
                // The scanner unplugged: the calm notice, and it starts again by itself when it is back.
                if usesScanner, case CameraError.disconnected? = error as? CameraError {
                    self.cameraState = .noScanner
                } else {
                    self.cameraState = .failed(error.userMessage)
                }
                self.autoCapture = false
            }
        }
        let hub = self.hub
        do {
            try await newSource.start { hub.ingest($0) }
            frameSource = newSource
            applyAutoCapture()
            cameraState = .running(newSource.displayName)
            if case .camera(let id) = choice {
                runningCameraID = id
                attachPaperLight()
            }
        } catch {
            cameraState = .failed(error.userMessage)
        }
    }

    /// Stops whatever takes the pictures.
    private func stopSources() async {
        // The scanner's own values back first: another program may take the scanner next.
        detachPaperLight()
        runningCameraID = nil
        frameSource?.stop()
        frameSource = nil
        hub.reset()
        preview.clear()
        cameraState = .off
        liveStatus = LiveStatus()
    }

    /// Starts setting the scanner's tone from the paper, when the camera has the scanner and the setting is on. Only
    /// the scanner (a camera picked by hand is left alone). When the scanner's controls cannot be used, it stays as it
    /// is, said in the log.
    private func attachPaperLight() {
        guard measureLightOnPaper, paperLight == nil, let id = runningCameraID,
              let camera = cameras.first(where: { $0.id == id }), Self.isScanner(camera) else { return }
        guard let location = UVCCamera.location(ofCamera: id) else {
            PaperLight.log.info("paper light not used: no USB location in the camera's ID \(id, privacy: .public)")
            return
        }
        do {
            let light = try PaperLight(locationID: location.locationID)
            paperLight = light
            hub.paperLight = light
        } catch {
            PaperLight.log.error("paper light not used, the scanner stays as it is: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Gives the scanner its own values back (when the camera stops, the setting is switched off, the app quits).
    func detachPaperLight() {
        hub.paperLight = nil
        paperLight?.restore()
        paperLight = nil
    }

    private func applyAutoCapture() {
        hub.autoCaptureEnabled = autoCapture
    }

    var isCameraRunning: Bool {
        if case .running = cameraState { return true }
        return false
    }

    /// The scale is measured on the live picture, which is the camera's own frame.
    var canMeasureScale: Bool { isCameraRunning }

    // MARK: - Library and books

    func reloadLibrary() {
        books = Library.books(in: libraryURL)
    }

    func createBook(title: String) {
        do {
            let created = try Book.create(title: title, in: libraryURL, application: Self.applicationName)
            if let defaultDPI { try created.setDPI(defaultDPI) }
            setBook(created)
            reloadLibrary()
        } catch {
            report(error)
        }
    }

    /// Opens a scan of the library: the one object of its folder (`Book.open`), so the window, the processing queue,
    /// the moves and the undo all change the same book.
    func open(_ summary: BookSummary) {
        guard !goingToTrash.contains(CapturePlace.key(summary.folder)) else { return }
        do { setBook(try Book.open(summary.folder)) } catch { report(error) }
    }

    func openBook(at folder: URL) {
        guard !goingToTrash.contains(CapturePlace.key(folder)) else { return }
        do {
            setBook(try Book.open(folder))
            reloadLibrary()
        } catch {
            report(error)
        }
    }

    private func setBook(_ newBook: Book?) {
        book = newBook
        manifest = newBook?.manifest
        selectedCaptureID = manifest?.captures.last?.id
        replacingCaptureID = nil
        CopistaDefaults.store.set(newBook?.folder.path, forKey: Keys.lastBook)
        watchOpenBook()
        // A book made before books had an identity gets one the first time it is opened (`Book.identity`), off the main
        // thread: it is a write of `book.json`, under the scan's lock.
        if let newBook, newBook.manifest.id == nil { processingQueue.async { _ = try? newBook.identity() } }
    }

    // MARK: - Watching the scans' folder

    /// Watches the scans' folder: a scan added, renamed or taken away in the Finder changes the list by itself, a
    /// third of a second later. The kernel tells (`FolderWatch`): nothing is polled,
    /// and a picture written inside a scan does not touch the scans' folder.
    ///
    /// The watch is the kernel's notice on the folder itself (kqueue, through `DispatchSource`), not FSEvents: it holds
    /// the folder open, and ends when its disk goes. So the disk's coming and going is watched too (NSWorkspace): when
    /// a disk is mounted or unmounted, the watch is made again on the scans' folder, if it is there, and the list read
    /// again (otherwise, after the disk is ejected and plugged back, or with it missing at launch, the list no longer
    /// follows the Finder until the app is opened again).
    private func watchLibrary() {
        libraryWatch = FolderWatch(libraryURL, events: [.write, .rename, .delete, .link, .revoke]) { [weak self] in
            Task { @MainActor in self?.libraryChanged() }
        }
        guard volumeObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            volumeObservers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.volumesChanged() }
            })
        }
    }

    /// A disk came or went: the watch made again (the old one ended with the disk), the list read again, and the open
    /// scan checked.
    private func volumesChanged() {
        watchLibrary()
        libraryChanged()
        // The scan closed when its disk went: open again, when nothing else has been opened meanwhile.
        if let folder = waitingForDisk, FileManager.default.fileExists(atPath: folder.appendingPathComponent(Book.manifestName).path) {
            waitingForDisk = nil
            if book == nil {
                openBook(at: folder)
                sayOnStatusRow(String(localized: "The disk is back: the scan is open again."))
            }
        }
    }

    /// The open scan's folder, watched for being renamed, moved or put in the Trash outside Copista.
    private func watchOpenBook() {
        openBookVolume = book.flatMap { try? $0.folder.resourceValues(forKeys: [.volumeURLKey]).volume }
        bookWatch = book.flatMap { book in
            FolderWatch(book.folder, events: [.rename, .delete, .revoke]) { [weak self] in
                Task { @MainActor in self?.openBookMayHaveGone() }
            }
        }
    }

    /// The list read again, and set only if it changed: Copista's own changes have already set it (a picture, a scan
    /// to the Trash), and setting the same list again redraws the window for nothing.
    private func libraryChanged() {
        let fresh = Library.books(in: libraryURL)
        if fresh != books { books = fresh }
        openBookMayHaveGone()
    }

    /// The open scan is no longer where it was (renamed, moved or put in the Trash in the Finder): it is closed, and
    /// the status row says why. Whatever was being written to it finds it gone and goes where `rescue` says; nothing
    /// makes its folder again at the old place. Copista's own Trash (`recycle`) closes the scan before it moves it.
    private func openBookMayHaveGone() {
        guard let book, !goingToTrash.contains(CapturePlace.key(book.folder)),
              ScanWhereabouts.of(book.folder, now: bookWatch?.currentPath, library: libraryURL) != nil else { return }
        Self.log.info("the open scan went away: \(book.folder.path, privacy: .public)")
        // Its disk ejected or pulled out: said so (not «moved or deleted», which is not true), and opened again when
        // the disk is back.
        let mounted = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: []) ?? []
        let unplugged = openBookVolume.map { volume in
            !mounted.contains { $0.standardizedFileURL.path == volume.standardizedFileURL.path }
        } ?? false
        let folder = book.folder
        drag = nil
        croppingCaptureID = nil
        closeBook()
        reloadLibrary()
        if unplugged {
            waitingForDisk = folder
            sayOnStatusRow(String(localized: "The scan's disk was disconnected. The scan opens again when the disk is back."))
        } else {
            sayOnStatusRow(String(localized: "The scan was moved or deleted outside Copista."))
        }
    }


    func refreshManifest() {
        manifest = book?.manifest
    }

    nonisolated static var applicationName: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        return "Copista \(version)"
    }

    // MARK: - Fixed outline

    /// Fixes the outline where it is detected now (or in the middle of the picture), or goes back to detection.
    func toggleFixedOutline() {
        if fixedLayout != nil {
            fixedLayout = nil
        } else if let detected = liveStatus.layout {
            var layout = detected
            if layout.gutterX == nil { layout.gutterX = layout.paper.midX }
            // The fixed outline is upright, as the editor moves it and as the pictures are cut there.
            layout.outline = nil
            fixedLayout = layout
        } else {
            fixedLayout = PageLayout(paper: CGRect(x: 0.15, y: 0.1, width: 0.7, height: 0.8), gutterX: 0.5)
        }
    }

    /// The fixed outline as a cut for a photograph of this size (turned round if the pictures are turned round).
    private func fixedGeometry(width: Int, height: Int, mode: CaptureMode) -> ManualGeometry? {
        guard var layout = fixedLayout else { return nil }
        if rotate180 {
            let p = layout.paper
            layout.paper = CGRect(x: 1 - p.maxX, y: 1 - p.maxY, width: p.width, height: p.height)
            layout.gutterX = layout.gutterX.map { 1 - $0 }
        }
        return ManualGeometry.fromNormalized(layout, mode: mode, width: width, height: height)
    }

    // MARK: - Taking pictures

    var canTakePicture: Bool { book != nil && isCameraRunning && !isTakingPicture }

    func takePicture(automatic: Bool = false) async {
        guard let book, isCameraRunning, !isTakingPicture else { return }
        isTakingPicture = true
        // Written to from the shutter on: the scan is not put in the Trash under the picture.
        hold(book.folder)
        defer { isTakingPicture = false; release(book.folder) }
        let photo: PixelImage
        do {
            photo = try await hub.captureStill(frames: framesPerPicture)
        } catch {
            sayOnStatusRow(error.userMessage)
            return
        }
        pictureTaken()

        // Every picture comes in as a page; the covers are taken from their place (`BookManifest.assumedCovers`), or
        // marked in the inspector or the strip.
        let mode = self.mode, role = PageRole.page, replacing = self.replacingCaptureID
        let manual = fixedGeometry(width: photo.width, height: photo.height, mode: mode)
        replacingCaptureID = nil
        let pipeline = self.pipeline
        store(in: book, replacing: replacing) { into in
            // A picture of the empty mat is dropped only when Auto took it; one taken by hand is kept whole.
            try pipeline.add(photo: photo, to: into, mode: mode, role: role, manual: manual, byAuto: automatic)
        }
    }

    // MARK: Skipped pages

    /// Whether the numbers printed on the pages are read after each picture, to say when pages were skipped.
    var warnSkippedPages: Bool {
        didSet { CopistaDefaults.store.set(warnSkippedPages, forKey: Keys.warnSkipped) }
    }

    /// Reads the printed numbers of a capture just stored, keeps them with its pages, and says whether pages were
    /// skipped before it. On the processing queue.
    nonisolated static func checkNumbers(of record: CaptureRecord, in book: Book) -> SkippedPages.Skip? {
        // Each page file read once, for its numbers and for its small picture (`PageLikeness.remember`).
        let images = record.pages.map { page -> CGImage? in
            CGImageSourceCreateWithURL(book.url(for: page.file) as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        }
        let read = images.map { $0.map(PrintedNumbers.read) ?? [] }
        // Through `SkippedPages.afterCapture`; every number read is kept with the page, so that the next pictures
        // work on what this one read.
        // The pictures tell a page taken again from a stray number (`SkippedPages.SamePage`): each pair of page files
        // compared once for the book, and the answers kept between launches (`PageLikeness`), so that a picture costs
        // the same in a book of 300 pages as in one of 30 (with every comparison made again from the files, a picture
        // took 1.2 s in a long book).
        let started = Date()
        _ = try? book.identity()  // a book made before it had one gets it now, so that its comparisons are kept by it
        var manifest = book.manifest
        if let i = manifest.captures.firstIndex(where: { $0.id == record.id }) { manifest.captures[i].pages = record.pages }
        let likeness = PageLikeness.shared(store: PageLikeness.store(for: manifest, in: likenessCaches))
        let before = (likeness.compared, likeness.read)
        // The new pages kept small now, while their files are in memory: later pictures compare with them without
        // reading the book's disk again.
        if let now = manifest.captures.first(where: { $0.id == record.id }) { likeness.remember(now, folder: book.folder, images: images) }
        let same = likeness.samePage(in: manifest, folder: book.folder)
        let (skip, numbers) = SkippedPages.afterCapture(record.id, read: read, in: manifest, samePage: same)
        likeness.save(keeping: manifest)
        log.info("skipped pages checked at \(record.id, privacy: .public) in \(Int(Date().timeIntervalSince(started) * 1000)) ms: \(likeness.compared - before.0) comparisons, \(likeness.read - before.1) pages read")
        _ = try? book.updateCapture(id: record.id) { now in
            for i in now.pages.indices where i < read.count {
                now.pages[i].printedCandidates = read[i].isEmpty ? nil : read[i]
                now.pages[i].printedNumber = (i < numbers.count ? numbers[i] : nil).map(String.init)
            }
        }
        return skip
    }

    /// Where the comparisons of the pages of each book are kept between launches (`PageLikeness`).
    nonisolated static var likenessCaches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.duodsgn.Copista", isDirectory: true)
            .appendingPathComponent("Likeness", isDirectory: true)
    }

    /// Says on the status row which pages were skipped, with two short knocks (not the shutter's one).
    /// The knocks follow the warning's own setting, not the shutter's sound.
    private func warnSkipped(_ skip: SkippedPages.Skip) {
        let a = skip.pages.lowerBound, b = skip.pages.upperBound
        let text: String
        if skip.tentative && !skip.afterCover {
            // After a page that may have been one taken again, which its picture could not tell: to be checked.
            if skip.exact {
                switch skip.pages.count {
                case 1: text = String(localized: "Page \(a) may be missing — check.")
                case 2: text = String(localized: "Pages \(a) and \(b) may be missing — check.")
                default: text = String(localized: "Pages \(a) to \(b) may be missing — check.")
                }
            } else {
                let count = skip.count, before = a - 1, after = b + 1
                text = count == 1 ? String(localized: "A page may be missing between page \(before) and page \(after) — check.")
                    : String(localized: "\(count) pages may be missing between page \(before) and page \(after) — check.")
            }
        } else if skip.tentative {
            // The cover rule: told from the usual numbering, to be checked (the Cartilha n.º 1 without pp. 4–5).
            let page = b + 1
            switch skip.count {
            case 1: text = String(localized: "A page may be missing between the cover and page \(page) — check.")
            case 2: text = String(localized: "A leaf may be missing between the cover and page \(page) — check.")
            default: text = String(localized: "\(skip.count) pages may be missing between the cover and page \(page) — check.")
            }
        } else if !skip.exact {
            // Pictures between were not read: how many pages, and between which.
            let count = skip.count, before = a - 1, after = b + 1
            text = count == 1 ? String(localized: "One page is missing between page \(before) and page \(after)")
                : String(localized: "\(count) pages are missing between page \(before) and page \(after)")
        } else {
            switch skip.pages.count {
            case 1: text = String(localized: "You skipped page \(a)")
            case 2: text = String(localized: "You skipped pages \(a) and \(b)")
            default: text = String(localized: "You skipped pages \(a) to \(b)")
            }
        }
        Self.log.info("skipped pages before \(skip.captureID, privacy: .public): \(skip.count) in \(a)–\(b)")
        sayOnStatusRow(text)
        NSSound(named: "Skipped")?.play()  // two short knocks (Tools/sons/skipped.py)
    }

    // MARK: A scan gone while a picture was being made

    /// Where the scan of `book` is, when its `book.json` is no longer where it was; nil while it is.
    nonisolated static func whereabouts(of book: Book, reference: Data?, library: URL) -> ScanWhereabouts? {
        guard !FileManager.default.fileExists(atPath: book.url(for: Book.manifestName).path) else { return nil }
        var stale = false
        let now = reference.flatMap { try? URL(resolvingBookmarkData: $0, bookmarkDataIsStale: &stale) }
        return ScanWhereabouts.of(book.folder, now: now, library: library) ?? .gone
    }

    /// The sound and the flash of a picture taken.
    private func pictureTaken() {
        if playSound { NSSound(named: "Shutter")?.play() }  // a dry wooden tock (Tools/sons/shutter.py)
        flash = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 180_000_000)
            self.flash = false
        }
    }

    /// Makes a capture on the processing queue and puts it in the book: at the end, or in the place of the capture
    /// being retaken (which goes to `replaced/`, with its role passed on). `make` makes it in the book it is given.
    ///
    /// If the scan went away meanwhile (renamed, moved or put in the Trash in the Finder), the picture is not lost:
    /// writing into the scan fails before anything of the picture is in it, and the picture is made again where
    /// `rescue` says (the scan under its new name, or a scan of its own), and the status row says where.
    ///
    /// Then the numbers printed on the new pages are read (`PrintedNumbers`), kept with the pages, and checked against
    /// the book's numbering (`SkippedPages`): pages skipped since the last picture are said on the status row, with
    /// two short knocks.
    private func store(in book: Book, replacing: String?, make: @escaping @Sendable (Book) throws -> CaptureRecord) {
        pendingProcessing += 1
        hold(book.folder)
        // Where the scan's folder is now, if it moves: a bookmark follows it on its volume (renamed, moved, in the Trash).
        let library = libraryURL, reference = try? book.folder.bookmarkData()
        let checkNumbers = warnSkippedPages, beforeStoring = checkBeforeStoring
        processingQueue.async {
            beforeStoring?()
            var keptIn: Book?
            var skip: SkippedPages.Skip?
            let result = Result { () -> CaptureRecord in
                let record: CaptureRecord
                do {
                    record = try make(book)
                } catch {
                    guard let away = Self.whereabouts(of: book, reference: reference, library: library) else { throw error }
                    let other = try self.rescues.book(for: book, whereabouts: away, library: library)
                    keptIn = other
                    let saved = try make(other)
                    if saved.pages.isEmpty { _ = try other.removeCapture(id: saved.id) }
                    return saved
                }
                // Nothing on the mat (no page): the photograph goes to `replaced/`, and nothing is replaced.
                if record.pages.isEmpty {
                    _ = try book.removeCapture(id: record.id)
                    return record
                }
                if let replacing, let index = book.manifest.captures.firstIndex(where: { $0.id == replacing }) {
                    let old = book.manifest.captures[index]
                    try book.moveCapture(id: record.id, to: index)
                    try book.updateCapture(id: record.id) { $0.role = old.role; $0.roleSetByHand = old.roleSetByHand }
                    try book.removeCapture(id: replacing)
                }
                if checkNumbers { skip = Self.checkNumbers(of: record, in: book) }
                return record
            }
            Task { @MainActor in
                self.pendingProcessing -= 1
                self.release(book.folder)
                switch result {
                case .success(let record):
                    if let keptIn {
                        self.sayOnStatusRow(String(localized: "The scan was moved or deleted outside Copista. The picture was kept in “\(keptIn.manifest.title)”."))
                    } else if self.book === book {
                        self.refreshManifest()
                        if record.pages.isEmpty {
                            self.sayOnStatusRow(String(localized: "No book was found in the picture."))
                        } else {
                            self.selectedCaptureID = record.id
                            if let notes = record.notes, notes.contains("page-not-found") {
                                self.sayOnStatusRow(String(localized: "No book was found in the picture; it was kept whole."))
                            }
                            if let skip { self.warnSkipped(skip) }
                        }
                    }
                    self.reloadLibrary()
                case .failure(let error):
                    self.report(error)
                }
            }
        }
    }

    /// The Settings… item of the application menu (⌘,), as if it were chosen.
    private func openSettings() {
        if let item = NSApp.mainMenu?.items.first?.submenu?.items.first(where: { $0.keyEquivalent == "," }),
           let action = item.action {
            NSApp.sendAction(action, to: item.target, from: item)
        }
    }

    /// `-showSettingsTabs "capture scale"`: see `init`.
    private func showSettingsTabs(_ tabs: [String]) async {
        try? await Task.sleep(nanoseconds: 3_000_000_000)
        for (index, tab) in tabs.enumerated() {
            CopistaDefaults.store.set(tab, forKey: "settingsTab")
            if index == 0 { openSettings() }
            Self.log.info("settings check: the \(tab, privacy: .public) tab")
            try? await Task.sleep(nanoseconds: 6_000_000_000)
        }
    }

    // MARK: - The automatic mode, live

    /// What the automatic mode makes of an outline in fractions of the live picture: an open book or a single page.
    private func decided(for layout: PageLayout?) -> CaptureMode? {
        guard let layout, liveStatus.frameWidth > 0, liveStatus.frameHeight > 0 else { return nil }
        let w = Double(liveStatus.frameWidth), h = Double(liveStatus.frameHeight), p = layout.paper
        return CaptureMode.automatic(paper: CGRect(x: p.minX * w, y: p.minY * h, width: p.width * w, height: p.height * h),
                                     gutterX: layout.gutterX.map { $0 * w })
    }

    /// The mode the outline on the live picture shows: with the automatic mode, what it would decide now.
    var shownMode: CaptureMode {
        guard mode == .auto else { return mode }
        return decided(for: fixedLayout ?? liveStatus.layout) ?? .spread
    }

    // MARK: - Editing captures

    /// Names a capture (the spine, a loose sheet): the name of its files on export to a folder. Blank takes it away.
    func setName(_ name: String, for captureID: String) {
        guard let book else { return }
        do {
            try book.setName(name, forCapture: captureID)
            refreshManifest()
        } catch { report(error) }
    }

    func setRole(_ role: PageRole, for captureID: String) {
        guard let book else { return }
        do {
            try book.setRole(role, forCapture: captureID)
            refreshManifest()
        } catch { report(error) }
    }

    func reprocess(_ captureID: String, mode: CaptureMode) {
        guard let book else { return }
        let pipeline = self.pipeline
        process(captureID, in: book) { try pipeline.reprocess(captureID: captureID, in: book, mode: mode) }
    }

    /// Makes the pages again with a cut set by hand in the crop editor.
    func reprocess(_ captureID: String, manual: ManualGeometry) {
        guard let book else { return }
        let pipeline = self.pipeline
        process(captureID, in: book) { try pipeline.reprocess(captureID: captureID, in: book, manual: manual) }
    }

    /// Makes the pages of a capture again on the processing queue. A capture that left the scan before its turn came
    /// (moved to another scan, removed) is let be, said on the status row: there is nothing of it here to make.
    private func process(_ captureID: String, in book: Book, _ work: @escaping @Sendable () throws -> CaptureRecord) {
        pendingProcessing += 1
        hold(book.folder)
        processingQueue.async {
            let here = book.manifest.captures.contains { $0.id == captureID }
            let result = here ? Result { _ = try work() } : .success(())
            Task { @MainActor in
                self.pendingProcessing -= 1
                self.release(book.folder)
                if !here { self.sayOnStatusRow(String(localized: "The photograph is no longer in this scan: nothing was made again.")) }
                if case .failure(let error) = result { self.report(error) }
                self.refreshManifest()
                ThumbnailCache.shared.removeAll()
            }
        }
    }

    func remove(_ captureID: String) {
        guard let book else { return }
        do {
            try book.removeCapture(id: captureID)
            if selectedCaptureID == captureID { selectedCaptureID = book.manifest.captures.last?.id }
            refreshManifest()
            reloadLibrary()
            // The last photograph gone, the scan goes too, to the Trash, where it can be got back: once nothing is
            // being written to it, if it is still empty then.
            if book.manifest.captures.isEmpty { trashIfEmpty(book.folder, opening: nil) { _ in } }
        } catch { report(error) }
    }

    // MARK: - Moving pages

    /// A photograph of the open scan held by the pointer, from the moment it is picked up in the strip until the drag
    /// ends, whatever the end: dropped where it moves, dropped where it does not, dropped outside, or Escape.
    struct PageDrag: Equatable {
        /// The photograph, and how many pages it has (two for an open book): the width of the gap it opens.
        let captureID: String
        let pageCount: Int
        /// Where it would go in the strip: before the `slot`-th photograph of its run (`run.count` is after the last),
        /// counting itself. Nil where it would not move: over its own place, or away from the strip.
        var slot: Int?
        /// The scan of the library it is held over (never the open one).
        var scan: URL?
    }

    /// The drag under way, if any. The strip and the library draw only from it, and `endDrag` clears it at the end of
    /// every drag (the AppKit drag session always tells its source when it ends), so a page never stays dimmed, a
    /// gap never stays open, and nothing is saved but by a drop.
    private(set) var drag: PageDrag?

    /// The photographs on their way to another scan (or back, by an undo), where they are: dimmed in the strip, and
    /// neither dragged nor moved again until they have arrived.
    private(set) var movingOut: Set<CapturePlace> = []

    /// Whether a photograph of the open scan is on its way to another scan.
    func isMovingOut(_ captureID: String) -> Bool {
        guard let book else { return false }
        return movingOut.contains(CapturePlace(book.folder, captureID))
    }

    /// The strip picks up a photograph. The status row is cleared: what it said was about the step before.
    func beginDrag(_ captureID: String) {
        guard let record = manifest?.captures.first(where: { $0.id == captureID }), !isMovingOut(captureID) else { return }
        clearStatusRow()
        drag = PageDrag(captureID: captureID, pageCount: max(1, record.pages.count))
        selectedCaptureID = captureID
    }

    /// The pointer over the strip, at `x` in the strip's content (from the left edge of the pages' panel, scrolled
    /// along with them): where the photograph would go (`StripLayout`).
    func dragOverStrip(at x: CGFloat) {
        guard var drag, let manifest else { return }
        drag.slot = StripLayout.strip.slot(at: x, in: manifest, dragging: drag.captureID, pageCount: drag.pageCount,
                                           currentSlot: drag.slot)
        drag.scan = nil
        if drag != self.drag { self.drag = drag }
    }

    /// Whether a scan of the library takes the photograph held: any scan but the open one.
    func scanTakesTheDrag(_ folder: URL) -> Bool {
        drag != nil && book.map { CapturePlace.key($0.folder) != CapturePlace.key(folder) } == true
    }

    /// The pointer over a scan of the library (nil: over none of them, or away from the strip and the library).
    func dragOverScan(_ folder: URL?) {
        guard var drag else { return }
        let target = folder.flatMap { scanTakesTheDrag($0) ? $0 : nil }
        drag.slot = nil
        drag.scan = target
        if drag != self.drag { self.drag = drag }
    }

    /// The pointer left the strip.
    func dragLeftStrip() {
        guard var drag, drag.slot != nil else { return }
        drag.slot = nil
        self.drag = drag
    }

    /// Dropped on the strip: the photograph goes where the gap is. False (nothing moves, nothing is saved) where there
    /// is no gap.
    @discardableResult
    func dropOnStrip(undoManager: UndoManager?) -> Bool {
        guard let drag, let slot = drag.slot, let here = runPlace(of: drag.captureID) else { return false }
        place(drag.captureID, atRunPosition: slot <= here.position ? slot : slot - 1, undoManager: undoManager)
        return true
    }

    /// Dropped on a scan of the library: the photograph goes to the end of that scan.
    @discardableResult
    func dropOnScan(_ folder: URL, undoManager: UndoManager?) -> Bool {
        guard let drag, scanTakesTheDrag(folder) else { return false }
        transfer(drag.captureID, toBookAt: folder, undoManager: undoManager)
        return true
    }

    /// The end of every drag, after the drop if there was one: the strip and the library as they were.
    func endDrag() {
        if drag != nil { drag = nil }
    }

    /// Where a capture is among the captures of its role (what it can be moved among), and how many they are.
    func runPlace(of captureID: String) -> (position: Int, count: Int)? {
        guard let run = manifest?.run(of: captureID), let position = run.firstIndex(where: { $0.id == captureID }) else {
            return nil
        }
        return (position, run.count)
    }

    // MARK: Moving in the strip

    /// Moves a capture to `position` among the captures of its role (dragged in the strip, or moved left or right),
    /// and makes it undoable (⌘Z). The two pages of an open book are one capture and travel together; the covers stay
    /// first and last.
    func place(_ captureID: String, atRunPosition position: Int, undoManager: UndoManager?) {
        guard let book else { return }
        // A photograph on its way to another scan stays where it is until it has arrived (otherwise «Move Right» is
        // taken for a page moving out, and its undo then moves the page inside the other scan).
        guard !isMovingOut(captureID) else {
            sayOnStatusRow(String(localized: "This photograph is already on its way to another scan."))
            return
        }
        do {
            let was = try book.moveCapture(id: captureID, toRunPosition: position)
            guard book.manifest.captures.firstIndex(where: { $0.id == captureID }) != was else { return }
            refreshManifest()
            selectedCaptureID = captureID
            registerPutBack(CapturePlace(book.folder, captureID), at: { was }, undoManager: undoManager)
        } catch { report(error) }
    }

    /// One place left or right in the strip (the context menu's «Move Left» and «Move Right»).
    func nudge(_ captureID: String, by offset: Int, undoManager: UndoManager?) {
        guard let place = runPlace(of: captureID) else { return }
        self.place(captureID, atRunPosition: place.position + offset, undoManager: undoManager)
    }

    /// The undo of a move in the strip: the capture back at `index` of its book's captures. `index` is read when the
    /// undo is done (the place a redo goes back to is known only once the undo before it has been done).
    private func registerPutBack(_ photo: CapturePlace, at index: @escaping () -> Int?, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in model.putBack(photo, at: index, undoManager: undoManager) }
        undoManager.setActionName(String(localized: "Undo: Move Page"))
    }

    /// The undo (or the redo) of a move in the strip. Its own redo (or undo) is registered at once, in the same
    /// event, so that macOS keeps the rest of the redo list; the photograph goes back once the moves to other scans
    /// under way are done, found where it is by then, under whatever number it has (`trail`): a move to another scan
    /// and its undo bring it back under a new one (a ⌘Z of a reorder after the undo of a move would look for «c0003»,
    /// back as «c0011»).
    private func putBack(_ photo: CapturePlace, at index: @escaping () -> Int?, undoManager: UndoManager?) {
        let was = Box<Int>()
        registerPutBack(photo, at: { was.value }, undoManager: undoManager)
        whenMovesAreDone {
            guard let index = index() else { return }  // the step it undoes did nothing
            let here = self.trail.current(photo)
            // The place it goes back to is a place in the scan the step was made in: a photograph that has since gone
            // to another scan is not put at that place there (case J of `-watchCheck`).
            guard here.folder == photo.folder else {
                self.sayOnStatusRow(String(localized: "The photograph is no longer in this scan: nothing was moved."))
                return
            }
            do {
                let book = try self.bookForUndo(here.url)
                guard let now = book.manifest.captures.firstIndex(where: { $0.id == here.id }) else {
                    self.sayOnStatusRow(String(localized: "The photograph is no longer in this scan: nothing was moved."))
                    return
                }
                try book.moveCapture(id: here.id, to: index)
                was.value = now
                self.refreshManifest()
                self.selectedCaptureID = here.id
            } catch { self.report(error) }
        }
    }

    /// The book an undo is about: the open one, or that one opened (and shown, so that the change is seen). One object
    /// per folder (`Book.open`): the one the window has, if it has it.
    private func bookForUndo(_ folder: URL) throws -> Book {
        let opened = try Book.open(folder)
        if book !== opened {
            setBook(opened)
            reloadLibrary()
        }
        return opened
    }

    // MARK: Moving to another scan

    /// Moves a capture of the open scan to the end of another (for pages scanned into the wrong one): the other
    /// scan is written first, and only then the capture leaves this one, its files to the
    /// Trash (`Book.transferCapture`). The open scan stays open; if it is left with no photographs, it goes to the Trash
    /// as when its last one is removed, and the other scan opens. Undoable (⌘Z), and the undo is registered now, in
    /// the event of the drop: the move is made on the processing queue, after what is being made of the photographs.
    func transfer(_ captureID: String, toBookAt folder: URL, undoManager: UndoManager?) {
        guard let book, CapturePlace.key(folder) != CapturePlace.key(book.folder) else { return }
        guard !isMovingOut(captureID) else {
            sayOnStatusRow(String(localized: "This photograph is already on its way to another scan."))
            return
        }
        guard book.manifest.captures.contains(where: { $0.id == captureID }) else {
            sayOnStatusRow(String(localized: "The photograph is no longer in this scan: nothing was moved."))
            return
        }
        if replacingCaptureID == captureID { replacingCaptureID = nil }
        if croppingCaptureID == captureID { croppingCaptureID = nil }
        let move = PageMove(photo: CapturePlace(book.folder, captureID), from: book.folder, to: folder, undoing: nil)
        registerUndo(of: move, undoManager: undoManager)
        begin(move)
        start(move, undoManager: undoManager)
    }

    /// The undo of a move to another scan, registered with the move as its target (so that a move that fails takes its
    /// own entry out of the list, and only it).
    private func registerUndo(of move: PageMove, undoManager: UndoManager?) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: move) { [weak self, move] _ in self?.undoMove(move, undoManager: undoManager) }
        undoManager.setActionName(String(localized: "Undo: Move to Another Scan"))
    }

    /// ⌘Z of a move to another scan: the photograph moves back, to the place it had, under a new number (numbers are
    /// never reused), with the scan it came from taken out of the Trash first if it went there. The redo is registered
    /// at once, in the undo; the move back waits for the move it undoes, if that one is still under way. It never
    /// waits on the main thread: with «Make All Pages Again» running, the undo used to freeze the app until the queue
    /// was free.
    private func undoMove(_ move: PageMove, undoManager: UndoManager?) {
        let back = PageMove(photo: move.photo, from: move.to, to: move.from, undoing: move)
        if let undoManager {
            undoManager.registerUndo(withTarget: back) { [weak self, back] _ in self?.redoMove(back, undoManager: undoManager) }
            undoManager.setActionName(String(localized: "Undo: Move to Another Scan"))
        }
        begin(back)
        whenDone(move) {
            guard !move.failed else { return self.fail(back, undoManager: undoManager) }
            let fm = FileManager.default
            if let trashed = move.sourceInTrash, !fm.fileExists(atPath: move.from.path) {
                guard fm.fileExists(atPath: trashed.path) else {
                    self.tell(String(localized: "The move cannot be undone: the scan the picture came from is no longer in the Trash."))
                    return self.fail(back, undoManager: undoManager)
                }
                do { try fm.moveItem(at: trashed, to: move.from) } catch {
                    self.report(error)
                    return self.fail(back, undoManager: undoManager)
                }
                self.reloadLibrary()
            }
            self.start(back, undoManager: undoManager)
        }
    }

    /// ⇧⌘Z of a move to another scan: the move again, from where the undo put the photograph back. Its undo is
    /// registered at once, in the redo, so that macOS keeps the rest of the redo list.
    private func redoMove(_ back: PageMove, undoManager: UndoManager?) {
        let again = PageMove(photo: back.photo, from: back.to, to: back.from, undoing: nil)
        registerUndo(of: again, undoManager: undoManager)
        begin(again)
        whenDone(back) {
            guard !back.failed else { return self.fail(again, undoManager: undoManager) }
            self.start(again, undoManager: undoManager)
        }
    }

    /// A move counts from the moment it is asked for until it is done or has failed (`whenMovesAreDone`).
    private func begin(_ move: PageMove) {
        movesUnderWay += 1
    }

    /// Makes the move on the processing queue, after whatever is being made of the photographs (the same books'
    /// files), on the one object of each book (`Book.open`). Both scans count as written to until it is done.
    private func start(_ move: PageMove, undoManager: UndoManager?) {
        let here = trail.current(move.photo)
        movingOut.insert(here)
        hold(move.from)
        hold(move.to)
        let trail = self.trail
        processingQueue.async {
            let result = Result { () throws -> Book.Transfer in
                guard here.folder == CapturePlace.key(move.from) else { throw BookError.captureNotFound(here.id) }
                let source = try Book.open(move.from), target = try Book.open(move.to)
                let moved = try Book.transferCapture(id: here.id, from: source, to: target)
                trail.moved(here, to: CapturePlace(move.to, moved.record.id))
                // The move back of an undo: to the place the photograph had before it left.
                if let undone = move.undoing?.result {
                    try target.moveCapture(id: moved.record.id, to: undone.formerIndex)
                }
                move.result = moved
                return moved
            }
            Task { @MainActor in self.arrived(move, from: here, result, undoManager: undoManager) }
        }
    }

    private func arrived(_ move: PageMove, from here: CapturePlace, _ result: Result<Book.Transfer, Error>,
                         undoManager: UndoManager?) {
        movingOut.remove(here)
        release(move.from)
        release(move.to)
        let moved: Book.Transfer
        switch result {
        case .failure(let error):
            if case BookError.captureNotFound = error {
                // Gone from the scan meanwhile (removed, or moved by another step): nothing to move, nothing lost.
                sayOnStatusRow(String(localized: "The photograph is no longer in this scan: nothing was moved."))
            } else {
                report(error)
            }
            return fail(move, undoManager: undoManager)
        case .success(let transfer):
            moved = transfer
        }
        Self.log.info("moved \(moved.formerID, privacy: .public) of \(move.from.lastPathComponent, privacy: .public) to \(move.to.lastPathComponent, privacy: .public) as \(moved.record.id, privacy: .public); its files: \(moved.formerFiles?.path ?? "left in the scan", privacy: .public)")
        reloadLibrary()
        guard move.undoing == nil else {
            // The move back of an undo: the scan where it is undone opens, with the photograph selected.
            if let source = try? bookForUndo(move.to) {
                if book === source { refreshManifest() }
                selectedCaptureID = moved.record.id
            }
            return done(move)
        }
        let title = (try? Book.open(move.to))?.manifest.title ?? move.to.lastPathComponent
        let pages = moved.record.pages.count
        if let book, CapturePlace.key(book.folder) == CapturePlace.key(move.from) {
            if selectedCaptureID == moved.formerID {
                let captures = book.manifest.captures
                selectedCaptureID = captures.indices.contains(moved.formerIndex) ? captures[moved.formerIndex].id : captures.last?.id
            }
            refreshManifest()
        } else if let book, CapturePlace.key(book.folder) == CapturePlace.key(move.to) {
            refreshManifest()
        }
        let source = try? Book.open(move.from)
        guard source?.manifest.captures.isEmpty == true else {
            sayOnStatusRow(pages == 1 ? String(localized: "1 page moved to “\(title)”")
                                      : String(localized: "\(pages) pages moved to “\(title)”"))
            return done(move)
        }
        // The last photograph gone, the scan goes too, as in `remove`, and the other one opens; but only once nothing is
        // being written to it, and only if it is still empty then.
        trashIfEmpty(move.from, opening: move.to) { trashed in
            move.sourceInTrash = trashed
            if trashed != nil {
                if let book = self.book, CapturePlace.key(book.folder) == CapturePlace.key(move.to) {
                    self.selectedCaptureID = moved.record.id
                }
                self.sayOnStatusRow(pages == 1
                    ? String(localized: "1 page moved to “\(title)”; the empty scan went to the Trash.")
                    : String(localized: "\(pages) pages moved to “\(title)”; the empty scan went to the Trash."))
            } else {
                self.sayOnStatusRow(pages == 1 ? String(localized: "1 page moved to “\(title)”")
                                               : String(localized: "\(pages) pages moved to “\(title)”"))
            }
            self.done(move)
        }
    }

    /// A move that did not happen: its entry leaves the undo list (only its own: it is the entry's target), and what
    /// waited for it goes on.
    private func fail(_ move: PageMove, undoManager: UndoManager?) {
        move.failed = true
        // Not while macOS is in the middle of an undo or a redo, which may be what got here.
        Task { @MainActor in
            undoManager?.removeAllActions(withTarget: move)
            refreshUndoMenu()  // otherwise the menu's title says a move that is no longer there
        }
        done(move)
    }

    private func done(_ move: PageMove) {
        move.isDone = true
        let waiting = move.waiting
        move.waiting = []
        waiting.forEach { $0() }
        movesUnderWay -= 1
        if movesUnderWay == 0 {
            let after = afterMoves
            afterMoves = []
            after.forEach { $0() }
        }
    }

    /// Runs `action` once `move` is done (or has failed): now, if it is.
    private func whenDone(_ move: PageMove, _ action: @escaping () -> Void) {
        if move.isDone { action() } else { move.waiting.append(action) }
    }

    /// Runs `action` once no move to another scan is under way: now, if none is.
    private func whenMovesAreDone(_ action: @escaping () -> Void) {
        if movesUnderWay == 0 { action() } else { afterMoves.append(action) }
    }

    // MARK: Writes under way, and the Trash

    /// Counts what is being written to a scan, from the moment it is asked for until it is in the book: a picture from
    /// its shutter, pages made again, an export, a move. A scan is never put in the Trash while anything is: a
    /// picture taken right after its last page moved out (with Auto, say) went into a folder on its way to the Trash.
    private func hold(_ folder: URL) {
        writesUnderWay[CapturePlace.key(folder), default: 0] += 1
    }

    private func release(_ folder: URL) {
        let key = CapturePlace.key(folder)
        let left = (writesUnderWay[key] ?? 1) - 1
        if left > 0 { writesUnderWay[key] = left; return }
        writesUnderWay[key] = nil
        let waiting = afterWrites.removeValue(forKey: key) ?? []
        waiting.forEach { $0() }
    }

    /// Runs `action` once nothing is being written to the scan in `folder`: now, if nothing is.
    private func whenWritten(_ folder: URL, _ action: @escaping () -> Void) {
        let key = CapturePlace.key(folder)
        if writesUnderWay[key] == nil { action() } else { afterWrites[key, default: []].append(action) }
    }

    /// Puts a scan left with no photographs in the Trash, once nothing is being written to it, and only if it is still
    /// empty then: a picture taken meanwhile keeps it, open, with the picture in it. It is closed first, so the next
    /// picture goes to the scan `opening` (or to none, with no scan open). `then` gets where it is in the Trash (nil
    /// if it stayed).
    private func trashIfEmpty(_ folder: URL, opening: URL?, then: @escaping (URL?) -> Void) {
        whenWritten(folder) {
            guard let book = try? Book.open(folder), book.manifest.captures.isEmpty else { return then(nil) }
            self.recycle(folder, opening: opening, then: then)
        }
    }

    /// Moves a scan's folder to the Trash (never deleted), once nothing is being written to it, closing it first if
    /// it is the one open. `then` gets where it is in the Trash (nil if it could not go).
    func moveToTrash(_ folder: URL, then: ((URL?) -> Void)? = nil) {
        whenWritten(folder) { self.recycle(folder, opening: nil) { then?($0) } }
    }

    // MARK: Edit › Undo, with any window in front

    /// What Edit › Undo and Redo do and say (`CopistaCommands`). Each SwiftUI window has an undo manager of its own,
    /// so with the Settings in front ⌘Z would not undo «Move to Trash», registered on the main window's. The menu
    /// works on the window in front when it has something to undo (a text being typed there); otherwise on the main
    /// window's, but only when the window in front is the Settings or the main window itself: with a sheet, a Save
    /// panel or another window in front, ⌘Z does not undo what is behind it. Redo goes to the undo manager the
    /// matching Undo used.
    private(set) var undoTitle = String(localized: "Undo")
    private(set) var redoTitle = String(localized: "Redo")
    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored private var undoObservers: [NSObjectProtocol] = []
    /// The Settings window, as `SettingsView` finds it.
    @ObservationIgnored weak var settingsWindow: NSWindow?
    /// The undo manager the menu's last Undo went to.
    @ObservationIgnored private weak var lastUndone: UndoManager?

    /// The undo manager of the window in front, as its first responder sees it.
    private var keyUndoManager: UndoManager? {
        NSApp.keyWindow.flatMap { $0.firstResponder?.undoManager ?? $0.undoManager }
    }

    /// Whether, with `window` in front, Undo may go on to the main window's undo manager: only for the Settings and
    /// the main window itself, never a sheet or a panel (a Save panel, an alert).
    func fallsThrough(_ window: NSWindow?) -> Bool {
        guard let window else { return true }
        if window.sheetParent != nil || window is NSPanel { return false }
        if window === settingsWindow || window.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" { return true }
        return window.identifier?.rawValue.hasPrefix("main") == true
    }

    /// Where Undo goes, with `key` the undo manager of the window in front.
    func undoTarget(key: UndoManager?, fallsThrough: Bool) -> UndoManager? {
        if let key, key.canUndo { return key }
        return fallsThrough ? windowUndoManager : nil
    }

    /// Where Redo goes: the undo manager of the last Undo when it can still redo and is reachable from here, or else
    /// the window in front's. Never the main window's on its own: otherwise, after ⌘Z with the Settings in front and
    /// something typed there, ⇧⌘Z would put the scan back in the Trash.
    func redoTarget(key: UndoManager?, fallsThrough: Bool) -> UndoManager? {
        if let last = lastUndone, last.canRedo, last === key || (fallsThrough && last === windowUndoManager) { return last }
        if let key, key.canRedo { return key }
        return nil
    }

    func performUndo(key: UndoManager?? = nil, fallsThrough through: Bool? = nil) {
        let key = key ?? keyUndoManager, through = through ?? fallsThrough(NSApp.keyWindow)
        if let target = undoTarget(key: key, fallsThrough: through), target.canUndo {
            lastUndone = target
            target.undo()
        }
        refreshUndoMenu()
    }

    func performRedo(key: UndoManager?? = nil, fallsThrough through: Bool? = nil) {
        let key = key ?? keyUndoManager, through = through ?? fallsThrough(NSApp.keyWindow)
        if let target = redoTarget(key: key, fallsThrough: through), target.canRedo { target.redo() }
        refreshUndoMenu()
    }

    /// Follows every undo manager and the window in front, for the menu's titles. Not the checkpoints: `canUndo` and
    /// `canRedo` post one each time they are asked, and the menu, asking them on every checkpoint, would keep the
    /// main thread busy for ever. The notices of a moment make one refresh.
    func observeUndoForTheMenu() {
        guard undoObservers.isEmpty else { return }
        let names: [Notification.Name] = [.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
                                          .NSUndoManagerDidCloseUndoGroup, NSWindow.didBecomeKeyNotification,
                                          NSWindow.didResignKeyNotification]
        for name in names {
            undoObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let closed = name == .NSUndoManagerDidCloseUndoGroup ? note.object as? UndoManager : nil
                Task { @MainActor in
                    // Something done elsewhere since the last Undo: Redo no longer goes back to it.
                    if let closed, let self, closed !== self.lastUndone { self.lastUndone = nil }
                    self?.refreshUndoMenuSoon()
                }
            })
        }
    }

    @ObservationIgnored private var undoRefreshPending = false

    private func refreshUndoMenuSoon() {
        guard !undoRefreshPending else { return }
        undoRefreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.undoRefreshPending = false
            self.refreshUndoMenu()
        }
    }

    func refreshUndoMenu() {
        let key = keyUndoManager, through = fallsThrough(NSApp.keyWindow)
        let u = undoTarget(key: key, fallsThrough: through), r = redoTarget(key: key, fallsThrough: through)
        let canU = u?.canUndo ?? false, canR = r?.canRedo ?? false
        let ut = canU ? (u?.undoMenuItemTitle ?? String(localized: "Undo")) : String(localized: "Undo")
        let rt = canR ? (r?.redoMenuItemTitle ?? String(localized: "Redo")) : String(localized: "Redo")
        if canU != canUndo { canUndo = canU }
        if canR != canRedo { canRedo = canR }
        if ut != undoTitle { undoTitle = ut }
        if rt != redoTitle { redoTitle = rt }
    }

    /// «Move to Trash», from the menu or the list: the scan to the Trash, and ⌘Z takes it out again, to where it was,
    /// and opens it. It has no shortcut (⌥⌘⌫ is one key from «Remove Selected» and the Finder's «Delete
    /// Immediately»). The status row says so.
    func moveToTrashUndoably(_ folder: URL, undoManager: UndoManager?) {
        let title = books.first { CapturePlace.key($0.folder) == CapturePlace.key(folder) }?.title ?? folder.lastPathComponent
        moveToTrash(folder) { [weak self] trashed in
            guard let self, let trashed else { return }
            self.sayOnStatusRow(String(localized: "“\(title)” went to the Trash. ⌘Z brings it back."))
            undoManager?.registerUndo(withTarget: self) { model in
                model.takeOutOfTheTrash(trashed, to: folder, undoManager: undoManager)
            }
            undoManager?.setActionName(String(localized: "Move to Trash"))
        }
    }

    /// The undo of «Move to Trash»: the scan back from the Trash to where it was, opened. Its redo puts it back in.
    private func takeOutOfTheTrash(_ trashed: URL, to folder: URL, undoManager: UndoManager?) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: trashed.path) else {
            sayOnStatusRow(String(localized: "The scan is no longer in the Trash: it cannot be brought back."))
            return
        }
        guard !fm.fileExists(atPath: folder.path) else {
            sayOnStatusRow(String(localized: "There is already a folder where the scan was: it stays in the Trash."))
            return
        }
        do {
            try fm.moveItem(at: trashed, to: folder)
            openBook(at: folder)
            undoManager?.registerUndo(withTarget: self) { model in model.moveToTrashUndoably(folder, undoManager: undoManager) }
            undoManager?.setActionName(String(localized: "Move to Trash"))
        } catch { report(error) }
    }

    private func recycle(_ folder: URL, opening: URL?, then: @escaping (URL?) -> Void) {
        let key = CapturePlace.key(folder)
        if let book, CapturePlace.key(book.folder) == key {
            if let opening, let other = try? Book.open(opening) { setBook(other) } else { closeBook() }
        }
        goingToTrash.insert(key)
        NSWorkspace.shared.recycle([folder]) { [weak self] trashed, error in
            Task { @MainActor in
                guard let self else { return }
                self.goingToTrash.remove(key)
                if error == nil { self.lastTrashed = trashed[folder] }
                if let error { self.report(error) }
                self.reloadLibrary()
                then(error == nil ? trashed[folder] : nil)
            }
        }
    }

    private func closeBook() {
        book = nil
        manifest = nil
        selectedCaptureID = nil
        replacingCaptureID = nil
        CopistaDefaults.store.removeObject(forKey: Keys.lastBook)
        watchOpenBook()
    }

    func revealInFinder(_ captureID: String? = nil) {
        guard let book else { return }
        if let captureID, let record = book.manifest.captures.first(where: { $0.id == captureID }) {
            NSWorkspace.shared.activateFileViewerSelecting(record.pages.map { book.url(for: $0.file) })
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([book.folder])
        }
    }

    // MARK: - Calibration

    /// Measures the scale from an A4 sheet lying under the camera and applies it to the current book and new books.
    /// Only with the camera (see `canMeasureScale`).
    func calibrateWithA4() async -> ScaleMeasurement? {
        guard canMeasureScale else { return nil }
        do {
            let photo = try await hub.captureStill(frames: 2)
            guard let cg = photo.makeCGImage(), let measurement = ScaleCalibration.measure(in: cg, sheet: .a4) else {
                return nil
            }
            defaultDPI = measurement.dpi
            if let book { try book.setDPI(measurement.dpi) }
            refreshManifest()
            return measurement
        } catch {
            report(error)
            return nil
        }
    }

    /// The light can be measured: with the camera, as the scale (`canMeasureScale`).
    var canCalibrateLight: Bool { canMeasureScale && !isCalibratingLight }

    /// Measures the scanner's light on white paper lying over the mat, keeps the map in Application Support with the
    /// scanner's identity (beside the ones before it), and uses it from the next picture on. The light on the paper is
    /// switched off first and stays off: it changes the scanner's tone, which the map is measured with.
    func calibrateLight() async throws -> LightField? {
        guard canCalibrateLight else { return nil }
        isCalibratingLight = true
        defer { isCalibratingLight = false }
        if measureLightOnPaper {
            measureLightOnPaper = false
            // the scanner's own contrast back, and its auto-exposure settled on it
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        let photo = try await hub.captureStill(frames: 4)
        let sheet = rotate180 ? photo.rotated180() : photo
        let identity = runningCameraID.flatMap { ScannerIdentity.of(cameraID: $0) }
        let store = lightStore
        let field = try await Task.detached(priority: .userInitiated) { () throws -> LightField in
            let measured = try LightField.measure(whiteSheet: sheet, scanner: identity)
            try store.save(measured)
            return measured
        }.value
        Self.log.info("light calibrated for \(identity ?? "an unknown camera", privacy: .public): evenness \(field.evennessBefore) → \(field.evennessAfter), map \(field.fitError) from the paper")
        lightField = field
        return field
    }

    /// Makes every page of the open book again from its untouched photograph, as it was cut (`CapturePipeline.remake`):
    /// with the light as it is corrected now.
    func remakeAllPages() {
        guard let book else { return }
        let ids = book.manifest.captures.map(\.id)
        guard !ids.isEmpty else { return }
        pendingProcessing += 1
        hold(book.folder)
        let pipeline = self.pipeline
        processingQueue.async {
            var failure: Error?
            for id in ids {
                // A capture moved to another scan or removed while the others were made: nothing of it to make.
                guard book.manifest.captures.contains(where: { $0.id == id }) else { continue }
                do { try pipeline.remake(captureID: id, in: book) } catch { failure = failure ?? error }
            }
            Task { @MainActor in
                self.pendingProcessing -= 1
                self.release(book.folder)
                if let failure { self.report(failure) }
                self.refreshManifest()
                ThumbnailCache.shared.removeAll()
            }
        }
    }

    // MARK: - Export

    func exportPDF(to url: URL) {
        guard let book else { return }
        pendingProcessing += 1
        hold(book.folder)
        processingQueue.async {
            let result = Result { try BookExporter.exportPDF(book: book, to: url) }
            Task { @MainActor in
                self.pendingProcessing -= 1
                self.release(book.folder)
                switch result {
                case .success: NSWorkspace.shared.activateFileViewerSelecting([url])
                case .failure(let error): self.report(error)
                }
            }
        }
    }

    func exportFolder(to folder: URL) {
        guard let book else { return }
        do {
            let files = try BookExporter.exportFolder(book: book, to: folder)
            NSWorkspace.shared.activateFileViewerSelecting(files.prefix(1).map { $0 })
        } catch { report(error) }
    }

    // MARK: - Messages

    /// Says, in the alert, why an action of the user's failed.
    func report(_ error: Error) {
        tell(error.userMessage)
    }

    /// Says something in the alert: now, or after the messages before it have been dismissed. A message already shown
    /// or waiting is not said twice.
    func tell(_ text: String) {
        Self.log.info("alert: \(text, privacy: .public)")
        guard notice?.text != text, !waitingNotices.contains(where: { $0.text == text }) else { return }
        let new = Notice(text: text)
        if notice == nil, !noticeClosing {
            notice = new
        } else {
            waitingNotices.append(new)
        }
    }

    /// The user dismissed the alert. The next message waits until the sheet has closed (its animation takes a quarter
    /// of a second).
    func noticeDismissed() {
        guard notice != nil else { return }
        notice = nil
        noticeClosing = true
        Task {
            try? await Task.sleep(nanoseconds: 600_000_000)
            noticeClosing = false
            if notice == nil, !waitingNotices.isEmpty { notice = waitingNotices.removeFirst() }
        }
    }

    /// Clears the status row: what it says is about a step that is over.
    func clearStatusRow() {
        liveNoticeTask?.cancel()
        liveNoticeTask = nil
        if liveNotice != nil { liveNotice = nil }
    }

    /// Says a passing problem on the status row, for ten seconds or until the next one.
    func sayOnStatusRow(_ text: String) {
        Self.log.info("status row: \(text, privacy: .public)")
        liveNotice = text
        liveNoticeTask?.cancel()
        liveNoticeTask = Task {
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled { liveNotice = nil }
        }
    }
}

/// Where the pictures of a scan that went away while they were being made are kept (`AppModel.store`): the scan
/// under its new name, if it was only renamed or moved within the scans' folder; otherwise a scan of their own, one
/// for each scan gone, «<title> — fotografias salvas», made at the first picture that needs it. Nothing of the
/// picture is lost, and nothing makes the gone folder again. On the processing queue.
final class RescuedPictures: @unchecked Sendable {
    private let lock = NSLock()
    private var kept: [String: URL] = [:]

    func book(for gone: Book, whereabouts: ScanWhereabouts, library: URL) throws -> Book {
        if case .renamed(let now) = whereabouts { return try Book.open(now) }
        return try lock.withLock {
            let key = CapturePlace.key(gone.folder)
            if let url = kept[key], let book = try? Book.open(url) { return book }
            let old = gone.manifest
            // The scans' folder gone too (the disk pulled out): the usual one, in the Pictures folder.
            let into = FileManager.default.fileExists(atPath: library.path) ? library
                : FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("Copista", isDirectory: true)
            let book = try Book.create(title: String(localized: "\(old.title) — saved pictures"), in: into,
                                       application: AppModel.applicationName)
            if let dpi = old.dpi { try book.setDPI(dpi) }
            kept[key] = book.folder
            return book
        }
    }
}
