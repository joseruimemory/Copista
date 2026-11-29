import CopistaKit
import SwiftUI

/// Details of the selected capture, on the panel, in four columns: the untouched photograph with the cut drawn on
/// it (C1–C4), the pages made from it (C1–C2 and C3–C4), what the capture is (C1–C4), the actions on it, and
/// where it came from.
struct CaptureInspector: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if let book = model.book, let id = model.selectedCaptureID,
               let record = model.manifest?.captures.first(where: { $0.id == id }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.margin) {
                        header(record)
                        photograph(record, book: book)
                        pages(record, book: book)
                        role(record)
                        actions(record)
                        details(record)
                    }
                    .padding(Columns.margin)
                    .frame(width: Columns.panel(Columns.inspector), alignment: .leading)
                }
            } else {
                VStack(alignment: .leading, spacing: Space.gap) {
                    Image(systemName: "sidebar.right")
                        .font(.system(size: Size.emptySymbol))
                        .foregroundStyle(Palette.dim)
                    Text("Select a page to see its details.")
                        .font(Typeface.body())
                        .foregroundStyle(Palette.inkSecondary)
                        .columns(Columns.inspector)
                }
                .padding(Columns.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .background(Palette.panel)
        .columnGrid("Inspector")
    }

    // MARK: Blocks

    /// The role of the capture in the book (C1–C2) and its id (C3–C4, to the end of the column).
    private func header(_ record: CaptureRecord) -> some View {
        HStack(spacing: Columns.gutter) {
            Text(roleTitle(model.manifest?.role(of: record) ?? record.role))
                .font(Typeface.title())
                .foregroundStyle(Palette.ink)
                .columns(2)
            Text(record.id)
                .font(Typeface.labelMono())
                .foregroundStyle(Palette.inkSecondary)
                .columns(2, alignment: .trailing)
        }
        .headerRow()
    }

    /// The untouched photograph, the width of the four columns, with the cut drawn in the light.
    private func photograph(_ record: CaptureRecord, book: Book) -> some View {
        let width = Columns.span(Columns.inspector)
        let aspect = record.originalHeight > 0 ? CGFloat(record.originalHeight) / CGFloat(max(1, record.originalWidth)) : 0.75
        return VStack(alignment: .leading, spacing: Space.base) {
            PrintedLabel("Photograph", lit: true)
            ThumbnailImage(url: book.url(for: record.original), size: 700)
                .overlay {
                    GeometryReader { geo in
                        if let layout = record.layout {
                            cutPath(record, layout: layout, in: geo.size)
                                .stroke(Palette.light, lineWidth: Stroke.line)
                        }
                    }
                }
                .frame(width: width, height: (width * aspect).rounded())
                .clipShape(RoundedRectangle(cornerRadius: Corner.fine))
                .overlay(RoundedRectangle(cornerRadius: Corner.fine).strokeBorder(Palette.ring, lineWidth: Stroke.hairline))
                .paperShadow()
        }
    }

    private func cutPath(_ record: CaptureRecord, layout: PageLayout, in size: CGSize) -> Path {
        let fit = aspectFitRect(imageSize: CGSize(width: record.originalWidth, height: record.originalHeight), in: size)
        let sx = fit.width / CGFloat(max(1, record.originalWidth))
        let sy = fit.height / CGFloat(max(1, record.originalHeight))
        let onPhoto = { (p: CGPoint) in CGPoint(x: fit.minX + p.x * sx, y: fit.minY + p.y * sy) }
        // As the paper lies on the photograph: an open book that was turned straight before it was cut has its cut
        // turned back onto the photograph as it was taken; a tilted book is drawn tilted, as on the live picture.
        let drawn = layout.drawn(straightenedBy: record.straightenedDegrees,
                                 width: record.originalWidth, height: record.originalHeight)
        return Path { path in
            path.addLines((record.quad ?? drawn.corners).points.map(onPhoto))
            path.closeSubpath()
            if record.mode == .spread, let fold = drawn.fold {
                path.move(to: onPhoto(fold.top))
                path.addLine(to: onPhoto(fold.bottom))
            }
        }
    }

    /// The pages, two columns each, side by side as in the book; one page starts at C1 too.
    private func pages(_ record: CaptureRecord, book: Book) -> some View {
        VStack(alignment: .leading, spacing: Space.base) {
            if record.pages.count == 1 { PrintedLabel("Page", lit: true) } else { PrintedLabel("Pages", lit: true) }
            HStack(alignment: .top, spacing: Columns.gutter) {
                ForEach(record.pages) { page in
                    VStack(alignment: .leading, spacing: Space.tight) {
                        ThumbnailImage(url: book.url(for: page.file), size: 600)
                            .frame(width: Columns.span(2), height: Columns.pageHeight(Columns.span(2)))
                            .face()
                            .onTapGesture(count: 2) { NSWorkspace.shared.open(book.url(for: page.file)) }
                            .help("Double-click to open")
                        Text(verbatim: "\(page.width) × \(page.height)")
                            .font(Typeface.caption(.regular))
                            .monospacedDigit()
                            .foregroundStyle(Palette.inkSecondary)
                    }
                    .columns(2)
                }
            }
        }
    }

    /// What the capture is: the full width of the four columns. The role in the book, a cover nobody marked included
    /// (`BookManifest.assumedCovers`), with a line saying why it was taken for one; whatever is chosen here is marked
    /// by hand, and stays.
    private func role(_ record: CaptureRecord) -> some View {
        let inBook = model.manifest?.role(of: record) ?? record.role
        let assumed = model.manifest?.roleIsAssumed(record.id) ?? false
        return VStack(alignment: .leading, spacing: Space.base) {
            PrintedLabel("Mark as", lit: true)
            Picker("Mark as", selection: Binding(get: { inBook }, set: { model.setRole($0, for: record.id) })) {
                Text("Page").tag(PageRole.page)
                Text("Front cover").tag(PageRole.frontCover)
                Text("Back cover").tag(PageRole.backCover)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .tint(Palette.light)
            .columns(Columns.inspector)
            if assumed {
                Group {
                    if inBook == .frontCover {
                        Text("Taken as the front cover: the first picture, of one page, before the open book. If it is not, mark what it is.")
                    } else {
                        Text("Taken as the back cover: the last picture, of one page, after the open book. If it is not, mark what it is.")
                    }
                }
                .font(Typeface.label())
                .foregroundStyle(Palette.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .columns(Columns.inspector)
            }
            CaptureNameField(record: record)
                .columns(Columns.inspector)
        }
    }

    /// The actions, on the columns: Retake (C1–C2) and Adjust Cut (C3–C4); Make Again (C1–C2); then one column
    /// each for earlier, later, Finder and remove.
    private func actions(_ record: CaptureRecord) -> some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            HStack(spacing: Columns.gutter) {
                Button {
                    model.replacingCaptureID = record.id
                } label: {
                    Label("Retake", systemImage: "camera.rotate").frame(maxWidth: .infinity)
                }
                .columns(2)
                .help("The next picture replaces this one")
                Button {
                    model.croppingCaptureID = record.id
                } label: {
                    Label("Adjust Cut…", systemImage: "crop").frame(maxWidth: .infinity)
                }
                .columns(2)
                .help("Move the corners and the fold by hand")
            }
            Menu {
                Button("Automatic") { model.reprocess(record.id, mode: .auto) }
                Button("Open book") { model.reprocess(record.id, mode: .spread) }
                Button("Single page") { model.reprocess(record.id, mode: .single) }
                Button("As is") { model.reprocess(record.id, mode: .raw) }
            } label: {
                Label("Make Again", systemImage: "arrow.triangle.2.circlepath")
            }
            .columns(2)
            HStack(spacing: Columns.gutter) {
                // The move arrows left the inspector, being redundant; moving earlier and later stays
                // in the context menu of the strip. Finder and remove keep C3 and C4.
                Color.clear.columns(2).frame(height: 1)
                Button { model.revealInFinder(record.id) } label: { Image(systemName: "folder").frame(maxWidth: .infinity) }
                    .columns(1)
                    .help("Show in Finder")
                Button(role: .destructive) { model.remove(record.id) } label: { Image(systemName: "trash").frame(maxWidth: .infinity) }
                    .columns(1)
                    .help("Remove from the book (the files are kept in the replaced folder)")
            }
        }
    }

    /// Where the capture came from, in captions.
    private func details(_ record: CaptureRecord) -> some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Text(verbatim: "\(modeTitle(record.mode)) · \(record.mode == .raw ? String(localized: "not flattened") : engineTitle(record.engine))")
            Text(verbatim: "\(record.originalWidth) × \(record.originalHeight)").monospacedDigit()
            Text(record.date.formatted(date: .abbreviated, time: .standard))
            if let notes = record.notes, !notes.isEmpty {
                ForEach(notes, id: \.self) { note in
                    Label(noteTitle(note), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.lightText)
                }
            }
        }
        .font(Typeface.label())
        .foregroundStyle(Palette.inkSecondary)
        .columns(Columns.inspector)
    }

    // MARK: Words

    private func roleTitle(_ role: PageRole) -> String {
        switch role {
        case .page: return String(localized: "Page")
        case .frontCover: return String(localized: "Front cover")
        case .backCover: return String(localized: "Back cover")
        }
    }

    private func modeTitle(_ mode: CaptureMode) -> String {
        switch mode {
        case .auto: return String(localized: "Automatic")
        case .spread: return String(localized: "Open book")
        case .single: return String(localized: "Single page")
        case .raw: return String(localized: "As is")
        }
    }

    private func engineTitle(_ engine: String) -> String {
        switch engine {
        case "uvdoc": return String(localized: "flattened (UVDoc)")
        case "vision": return String(localized: "straightened")
        case "crop": return String(localized: "cropped")
        default: return String(localized: "not flattened")
        }
    }

    private func noteTitle(_ note: String) -> String {
        switch note {
        case "page-not-found": return String(localized: "No book was found in the picture.")
        case "outline-not-found": return String(localized: "The outline of the page was not found; it was only cropped.")
        case "flattening-failed": return String(localized: "Flattening failed for a page.")
        default: return note
        }
    }
}

/// The name of a capture (the spine, a loose sheet), written by hand: on export to a folder, its files are named after
/// it instead of a page number. Saved when Return is pressed or the field is left.
struct CaptureNameField: View {
    @Environment(AppModel.self) private var model
    let record: CaptureRecord
    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        TextField("Name", text: $text, prompt: Text("Name for the export (optional: spine, loose sheet…)"))
            .textFieldStyle(.roundedBorder)
            .font(Typeface.body())
            .focused($editing)
            .onSubmit(save)
            .onChange(of: editing) { _, now in if !now { save() } }
            .onAppear { text = record.name ?? "" }
            .onChange(of: record.id) { _, _ in text = record.name ?? "" }
            .help("Optional. The name of this photograph's files when the scan is exported to a folder; without it, they are named after the scan's title and the page number")
    }

    private func save() {
        guard text.trimmingCharacters(in: .whitespacesAndNewlines) != (record.name ?? "") else { return }
        model.setName(text, for: record.id)
    }
}
