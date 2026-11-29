import CopistaKit
import SwiftUI

/// The working view of a book, in three columns: the live picture on the glass with the strip of pages under it,
/// and the inspector on the right. The library is the sidebar of the window.
struct CaptureView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showInspector", store: CopistaDefaults.store) private var showInspector = true

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                LivePanel()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PageStrip()
                    .frame(height: PageStrip.height)
            }
            .frame(minWidth: Columns.panel(Columns.liveMinimum))
            if showInspector {
                Hairline(axis: .vertical)
                CaptureInspector()
                    .frame(width: Columns.panel(Columns.inspector))
                    .frame(maxHeight: .infinity)
            }
        }
        .toolbar { toolbarContent }
        .navigationTitle(model.manifest?.title ?? "Copista")
        .navigationSubtitle(subtitle)
        .sheet(item: Binding(get: { croppingRecord.map(CropTarget.init) }, set: { if $0 == nil { model.croppingCaptureID = nil } })) { target in
            if let book = model.book {
                CropEditor(record: target.record, photoURL: book.url(for: target.record.original))
                    .environment(model)
            }
        }
    }

    private var subtitle: String {
        guard let manifest = model.manifest else { return "" }
        let pages = manifest.pageCount
        var text = pages == 1 ? String(localized: "1 page") : String(localized: "\(pages) pages")
        if model.pendingProcessing > 0 { text += " · " + String(localized: "processing \(model.pendingProcessing)") }
        return text
    }

    private var croppingRecord: CaptureRecord? {
        guard let id = model.croppingCaptureID else { return nil }
        return model.manifest?.captures.first(where: { $0.id == id })
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            CameraMenu()
            Toggle(isOn: Binding(get: { model.showGrid }, set: { model.showGrid = $0 })) {
                Label("Grid", systemImage: "grid")
            }
            .help("Show the alignment grid")
            Toggle(isOn: Binding(get: { model.showOutline }, set: { model.showOutline = $0 })) {
                Label("Outline", systemImage: "viewfinder")
            }
            .help("Show where the pages will be cut")
            Toggle(isOn: $showInspector) {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help("Show the inspector")
        }
    }
}

// MARK: - The live panel

