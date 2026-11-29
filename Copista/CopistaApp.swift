import AppKit
import CopistaKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct CopistaApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("Copista", id: "main") {
            ContentView()
                .environment(model)
                // The DIN sheet: an A4 lying down is the window at its smallest, and as it opens the first time.
                .frame(minWidth: Sheet.window.width, minHeight: Sheet.window.height)
        }
        .defaultSize(width: Sheet.openingWindow.width, height: Sheet.openingWindow.height)
        .commands {
            CopistaCommands(model: model)
            DevCommands(model: model)
        }

        Settings {
            SettingsView().environment(model)
        }
    }
}

struct CopistaCommands: Commands {
    let model: AppModel
    @FocusedBinding(\.showNewBook) private var showNewBook

    var body: some Commands {
        // Edit › Undo and Redo: the window in front when it has something to undo, else the main window (the Settings
        // in front did not undo «Move to Trash»: AppModel.performUndo).
        CommandGroup(replacing: .undoRedo) {
            Button(model.undoTitle) { model.performUndo() }
                .keyboardShortcut("z")
                .disabled(!model.canUndo)
            Button(model.redoTitle) { model.performRedo() }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!model.canRedo)
        }
        CommandGroup(replacing: .newItem) {
            Button("New Book…") { showNewBook = true }
                .keyboardShortcut("n")
            Button("Open Book…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.directoryURL = model.libraryURL
                if panel.runModal() == .OK, let url = panel.url { model.openBook(at: url) }
            }
            .keyboardShortcut("o")
        }
        CommandGroup(after: .saveItem) {
            Divider()
            Button("Export as PDF…") {
                guard let manifest = model.manifest else { return }
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.pdf]
                panel.nameFieldStringValue = Book.slug(for: manifest.title) + ".pdf"
                if panel.runModal() == .OK, let url = panel.url { model.exportPDF(to: url) }
            }
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(model.manifest?.pageCount ?? 0 == 0)
            Button("Export Pages to Folder…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.canCreateDirectories = true
                panel.prompt = String(localized: "Export")
                if panel.runModal() == .OK, let url = panel.url { model.exportFolder(to: url) }
            }
            .disabled(model.manifest?.pageCount ?? 0 == 0)
            Button("Show Book in Finder") { model.revealInFinder() }
                .disabled(model.book == nil)
            // The open scan to the Trash, as from the list's menu, and here too, in sight. No
            // shortcut (⌥⌘⌫ is one key from «Remove Selected», and the Finder's «Delete Immediately»), and ⌘Z brings
            // it back.
            Button("Move to Trash") {
                if let folder = model.book?.folder {
                    model.moveToTrashUndoably(folder, undoManager: model.windowUndoManager)
                }
            }
            .disabled(model.book == nil)
        }
        CommandMenu("Capture") {
            Button("Take Picture") { Task { await model.takePicture() } }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!model.canTakePicture)
            Toggle("Automatic Capture", isOn: Binding(get: { model.autoCapture }, set: { model.autoCapture = $0 }))
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Picker("Mode", selection: Binding(get: { model.mode }, set: { model.mode = $0 })) {
                Text("Automatic").tag(CaptureMode.auto).keyboardShortcut("0")
                Text("Open Book").tag(CaptureMode.spread).keyboardShortcut("1")
                Text("Single Page").tag(CaptureMode.single).keyboardShortcut("2")
                Text("As Is").tag(CaptureMode.raw).keyboardShortcut("3")
            }
            .pickerStyle(.inline)
            Divider()
            Button("Retake Selected") {
                if let id = model.selectedCaptureID { model.replacingCaptureID = id }
            }
            .keyboardShortcut("r")
            .disabled(model.selectedCaptureID == nil)
            Button("Adjust Cut…") {
                if let id = model.selectedCaptureID { model.croppingCaptureID = id }
            }
            .keyboardShortcut("k")
            .disabled(model.selectedCaptureID == nil)
            Button("Remove Selected") {
                if let id = model.selectedCaptureID { model.remove(id) }
            }
            .keyboardShortcut(.delete, modifiers: [.command])
            .disabled(model.selectedCaptureID == nil)
            // Every page again from the untouched photographs, as they were cut, with the light as it is corrected now
            // (the scans made before the light was calibrated).
            Button("Make All Pages Again") { model.remakeAllPages() }
                .disabled(model.manifest?.captures.isEmpty != false || model.pendingProcessing > 0)
            Divider()
            if model.isCameraRunning {
                Button("Stop Camera") { model.stopCamera() }
            } else {
                Button("Start Camera") { Task { await model.startCamera() } }
            }
        }
        CommandGroup(after: .toolbar) {
            Toggle("Show Grid", isOn: Binding(get: { model.showGrid }, set: { model.showGrid = $0 }))
                .keyboardShortcut("g")
            Toggle("Show Page Outline", isOn: Binding(get: { model.showOutline }, set: { model.showOutline = $0 }))
            Divider()
            // The window's content as a DIN sheet: the A4, the smallest, for a laptop; the A3, as
            // it opens, for a large screen.
            Button("A4 Sheet") { resizeMainWindow(to: Sheet.a4) }
            Button("A3 Sheet") { resizeMainWindow(to: Sheet.a3) }
        }
    }
}

