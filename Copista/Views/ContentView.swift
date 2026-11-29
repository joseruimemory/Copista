import CopistaKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showingNewBook = false

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            LibrarySidebar(showingNewBook: $showingNewBook)
                .navigationSplitViewColumnWidth(Columns.panel(Columns.library))
        } detail: {
            Group {
                if model.book != nil {
                    CaptureView()
                } else {
                    WelcomeView(showingNewBook: $showingNewBook)
                }
            }
            .toolbar { ColumnGridToolbarToggle() }
        }
        .background(Palette.panel)
        .sheet(isPresented: $showingNewBook) { NewBookSheet() }
        // Only for actions of the user's that failed, one message at a time, from start to end: the model never
        // changes or clears the message while it is shown, and only the user dismisses it (see `AppModel.notice`).
        // Never in a check (`-moveCheck`): an alert would bring its hidden window onto the user's screen.
        .alert("Copista", isPresented: Binding(get: { model.notice != nil && !AppModel.isCheck },
                                               set: { if !$0 { model.noticeDismissed() } }),
               presenting: model.notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.text)
        }
        // The scanner, or the calm notice that it is not connected.
        .task {
            if model.cameraState == .off { await model.startCamera() }
        }
        .focusedSceneValue(\.showNewBook, $showingNewBook)
        // The main window's undo manager, for the menu's «Move to Trash» (not whichever window is in front, which may
        // be the Settings).
        .onAppear { model.windowUndoManager = undoManager }
        .onChange(of: undoManager) { _, now in model.windowUndoManager = now }
        .background { if AppModel.isCheck { CheckWindowHider() } }
    }
}

/// In a check (`-moveCheck`), the window is drawn for the check's pictures but never seen: transparent, out of the
/// screens, taking no clicks, from the moment it has the view. The app is hidden and has no Dock icon
/// (`AppDelegate`), and the alerts are not shown.
private struct CheckWindowHider: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { HidingView() }
    func updateNSView(_ view: NSView, context: Context) {}

    final class HidingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            Self.hide(window)
            // SwiftUI sizes and places the window after it has its content: hidden again then, and once more when the
            // scene has settled (in case it names the frame to keep again).
            DispatchQueue.main.async { Self.hide(window) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Self.hide(window) }
        }

        static func hide(_ window: NSWindow) {
            // Nothing of the window is kept for the next launch (its frame and the sidebar: `CheckIsolation`).
            window.isRestorable = false
            window.alphaValue = 0
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior.insert(.transient)
            let far = NSScreen.screens.map(\.frame).reduce(CGRect.null) { $0.union($1) }
            window.setFrameOrigin(NSPoint(x: (far.isNull ? 0 : far.minX) - window.frame.width - 4000,
                                          y: (far.isNull ? 0 : far.minY) - window.frame.height - 4000))
        }
    }
}

/// In a check, AppKit keeps nothing in the app's own defaults, which are the user's when the check runs under Copista's
/// identifier: the window's frame («NSWindow Frame main») and the sidebar's width («NSSplitView Subview Frames main,
/// SidebarNavigationSplitView») are saved by AppKit itself, under the names SwiftUI gives the window and its split view,
/// and setting those names to nothing on the hidden window, after SwiftUI had given them, does not stop the sidebar's
/// width from being saved. So, from the launch of a check (`AppDelegate`), the setters of both names keep nothing: no
/// window and no split view of the check has a name to be saved under. In use, nothing changes.
enum CheckIsolation {
    static func install() {
        exchange(NSSplitView.self, #selector(setter: NSSplitView.autosaveName), #selector(NSSplitView.copistaCheckAutosaveName(_:)))
        exchange(NSWindow.self, #selector(NSWindow.setFrameAutosaveName(_:)), #selector(NSWindow.copistaCheckFrameAutosaveName(_:)))
    }

    private static func exchange(_ type: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let a = class_getInstanceMethod(type, original), let b = class_getInstanceMethod(type, replacement) else { return }
        method_exchangeImplementations(a, b)
    }
}

extension NSSplitView {
    /// After `CheckIsolation.install`, the setter of `autosaveName`: always nothing (this calls the original setter).
    @objc fileprivate func copistaCheckAutosaveName(_ name: String?) { copistaCheckAutosaveName(nil) }
}

extension NSWindow {
    /// After `CheckIsolation.install`, `setFrameAutosaveName(_:)`: always nothing (this calls the original).
    @objc fileprivate func copistaCheckFrameAutosaveName(_ name: String) -> Bool { copistaCheckFrameAutosaveName("") }
}

/// TEMPORARY: a switch for the column grid in the toolbar, while the design is being worked on. The permanent place
/// is the Dev menu (⌃⌘G); remove this when the design is settled.
struct ColumnGridToolbarToggle: ToolbarContent {
    @AppStorage(ColumnGrid.defaultsKey, store: CopistaDefaults.store) private var visible = false

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Toggle(isOn: $visible) {
                Label("Columns", systemImage: "rectangle.split.3x1")
            }
            .help("Show the column grid (temporary, for the design)")
        }
    }
}

