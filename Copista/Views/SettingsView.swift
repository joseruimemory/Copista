import AppKit
import CopistaKit
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    /// The tab last shown, kept so that the settings open where they were left.
    @AppStorage("settingsTab", store: CopistaDefaults.store) private var tab = "general"
    /// The tabs there are: a tab kept from before that is no longer one opens General.
    private static let tabs: Set<String> = ["general", "capture", "scale"]

    var body: some View {
        TabView(selection: Binding(get: { Self.tabs.contains(tab) ? tab : "general" }, set: { tab = $0 })) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            CaptureSettings().tabItem { Label("Capture", systemImage: "camera") }.tag("capture")
            CalibrationSettings().tabItem { Label("Scale", systemImage: "ruler") }.tag("scale")
        }
        .frame(width: Columns.span(7))
        .background(SettingsWindowFinder { model.settingsWindow = $0 })
        .padding(Columns.margin)
        .background(Palette.panel)
    }
}

private func chooseFolder(prompt: String, startingAt url: URL?) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    panel.allowsMultipleSelection = false
    panel.prompt = prompt
    panel.directoryURL = url
    return panel.runModal() == .OK ? panel.url : nil
}

struct GeneralSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            LabeledContent("Books folder") {
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(model.libraryURL.path).lineLimit(2).truncationMode(.middle).font(Typeface.body())
                    Button("Choose…") {
                        if let url = chooseFolder(prompt: String(localized: "Choose"), startingAt: model.libraryURL) {
                            model.libraryURL = url
                        }
                    }
                }
            }
            Toggle("Keep the untouched photographs as PNG (lossless, about six times larger)", isOn: $model.keepOriginalsAsPNG)
            Toggle("Play a sound when a picture is taken", isOn: $model.playSound)
            // The printed page numbers checked after each picture.
            VStack(alignment: .leading, spacing: Space.tight) {
                Toggle("Warn about skipped pages", isOn: $model.warnSkippedPages)
                Text("After each picture, Copista reads the page numbers and says if pages were skipped, with two short knocks, even with the picture's sound off.")
                    .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

struct CaptureSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            LabeledContent("Automatic capture") {
                VStack(alignment: .leading) {
                    // Numbers in the user's own way of writing them («0,4 s» in Portuguese).
                    Slider(value: $model.stillSeconds, in: 0.4...2.0, step: 0.1) {
                        Text("Wait")
                    } minimumValueLabel: {
                        Text("\(0.4, format: .number) s")
                    } maximumValueLabel: {
                        Text("\(2, format: .number) s")
                    }
                    Text("Take the picture after the page has been still for \(model.stillSeconds, format: .number.precision(.fractionLength(1))) s.")
                        .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
                }
            }
            AutoRulePicker(onlyNewPages: $model.autoOnlyNewPages, lineFont: Typeface.label())
            VStack(alignment: .leading, spacing: Space.tight) {
                GrainPicker(selection: $model.framesPerPicture)
                Text("To take grain away, the app joins several frames in a row into one picture; the original must be still.")
                    .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
            }
            Toggle("Turn pictures upside down (scanner used from the other side of the table)", isOn: $model.rotate180)
            VStack(alignment: .leading, spacing: Space.tight) {
                Toggle("Correct the light and the colour", isOn: $model.correctLight)
                Text(model.lightField == nil
                     ? "Each page is evened out by its own paper, with the paper at the same level on every page. Calibrate the light to take away the colour of the scanner's lamps too."
                     : "Each page is evened out by the scanner's light and by its own paper, without the colour of its lamps. The untouched photographs stay as they were taken.")
                    .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
            }
            LightCalibration()
            VStack(alignment: .leading, spacing: Space.tight) {
                Toggle("Measure the light on the paper", isOn: $model.measureLightOnPaper)
                Text("Copista sets the scanner's picture by the light on the paper, not on the black mat, so that light covers do not come out burnt. Off, the picture is the scanner's own.")
                    .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
            }
            LabeledContent("Simulated scanner") {
                VStack(alignment: .leading, spacing: Space.tight) {
                    Text(model.simulatorFolder?.path ?? String(localized: "No folder chosen"))
                        .lineLimit(2).truncationMode(.middle).font(Typeface.body())
                    Button("Choose Folder of Pictures…") {
                        if let url = chooseFolder(prompt: String(localized: "Choose"), startingAt: model.simulatorFolder) {
                            model.simulatorFolder = url
                        }
                    }
                    Text("Plays photographs as if they came from a scanner, to try Copista without one.")
                        .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// The scanner's light, measured once on white paper over the mat: what was measured, and the button to measure it
/// again. The light can be measured with the camera, as the scale.
struct LightCalibration: View {
    @Environment(AppModel.self) private var model
    @State private var result: String?

    var body: some View {
        LabeledContent("Scanner light") {
            VStack(alignment: .leading, spacing: Space.tight) {
                if let field = model.lightField {
                    // Numbers in the user's own way of writing them («16,0 %» in Portuguese).
                    Text("Calibrated on \(field.date.formatted(date: .numeric, time: .omitted)): the light on the paper varied \(field.evennessBefore, format: .percent.precision(.fractionLength(1))); corrected, \(field.evennessAfter, format: .percent.precision(.fractionLength(1))).")
                        .font(Typeface.body())
                } else {
                    Text("Not calibrated").font(Typeface.body()).foregroundStyle(Palette.inkSecondary)
                }
                Button(model.isCalibratingLight ? "Calibrating…" : "Calibrate the Light") {
                    result = nil
                    Task {
                        do {
                            if try await model.calibrateLight() != nil {
                                result = String(localized: "Calibrated: the next pictures come out with the light corrected. For the ones taken before, use Capture › Make All Pages Again.")
                            }
                        } catch {
                            result = error.userMessage
                        }
                    }
                }
                .disabled(!model.canCalibrateLight)
                Text("Cover the mat with white paper (two A4 sheets side by side are enough) and press.")
                    .font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
                if !model.isCameraRunning {
                    Text("Start the camera first.").font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
                }
                if let result { Text(result).font(Typeface.body()).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

struct CalibrationSettings: View {
    @Environment(AppModel.self) private var model
    @State private var measuring = false
    @State private var result: String?

    var body: some View {
        Form {
            LabeledContent("Scale") {
                if let dpi = model.manifest?.dpi ?? model.defaultDPI {
                    Text("\(dpi, format: .number.precision(.fractionLength(0))) pixels per inch")
                } else {
                    Text("Not measured").foregroundStyle(Palette.inkSecondary)
                }
            }
            VStack(alignment: .leading, spacing: Space.base) {
                Text("Lay an A4 sheet flat under the scanner, away from the book, and measure. The scale is written into every page so that PDFs come out at the real size of the book.")
                    .font(Typeface.body()).foregroundStyle(Palette.inkSecondary)
                HStack {
                    Button(measuring ? "Measuring…" : "Measure with an A4 Sheet") {
                        measuring = true
                        Task {
                            let m = await model.calibrateWithA4()
                            measuring = false
                            if let m {
                                result = String(localized: "\(m.dpi, format: .number.precision(.fractionLength(0))) pixels per inch; the camera is \(m.keystoneDegrees, format: .number.precision(.fractionLength(1)))° off straight down.")
                            } else {
                                result = String(localized: "No A4 sheet was found. Start the camera, put the sheet flat on a dark background and try again.")
                            }
                        }
                    }
                    .disabled(measuring || !model.canMeasureScale)
                    if !model.isCameraRunning {
                        Text("Start the camera first.").font(Typeface.label()).foregroundStyle(Palette.inkSecondary)
                    }
                }
                if let result { Text(result).font(Typeface.body()) }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// Tells the model which window the Settings are in, for Edit › Undo (`AppModel.fallsThrough`).
private struct SettingsWindowFinder: NSViewRepresentable {
    let found: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView { FindingView(found: found) }
    func updateNSView(_ view: NSView, context: Context) {}

    final class FindingView: NSView {
        let found: (NSWindow) -> Void
        init(found: @escaping (NSWindow) -> Void) { self.found = found; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError("not from a nib") }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }
}