/// Resizes the main window so that its content is `sheet`, as when it first opens (`defaultSize`) and at its smallest
/// (the content's minimum frame): the SwiftUI content, which reaches under the title bar and the toolbar. Keeps the
/// window's top left corner, and moves it to stay on its screen when it can.
@MainActor
func resizeMainWindow(to sheet: CGSize) {
    guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible })
            ?? NSApp.mainWindow else { return }
    guard let content = window.contentView?.frame.size else { return }
    var frame = window.frame
    let dw = sheet.width - content.width, dh = sheet.height - content.height
    frame.size.width += dw
    frame.size.height += dh
    frame.origin.y -= dh
    if let visible = window.screen?.visibleFrame {
        if frame.maxX > visible.maxX { frame.origin.x = max(visible.minX, visible.maxX - frame.width) }
        if frame.minY < visible.minY { frame.origin.y = min(visible.minY, visible.maxY - frame.height) }
    }
    window.setFrame(frame, display: true, animate: true)
    let shown = window.contentView?.frame.size ?? .zero
    AppModel.log.info("window content \(Double(shown.width), format: .fixed(precision: 0)) × \(Double(shown.height), format: .fixed(precision: 0))")
}

/// The Dev menu, as in the Ghost World and My Bright Shadow: the column grid over every panel (⌃⌘G; ⇧⌘G is
/// Find Previous). The title reads the same user-defaults key as the grid, so it always says what a click does.
struct DevCommands: Commands {
    let model: AppModel
    @AppStorage(ColumnGrid.defaultsKey, store: CopistaDefaults.store) private var gridVisible = false

    var body: some Commands {
        CommandMenu("Dev") {
            Button(gridVisible ? "Hide Column Grid" : "Show Column Grid") { gridVisible.toggle() }
                .keyboardShortcut("g", modifiers: [.control, .command])
        }
    }
}

/// Gives the scanner its own values back when the app quits, and keeps a check out of sight.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static weak var model: AppModel?

    /// The scanner gets its own values back when the app quits.
    @MainActor
    func applicationWillTerminate(_ notification: Notification) {
        Self.model?.detachPaperLight()
        // A check keeps nothing (`CopistaDefaults`).
        CopistaDefaults.forgetCheck()
    }

    /// In a check (`-moveCheck`): no Dock icon and no menu bar of its own, never in front of the user's apps.
    @MainActor
    func applicationWillFinishLaunching(_ notification: Notification) {
        if AppModel.isCheck {
            NSApp.setActivationPolicy(.accessory)
            CheckIsolation.install()
        }
    }

    @MainActor
    func applicationDidFinishLaunching(_ notification: Notification) {
        if AppModel.isCheck { NSApp.hide(nil) }
        // For checks: `-checkAppearance dark` (or light) shows the app in that appearance whatever the system's.
        switch CopistaDefaults.store.string(forKey: "checkAppearance") {
        case "dark"?: NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light"?: NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
    }
}