/// The library, on the panel, in three columns. Everything keeps out of the margins of 20: the printed label
/// "BOOKS" from C1, each book with its first page in C1 and its title and number of pages in C2–C3, and at the
/// bottom New Book (C1–C2) and reload (C3), above the bottom margin.
///
/// A page dragged from the strip can be dropped on another scan, to move its photograph to the end of that scan
/// (for pages scanned into the wrong one). While a page is held, the other scans have their page edged in the light,
/// dashed: they take it; the one under the pointer is lit, and says where the page goes.
struct LibrarySidebar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Binding var showingNewBook: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.block) {
                    PrintedLabel("Books", lit: !model.books.isEmpty)
                        .headerRow()
                    ForEach(model.books) { summary in
                        Button {
                            model.open(summary)
                        } label: {
                            let open = model.book?.folder.standardizedFileURL == summary.folder.standardizedFileURL
                            BookRow(summary: summary, selected: open,
                                    target: model.drag != nil && !open,
                                    dropping: model.drag?.scan?.standardizedFileURL == summary.folder.standardizedFileURL)
                        }
                        .buttonStyle(.plain)
                        .onDrop(of: [.copistaCapture], delegate: ScanDrop(model: model, folder: summary.folder,
                                                                          undoManager: undoManager))
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([summary.folder]) }
                            Divider()
                            Button("Move to Trash") { model.moveToTrashUndoably(summary.folder, undoManager: undoManager) }
                        }
                    }
                }
                .padding(Columns.margin)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
            // With nothing in the library the sidebar stays empty: the welcome screen already offers a new scan, and
            // there is nothing to reload.
            if !model.books.isEmpty {
                Hairline()
                HStack(spacing: Columns.gutter) {
                    Button { showingNewBook = true } label: {
                        Label("New", systemImage: "plus").frame(maxWidth: .infinity)
                    }
                    .columns(2)
                    Button { model.reloadLibrary() } label: {
                        Image(systemName: "arrow.clockwise").frame(maxWidth: .infinity)
                    }
                    .columns(1)
                    .help("Reload the list of books")
                }
                .padding(Columns.margin)
            }
        }
        .background(Palette.panel)
        .columnGrid("Library")
    }
}

/// Takes a page dragged from the strip onto a scan of the library other than the open one: its photograph moves to the
/// end of that scan (`AppModel.dropOnScan`). What the rows show comes from the model's drag, which the end of the
/// drag clears, whatever the end. SwiftUI hands it the drop; what it does with it is in `accepts`, `entered`, `exited`
/// and `perform`, which the check (`-moveCheck`) calls as SwiftUI does.
struct ScanDrop: DropDelegate {
    let model: AppModel
    let folder: URL
    let undoManager: UndoManager?

    func validateDrop(info: DropInfo) -> Bool { accepts(carriesAPhotograph: info.hasItemsConforming(to: [.copistaCapture])) }
    func dropEntered(info: DropInfo) { entered() }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { exited() }
    func performDrop(info: DropInfo) -> Bool { perform() }

    /// A photograph of the strip held, over a scan other than the open one.
    func accepts(carriesAPhotograph: Bool) -> Bool { carriesAPhotograph && model.scanTakesTheDrag(folder) }
    func entered() { model.dragOverScan(folder) }
    func exited() {
        if model.drag?.scan?.standardizedFileURL == folder.standardizedFileURL { model.dragOverScan(nil) }
    }
    func perform() -> Bool { model.dropOnScan(folder, undoManager: undoManager) }
}

/// A book in the library: its first page in C1, its title and number of pages in C2–C3. The open book has its
/// page edged in the light and its title in the heavier weight. While a page is dragged, the other books have their
/// page edged in the light, dashed; the one it is held over is lit, and the line under the title says «Move to
/// “title”».
struct BookRow: View {
    let summary: BookSummary
    var selected = false
    var target = false
    var dropping = false