/// The live picture with its status and its controls. The picture is the only thing on the glass; the status row
/// above it and the control bar below it are on the panel, a gutter away from the picture, because the scanner's
/// mat is black and anything dark beside it disappears. From the top: the margin (20), the status row (20), the
/// well of the picture, a gutter (20), the control bar, one column square high (60), the margin (20). Across, the
/// panel has an odd number of columns, centred (`OddColumns`), so that the shutter sits on the middle one.
struct LivePanel: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        // The glass and the control strip take the whole width, 20 off the library and off the inspector, at any
        // window size. The controls keep their five columns, centred in the strip with at least 20 on each side;
        // the status row keeps its odd columns, centred over the glass.
        GeometryReader { geometry in
            let count = Columns.oddCount(in: geometry.size.width)
            VStack(spacing: 0) {
                LiveStatusRow(columns: count)
                    .headerRow(.center)
                    // A gutter between the printed line and the glass, so the text does not sit on the picture.
                    .padding(.bottom, Columns.gutter)
                pictureWell
                ControlBar(columns: 5)
                    .frame(height: Columns.column)
                    .padding(.vertical, Space.base)
                    .padding(.horizontal, Columns.margin)
                    .frame(maxWidth: .infinity)
                    .background {
                        RoundedRectangle(cornerRadius: Plate.corner)
                            .fill(Palette.plate)
                            .plateShadow()
                    }
                    .padding(.top, Columns.gutter - Space.base)
            }
            .padding(Columns.margin)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .columnGrid("Live")
        }
        .background(Palette.panel)
    }

    /// The glass: the picture, and what is drawn on it about it.
    private var pictureWell: some View {
        ZStack {
            Palette.glassDeep
            if model.isCameraRunning {
                let frameSize = CGSize(width: max(1, model.liveStatus.frameWidth), height: max(1, model.liveStatus.frameHeight))
                LivePreview(bridge: model.preview)
                PreviewOverlay(
                    frameSize: frameSize,
                    showGrid: model.showGrid,
                    layout: model.fixedLayout ?? (model.showOutline ? model.liveStatus.layout : nil),
                    mode: model.shownMode, flash: model.flash,
                    fixed: model.fixedLayout != nil)
                if model.fixedLayout != nil {
                    LiveOutlineEditor(frameSize: frameSize, mode: model.shownMode,
                                      layout: Binding(get: { model.fixedLayout ?? PageLayout(paper: .zero) },
                                                      set: { model.fixedLayout = $0 }))
                }
            } else {
                CameraPlaceholder()
                    .environment(\.colorScheme, .dark)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Corner.fine))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The status row above the picture, printed on the panel, nine columns centred like the control bar: what the
/// camera delivers (C1–C4), what flattens the pages (C5–C6), and what the capture is doing or the retake under way
/// (C7–C9). Lit in the orange of text while there is something to say, dim otherwise.
struct LiveStatusRow: View {
    @Environment(AppModel.self) private var model
    /// The live panel's odd number of columns: 9 or more as designed; 5 or 7 on the smallest sheet, where the camera
    /// takes what is left after the flattening (1 column) and the capture (2).
    var columns = 9
    private var wide: Bool { columns >= 9 }

    var body: some View {
        if let notice = model.liveNotice {
            // A passing problem (a picture not taken, say), in words, across the nine columns, in the light, until it
            // goes. On the panel, never on the glass.
            Text(notice)
                .font(Typeface.label(.medium))
                .foregroundStyle(Palette.lightText)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(notice)
                .columns(columns)
                .frame(maxWidth: .infinity)
        } else {
            HStack(spacing: Columns.gutter) {
                cameraStatus.columns(wide ? 4 : columns - 3)
                flatteningStatus.columns(wide ? 2 : 1)
                captureStatus.columns(wide ? 3 : 2)
            }
            .font(Typeface.caption())
            .kerning(Typeface.printedKerning)
            .textCase(.uppercase)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var cameraStatus: some View {
        switch model.cameraState {
        case .running(let name):
            HStack(spacing: Space.base) {
                Text(name)
                if model.liveStatus.frameWidth > 0 {
                    Text(verbatim: "\(model.liveStatus.frameWidth) × \(model.liveStatus.frameHeight)")
                    Text(String(format: "%.0f fps", model.liveStatus.framesPerSecond))
                }
            }
            .monospacedDigit()
            .foregroundStyle(Palette.lightText)
        case .starting:
            Text("Starting the camera…").foregroundStyle(Palette.inkMuted)
        case .noScanner:
            Text("No scanner").foregroundStyle(Palette.inkMuted)
        case .off, .failed:
            Text("Camera off").foregroundStyle(Palette.inkMuted)
        }
    }

    /// What flattens the pages: UVDoc; the warning when nothing does.
    @ViewBuilder
    private var flatteningStatus: some View {
        if case .missing(let why) = model.dewarperState {
            Text("Not flattening").foregroundStyle(Palette.lightText).help(why)
        } else {
            Text(verbatim: "UVDoc").foregroundStyle(Palette.inkMuted)
                .help("Copista flattens the pages with UVDoc")
        }
    }

    @ViewBuilder
    private var captureStatus: some View {
        if let replacing = model.replacingCaptureID {
            HStack(spacing: Space.base) {
                Text("Retaking \(replacing)").foregroundStyle(Palette.lightText)
                Button("Cancel") { model.replacingCaptureID = nil }
                    .buttonStyle(.link)
                    .help("Cancel retake")
            }
        } else if model.autoCapture && model.isCameraRunning {
            AutoStatus(state: model.liveStatus.state)
        } else if let tilt = model.liveStatus.layout?.tiltDegrees, abs(tilt) > CapturePipeline.straighteningLimit {
            // Beyond what is straightened: said so, and the book is cut as it lies.
            Text("Too tilted: straighten the book")
                .foregroundStyle(Palette.lightText)
                .help("Above 15° Copista does not turn the photograph; lay the book straighter")
        } else if let tilt = model.liveStatus.layout?.tiltDegrees, abs(tilt) > 0.5 {
            // The book lies tilted: said before the picture is taken. An open book is turned straight anyway.
            // Said with the correction that will be made. A whole photo is kept as it came, so there only the tilt is
            // shown.
            if model.mode == .raw {
                Text("Tilted \(abs(tilt), format: .number.precision(.fractionLength(1)))°")
                    .foregroundStyle(Palette.lightText)
                    .help("The book lies tilted; a whole photo is kept as it came")
            } else {
                Text("Tilted: correcting \(-tilt, format: .number.precision(.fractionLength(1)).sign(strategy: .always()))°")
                    .foregroundStyle(Palette.lightText)
                    .help("The book lies tilted; Copista turns it straight before it cuts the pages")
            }
        } else {
            Color.clear
        }
    }
}

/// What the automatic capture is doing, lit.
struct AutoStatus: View {
    let state: AutoCaptureState

    var body: some View {
        HStack(spacing: Space.base) {
            switch state {
            case .idle:
                Text("Turn the page")
            case .moving:
                Text("Moving…")
            case .settling(let progress):
                Text("Hold still")
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .tint(Palette.light)
                    .frame(width: Columns.column)
            case .waitingForBook:
                // No book on the mat: Auto stays on and photographs nothing until one is laid on it. Dim, like the
                // other quiet states of the row: there is nothing to do but lay the book.
                Text("Waiting for the book")
                    .foregroundStyle(Palette.inkMuted)
                    .help("Auto is on: it takes a picture when a book or a page lies still on the mat")
            }
        }
        .foregroundStyle(Palette.lightText)
    }
}

/// The controls under the picture, on the panel, nine columns centred under it and balanced on the shutter, which
/// is on the middle column (C5): the mode (C3–C4) on its left, Auto (C6) and Fix (C7) on its right, and the outer
/// columns empty. The live panel has an odd number of columns, so the shutter is always under the centre of the
/// picture. What a picture is (a cover, the back cover) is marked afterwards, in the inspector or the strip.
struct ControlBar: View {
    @Environment(AppModel.self) private var model
    @State private var showingAutoOptions = false
    /// The live panel's odd number of columns: the empty outer columns are what is left on each side of the five the
    /// controls take (two each side at 9, none at 5).
    var columns = 9
    private var outer: Int { max(0, (columns - 5) / 2) }

    var body: some View {
        @Bindable var model = model
        HStack(spacing: Columns.gutter) {
            if outer > 0 { Color.clear.columns(outer).frame(height: 0) }

            ColumnPopUp(options: [(CaptureMode.auto, String(localized: "Automatic")),
                                  (CaptureMode.spread, String(localized: "Open book")),
                                  (CaptureMode.single, String(localized: "Single page")),
                                  (CaptureMode.raw, String(localized: "As is"))],
                        selection: $model.mode)
                .columns(2)
                .accessibilityLabel(Text("Mode"))
                .help("How the picture is turned into pages")

            ShutterButton()
                .columns(1, alignment: .center)

            // A click on Auto, when it is off, opens its settings in a balloon: OK switches it on with them, Cancel
            // leaves it off. When it is on, a click switches it off. No right click or long press, which only those
            // who know would find.
            Toggle("Auto", isOn: Binding(get: { model.autoCapture },
                                         set: { on in if on { showingAutoOptions = true } else { model.autoCapture = false } }))
                .toggleStyle(LightKeyToggleStyle())
                .columns(1)
                .popover(isPresented: $showingAutoOptions, arrowEdge: .top) {
                    AutoOptions(done: { switchOn in
                        if switchOn { model.autoCapture = true }
                        showingAutoOptions = false
                    })
                    .environment(model)
                }
                .help("Take the picture by itself when the page is still")

            Toggle("Fix", isOn: Binding(get: { model.fixedLayout != nil }, set: { _ in model.toggleFixedOutline() }))
                .toggleStyle(LightKeyToggleStyle())
                .columns(1)
                .help("Fix the outline and adjust it by hand; every picture is then cut there")

            if outer > 0 { Color.clear.columns(outer).frame(height: 0) }
        }
        .frame(maxWidth: .infinity)
    }
}

/// The main action, in the one light: a circle exactly one column wide, on the middle column of the live panel.
struct ShutterButton: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            Task { await model.takePicture() }
        } label: {
            if model.isTakingPicture { ProgressView().controlSize(.small) } else { Color.clear }
        }
        .buttonStyle(BraunDome(enabled: model.canTakePicture || model.isTakingPicture))
        .disabled(!model.canTakePicture)
        .keyboardShortcut(.space, modifiers: [])
        .help("Take a picture (Space)")
    }
}