    var body: some View {
        HStack(alignment: .top, spacing: Columns.gutter) {
            Group {
                if let first = summary.firstPage {
                    ThumbnailImage(url: summary.folder.appendingPathComponent(first), size: 240)
                } else {
                    Image(systemName: "book.closed")
                        .foregroundStyle(Palette.inkMuted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: Columns.thumbnail.width, height: Columns.thumbnail.height)
            .face()
            .overlay {
                if selected || dropping {
                    RoundedRectangle(cornerRadius: Corner.fine).strokeBorder(Palette.light, lineWidth: Stroke.mark)
                } else if target {
                    RoundedRectangle(cornerRadius: Corner.fine)
                        .strokeBorder(Palette.light, style: StrokeStyle(lineWidth: Stroke.mark, dash: [Space.tight, Space.tight]))
                }
            }
            .paperShadow()
            VStack(alignment: .leading, spacing: Space.hair) {
                Text(summary.title)
                    .font(Typeface.body(selected ? .semibold : .regular))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(3)
                Group {
                    if dropping {
                        Text("Move to “\(summary.title)”")
                    } else if summary.pageCount == 1 { Text("1 page") } else { Text("\(summary.pageCount) pages") }
                }
                .font(Typeface.label(dropping ? .medium : .regular))
                .foregroundStyle(dropping ? Palette.lightText : Palette.inkSecondary)
            }
            .columns(2)
        }
        // Lit while a page is held over it.
        .background {
            if dropping {
                RoundedRectangle(cornerRadius: Corner.fine).fill(Palette.light.opacity(Alpha.faint))
            }
        }
        .animation(.easeOut(duration: 0.12), value: dropping)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// No book open: the name of the app in the serif title, what it does, and New Book, all from C1.
struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    static let steps: [LocalizedStringKey] = [
        "Connect the scanner to the Mac. The picture appears by itself.",
        "New Book, and give it a title.",
        "Take the pictures with the Space bar, or switch on Auto and turn the pages.",
        "File › Export as PDF when you are done.",
    ]
    @Binding var showingNewBook: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Space.margin) {
            Text("Copista")
                .font(Typeface.hero)
                .foregroundStyle(Palette.ink)
            Text("Photograph a book page by page with an overhead scanner. Copista finds the pages, flattens the curve near the spine, and keeps the untouched photographs.")
                .font(Typeface.body())
                .foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .columns(6)
            // Four short steps for whoever opens Copista for the first time.
            VStack(alignment: .leading, spacing: Space.base) {
                ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: Space.base) {
                        Text(verbatim: "\(index + 1)")
                            .font(Typeface.labelMono())
                            .foregroundStyle(Palette.lightText)
                            .frame(width: Columns.margin, alignment: .leading)
                        Text(step)
                            .font(Typeface.body())
                            .foregroundStyle(Palette.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("More in the Help (⌘?).")
                    .font(Typeface.label())
                    .foregroundStyle(Palette.inkSecondary)
                    .padding(.leading, Columns.margin + Space.base)
            }
            .columns(6)
            Button {
                showingNewBook = true
            } label: {
                Text("New Book…").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Palette.light)
            .controlSize(.large)
            .columns(2)
            Text("Books are kept in \(model.libraryURL.path)")
                .font(Typeface.label())
                .foregroundStyle(Palette.inkSecondary)
                .columns(6)
        }
        .padding(.horizontal, Columns.margin)
        .padding(.vertical, Columns.margin * 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.panel)
        .columnGrid("Welcome")
    }
}

/// A new book: the title across the six columns of the sheet, Cancel (C3–C4) and Create (C5–C6).
struct NewBookSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            Text("New Book")
                .font(Typeface.title())
                .foregroundStyle(Palette.ink)
            TextField("Title", text: $title, prompt: Text("Title of the book"))
                .textFieldStyle(.roundedBorder)
                .columns(6)
                .onSubmit(create)
            Text("A folder for it is made in \(model.libraryURL.path).")
                .font(Typeface.label())
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .columns(6)
            HStack(spacing: Columns.gutter) {
                Color.clear.columns(2).frame(height: 0)
                Button(role: .cancel) { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    .columns(2)
                Button(action: create) { Text("Create").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .columns(2)
            }
            .padding(.top, Space.base)
        }
        .padding(Columns.margin)
        .frame(width: Columns.panel(6), alignment: .leading)
        .background(Palette.panel)
        .columnGrid("New Book")
    }

    private func create() {
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        model.createBook(title: trimmed)
        dismiss()
    }
}

// MARK: - Menu commands

struct ShowNewBookKey: FocusedValueKey {
    typealias Value = Binding<Bool>
}

extension FocusedValues {
    var showNewBook: Binding<Bool>? {
        get { self[ShowNewBookKey.self] }
        set { self[ShowNewBookKey.self] = newValue }
    }
}