/// The shutter, after the orange push button of a study of Dieter Rams's designs: a flat disc in the one light,
/// its rim faintly lit from inside, sitting on a black base that shows below it, and a small light above, outside
/// the button, saying it is ready (My Bright Shadow's grammar: the state apart from the action). Pressed, the disc
/// goes down onto its base.
struct BraunDome: ButtonStyle {
    var enabled = true

    func makeBody(configuration: Configuration) -> some View {
        let size = Size.shutter
        let pressed = configuration.isPressed
        return ZStack {
            // The flat disc, slightly concave like a Braun key: its top edge in a faint shade, its lower edge faintly
            // lit, and the plate's soft shadow under it. No base, no gloss.
            Circle()
                .fill(Palette.light)
                .overlay(
                    Circle()
                        .strokeBorder(LinearGradient(colors: [Color.black.opacity(Alpha.faint), Color.white.opacity(Alpha.faint)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 2)
                        .blur(radius: 1.5)
                        .clipShape(Circle()))
                .frame(width: size, height: size)
                .plateShadow()
                .scaleEffect(pressed ? 0.97 : 1)
            configuration.label
        }
        .frame(width: size, height: size)
        // The ready light, above the button.
        .overlay(alignment: .top) {
            Circle()
                .fill(enabled ? Palette.light : Palette.inkMuted.opacity(Alpha.soft))
                .frame(width: Size.readyLight, height: Size.readyLight)
                .offset(y: -(Size.readyLight + Space.base))
        }
        .contentShape(Circle())
        .opacity(enabled ? 1 : Alpha.disabled)
        .animation(.easeOut(duration: 0.07), value: pressed)
    }
}

/// Shown in the well when there is no picture. Problems of the camera are said here, never in an alert: the scanner
/// missing, calmly, as a state the app works in; a failure, with what can be done about it.
struct CameraPlaceholder: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: Space.gap) {
            Image(systemName: model.cameraState == .noScanner ? "cable.connector" : "camera.metering.unknown")
                .font(.system(size: Size.emptySymbol))
                .foregroundStyle(Palette.glassLabel)
            switch model.cameraState {
            case .starting:
                ProgressView("Starting the camera…")
                    .foregroundStyle(Palette.glassLabel)
            case .noScanner:
                VStack(spacing: Space.tight) {
                    Text("The scanner is not connected.")
                        .font(Typeface.body(.medium))
                        .foregroundStyle(Palette.glassInk)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: Columns.span(5))
            case .failed(let message):
                Text(message)
                    .font(Typeface.body())
                    .foregroundStyle(Palette.glassInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: Columns.span(5))
                Button("Try again") { Task { await model.startCamera() } }
            default:
                Group {
                    if model.cameras.isEmpty { Text("No camera is connected.") } else { Text("The camera is off.") }
                }
                .font(Typeface.body())
                .foregroundStyle(Palette.glassInk)
                Button("Start Camera") { Task { await model.startCamera() } }
                    .buttonStyle(.borderedProminent)
                    .tint(Palette.light)
            }
        }
        .padding(Space.margin)
    }
}

/// Picks the camera (or the simulator) and starts or stops it. There is no engine to choose: Copista always takes
/// and flattens the pictures itself.
struct CameraMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Menu {
            ForEach(model.cameras) { camera in
                Button {
                    model.choose(.camera(camera.id))
                } label: {
                    if model.isChosen(camera) {
                        Label(cameraTitle(camera), systemImage: "checkmark")
                    } else {
                        Text(cameraTitle(camera))
                    }
                }
            }
            Divider()
            Button {
                model.choose(.simulator)
            } label: {
                if model.pickedSource == .simulator {
                    Label("Simulated scanner", systemImage: "checkmark")
                } else {
                    Text("Simulated scanner")
                }
            }
            Divider()
            if model.isCameraRunning {
                Button("Stop Camera") { model.stopCamera() }
            } else {
                Button("Start Camera") { Task { await model.startCamera() } }
            }
            Button("Refresh List") { model.refreshCameras() }
        } label: {
            Label("Camera", systemImage: model.isCameraRunning ? "camera.fill" : "camera")
        }
        .help("Choose the camera")
    }

    private func cameraTitle(_ camera: CameraInfo) -> String {
        "\(camera.name) — \(camera.megapixels.formatted(.number.precision(.fractionLength(1)))) MP"
    }
}

/// The capture shown in the crop editor.
struct CropTarget: Identifiable {
    let record: CaptureRecord
    var id: String { record.id }
}

/// The settings of the automatic capture, in the balloon that a click on Auto opens: the same values as Settings ›
/// Capture, so that whoever wants to can adjust them while working. OK switches Auto on, Cancel leaves it off.
struct AutoOptions: View {
    @Environment(AppModel.self) private var model
    let done: (Bool) -> Void

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: Space.block) {
            Text("Automatic capture").font(Typeface.body(.medium))
            VStack(alignment: .leading, spacing: Space.tight) {
                Text("Take the picture after the page has been still for \(model.stillSeconds, format: .number.precision(.fractionLength(1))) s.")
                    .font(Typeface.body())
                Slider(value: $model.stillSeconds, in: 0.4...2.0, step: 0.1)
            }
            AutoRulePicker(onlyNewPages: $model.autoOnlyNewPages)
            VStack(alignment: .leading, spacing: Space.tight) {
                GrainPicker(selection: $model.framesPerPicture)
                Text("To take grain away, the app joins several frames in a row into one picture; the original must be still.")
                    .font(Typeface.caption(.regular)).foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Toggle("Play a sound when a picture is taken", isOn: $model.playSound)
            HStack {
                Spacer()
                Button("Cancel") { done(false) }.keyboardShortcut(.cancelAction)
                Button("OK") { done(true) }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(Columns.margin)
        .frame(width: Columns.span(4) + Columns.margin * 2)
    }
}

/// What Auto photographs: every movement followed by stillness, or only a page that differs from the last picture,
/// with a line on what each is for.
struct AutoRulePicker: View {
    @Binding var onlyNewPages: Bool
    /// The line's type: the balloon's caption, or the Settings' label.
    var lineFont: Font = Typeface.caption(.regular)

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Picker("Take a picture", selection: $onlyNewPages) {
                Text("At every movement").tag(false)
                Text("Only of new pages").tag(true)
            }
            Text(onlyNewPages
                 ? "Compares the page with the last picture, letter by letter, and skips it if it is the same one, so you can straighten the book."
                 : "Moving and stopping takes a picture of whatever is there. Suits any book; straightening the book takes it again.")
                .font(lineFont).foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// How much grain to take away: «Normal», «Less» or «Least», which are 1, 2 or 4 frames in a row averaged into one
/// picture (`AppModel.framesPerPicture`). Named for the result: «Frames per picture», its first name, was not
/// understood.
struct GrainPicker: View {
    @Binding var selection: Int

    var body: some View {
        Picker("Grain", selection: $selection) {
            Text("Normal").tag(1)
            Text("Less").tag(2)
            Text("Least").tag(4)
        }
    }
}
