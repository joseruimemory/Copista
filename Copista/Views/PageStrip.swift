import CopistaKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A photograph of the open scan dragged from the strip (declared in Info.plist). Only Copista's own views take it:
    /// the strip, to put it elsewhere in the scan, and the scans of the library, to move it there.
    static let copistaCapture = UTType(exportedAs: "com.duodsgn.copista.capture")
}

/// The pages of the book in reading order, on the panel under the live picture: one column per page (60 × 80),
/// numbered, with covers labelled. The strip has the same odd, centred columns as the live panel (`OddColumns`),
/// so that the pages line up with the picture.
///
/// A page is dragged by its photograph: the two pages of an open book go together. While it is held, the strip
/// opens a gap where it would go, the neighbours sliding apart, with an arrow of the light pointing down into it,
/// and its own place stays, dimmed. Near either end the strip scrolls by itself. It moves among the photographs of
/// its kind: the pages between the covers, a cover among the covers.
///
/// The drag is AppKit's own (`PageDragSourceView`, `StripDropView`, in CopistaKit, where the tests drive them): its
/// session always tells when it ends, dropped or not, and the pointer is read in the strip's content as AppKit scrolls
/// it. SwiftUI's `onDrag` has no end, and
/// the scroll offset it can be given (a GeometryReader in the content) stays at 0 while the strip scrolls, so a page
/// dropped on its own place, with the strip scrolled, went to the place under the pointer at the start of the book.
struct PageStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    /// The margins, a thumbnail, the gap to its number and the number.
    static let height = Columns.margin * 2 + Columns.thumbnail.height + Space.tight + Size.captionLine

    private struct Item: Identifiable {
        let id: String
        let captureID: String
        let role: PageRole
        let url: URL
        let label: String
        let warning: String?
    }

    private var items: [Item] {
        guard let manifest = model.manifest, let book = model.book else { return [] }
        var number = 0
        // By the role in the book: a cover nobody marked is labelled as one (`BookManifest.assumedCovers`).
        return manifest.orderedPages.map { entry in
            let label: String
            switch entry.role {
            case .frontCover: label = String(localized: "Cover")
            case .backCover: label = String(localized: "Back")
            case .page:
                number += 1
                label = "\(number)"
            }
            var warning: String?
            if entry.capture.notes?.contains("page-not-found") == true {
                warning = String(localized: "No book was found in the picture.")
            } else if let glare = entry.page.glare, glare > 0.02 {
                warning = String(localized: "Reflections on the page.")
            }
            return Item(id: entry.page.id, captureID: entry.capture.id, role: entry.role,
                        url: book.url(for: entry.page.file), label: label, warning: warning)
        }
    }

    /// The page at the leading edge of the strip, and the strip's width: for the arrows.
    @State private var leadingID: String?
    @State private var viewportWidth: CGFloat = 0

    var body: some View {
        let items = self.items
        let drag = model.drag
        let gap = model.manifest.flatMap { manifest in
            drag.flatMap { StripLayout.gapIndex(in: manifest, dragging: $0.captureID, slot: $0.slot) }
        }
        let gapWidth = StripLayout.strip.gapWidth(pages: drag?.pageCount ?? 1)
        // The whole width, 20 off each side panel, like the glass and the controls above: the pages start at the left
        // and run to the right, no longer centred on odd columns.
        Group {
            ScrollViewReader { _ in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: Columns.gutter) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            PageThumb(url: item.url, label: item.label, warning: item.warning,
                                      selected: model.selectedCaptureID == item.captureID,
                                      replacing: model.replacingCaptureID == item.captureID,
                                      moving: drag?.captureID == item.captureID || model.isMovingOut(item.captureID))
                                .overlay {
                                    PageDragSource(captureID: item.captureID,
                                                   preview: { Self.preview(items.filter { $0.captureID == item.captureID }.map(\.url)) },
                                                   tap: { model.selectedCaptureID = item.captureID },
                                                   begin: { model.beginDrag(item.captureID) },
                                                   end: { model.endDrag() })
                                }
                                .contextMenu { contextMenu(for: item.captureID) }
                                // The gap the dragged photograph would fill: before this page, or after the last one.
                                .overlay(alignment: .topLeading) {
                                    if gap == index { GapMark(pages: drag?.pageCount ?? 1).offset(x: -gapWidth) }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if gap == items.count && index == items.count - 1 {
                                        GapMark(pages: drag?.pageCount ?? 1).offset(x: gapWidth)
                                    }
                                }
                                // The pages after the gap are moved along, not made wider: the lazy stack keeps the size
                                // a page had when it went out of view, and a page widened by the gap, scrolled out while
                                // the strip moves by itself, would keep every page after it a gap to the right once the
                                // gap has closed, out of step with where the drop puts them.
                                .offset(x: gap.map { index >= $0 ? gapWidth : 0 } ?? 0)
                                .id(item.id)
                        }
                        if model.pendingProcessing > 0 {
                            VStack(spacing: Space.tight) {
                                ProgressView()
                                    .controlSize(.small)
                                    .frame(width: Columns.thumbnail.width, height: Columns.thumbnail.height)
                                    .face()
                                Text("Processing…")
                                    .font(Typeface.caption(.regular))
                                    .foregroundStyle(Palette.inkSecondary)
                                    .fixedSize()
                                    .frame(width: Columns.thumbnail.width, alignment: .leading)
                            }
                            .offset(x: gap == nil ? 0 : gapWidth)
                        }
                    }
                    .scrollTargetLayout()
                    // Room for the pages moved along by the gap, at the end of the strip.
                    .padding(.trailing, gap == nil ? 0 : gapWidth)
                    .padding(Columns.margin)
                    // The neighbours slide apart, and close again, in a short animation.
                    .animation(.easeOut(duration: 0.18), value: gap)
                    // As wide as the strip at least, so that a page can be dropped after the last one.
                    .frame(minWidth: viewportWidth, alignment: .leading)
                    .background {
                        StripDropTarget(viewportWidth: viewportWidth,
                                        over: { x in
                                            model.dragOverStrip(at: x)
                                            return model.drag?.slot != nil
                                        },
                                        left: { model.dragLeftStrip() },
                                        drop: { withAnimation(.easeOut(duration: 0.2)) { model.dropOnStrip(undoManager: undoManager) } },
                                        edge: { direction, visible in
                                            scrollByItself(direction, visible: visible, items: items, gap: gap,
                                                           gapWidth: gapWidth)
                                        })
                    }
                }
                .scrollIndicators(.never)
                .scrollPosition(id: $leadingID, anchor: .leading)
                .background(GeometryReader { g in
                    Color.clear
                        .onAppear { viewportWidth = g.size.width }
                        .onChange(of: g.size.width) { _, w in viewportWidth = w }
                })
                .onChange(of: items.count) {
                    // Show the newest pages: the scroll position drives the scrolling, so the arrows know where the strip is.
                    if !items.isEmpty { withAnimation { leadingID = items[max(0, items.count - visibleCount)].id } }
                }
                // Arrows at the ends of the strip, only on a side where pages are hidden. Each click moves a stripful
                // of pages. The round icon button of the My Bright Shadow design system: 28 across, the face, a
                // chevron of 12.
                // Both arrows show whenever the strip holds more pages than it shows; the one with nothing more on its
                // side is dimmed and does nothing.
                .overlay(alignment: .topLeading) {
                    if items.count > visibleCount {
                        stripArrow("chevron.left", help: "Earlier pages", enabled: firstVisible(items) > 0) {
                            let target = max(0, firstVisible(items) - visibleCount)
                            withAnimation { leadingID = items[target].id }
                        }
                        .padding(.leading, Columns.margin - Size.target / 2)
                        .padding(.top, Columns.margin + Columns.thumbnail.height / 2 - Size.target / 2)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if items.count > visibleCount {
                        stripArrow("chevron.right", help: "Later pages",
                                   enabled: firstVisible(items) + visibleCount < items.count) {
                            let target = min(items.count - 1, firstVisible(items) + visibleCount)
                            withAnimation { leadingID = items[target].id }
                        }
                        .padding(.trailing, Columns.margin - Size.target / 2)
                        .padding(.top, Columns.margin + Columns.thumbnail.height / 2 - Size.target / 2)
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if items.isEmpty && model.pendingProcessing == 0 && model.book != nil {
                    Text("The pages you photograph appear here.")
                        .font(Typeface.body())
                        .foregroundStyle(Palette.inkSecondary)
                        .padding(Columns.margin)
                }
            }
        }
        .columnGrid("Pages")
        .background(Palette.panel)
        .overlay(alignment: .top) { Hairline() }
    }

    // MARK: Dragging

    /// What follows the pointer: the photograph's pages as they are in the strip (both pages of an open book).
    @MainActor private static func preview(_ urls: [URL]) -> NSImage? {
        let renderer = ImageRenderer(content: DragPreview(urls: urls))
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        return renderer.nsImage
    }

    /// With a page held near an end of the strip (`StripDropView`): one page further that way, if there is one.
    /// `visible` is the part of the content in view, as AppKit has it.
    private func scrollByItself(_ direction: Int, visible: ClosedRange<CGFloat>, items: [Item], gap: Int?,
                                gapWidth: CGFloat) {
        guard let target = StripLayout.strip.scrollTarget(direction, visible: visible, count: items.count, gap: gap,
                                                          gapWidth: gapWidth) else { return }
        // Through the scroll position, as the arrows: scrolled by the proxy, the strip goes back to the scroll
        // position when the drag ends, far from where the page was dropped.
        withAnimation(.linear(duration: 0.15)) { leadingID = items[target].id }
    }

    /// The first page in view, and how many columns the strip shows.
    private func firstVisible(_ items: [Item]) -> Int { leadingID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0 }
    private var visibleCount: Int { max(1, Int((viewportWidth - Columns.margin * 2 + Columns.gutter) / Columns.step)) }

    private func stripArrow(_ symbol: String, help: LocalizedStringKey, enabled: Bool,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: Size.target, height: Size.target)
                .background(Circle().fill(Palette.face))
                .overlay(Circle().stroke(Palette.ink.opacity(Alpha.trace), lineWidth: Stroke.hairline))
                .plateShadow()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : Alpha.disabled)
        .help(help)
        .accessibilityLabel(Text(help))
    }

    @ViewBuilder
    private func contextMenu(for captureID: String) -> some View {
        Button("Retake") { model.replacingCaptureID = captureID; model.selectedCaptureID = captureID }
        Button("Adjust Cut…") { model.selectedCaptureID = captureID; model.croppingCaptureID = captureID }
        Menu("Make Again As") {
            Button("Automatic") { model.reprocess(captureID, mode: .auto) }
            Button("Open book") { model.reprocess(captureID, mode: .spread) }
            Button("Single page") { model.reprocess(captureID, mode: .single) }
            Button("As is") { model.reprocess(captureID, mode: .raw) }
        }
        Menu("Mark As") {
            Button("Page") { model.setRole(.page, for: captureID) }
            Button("Front cover") { model.setRole(.frontCover, for: captureID) }
            Button("Back cover") { model.setRole(.backCover, for: captureID) }
        }
        // For whoever does not drag: one place left or right among the photographs of its kind, and to another scan.
        // Neither while it is on its way to another scan (dimmed in the strip until it has arrived).
        let place = model.runPlace(of: captureID), leaving = model.isMovingOut(captureID)
        Button("Move Left") { model.nudge(captureID, by: -1, undoManager: undoManager) }
            .disabled((place?.position ?? 0) == 0 || leaving)
        Button("Move Right") { model.nudge(captureID, by: 1, undoManager: undoManager) }
            .disabled(place.map { $0.position + 1 >= $0.count } ?? true || leaving)
        let others = model.books.filter { $0.folder.standardizedFileURL != model.book?.folder.standardizedFileURL }
        Menu("Move to Another Scan") {
            ForEach(others) { summary in
                Button(summary.title) { model.transfer(captureID, toBookAt: summary.folder, undoManager: undoManager) }
            }
        }
        .disabled(others.isEmpty || model.isMovingOut(captureID))
        Divider()
        Button("Show in Finder") { model.revealInFinder(captureID) }
        Button("Remove", role: .destructive) { model.remove(captureID) }
    }
}

extension StripLayout {
    /// The strip as it is drawn: the pages on the columns of the design system (margin 20, columns of 60, gutters of 20).
    static let strip = StripLayout(margin: Columns.margin, column: Columns.column, gutter: Columns.gutter)
}

/// The open place a dragged photograph would fill: a frame of the light, dashed, with an arrow pointing down into it.
private struct GapMark: View {
    let pages: Int

    var body: some View {
        RoundedRectangle(cornerRadius: Corner.fine)
            .fill(Palette.light.opacity(Alpha.faint))
            .overlay {
                RoundedRectangle(cornerRadius: Corner.fine)
                    .strokeBorder(Palette.light, style: StrokeStyle(lineWidth: Stroke.mark, dash: [Space.tight, Space.tight]))
            }
            .overlay {
                Image(systemName: "arrow.down")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Palette.light)
            }
            .frame(width: Columns.span(pages), height: Columns.thumbnail.height)
            .transition(.opacity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - The drag, in AppKit (`PageDragSourceView`, `PageDragSession` and `StripDropView`, in CopistaKit)

/// Lays a `PageDragSourceView` over a page of the strip.
private struct PageDragSource: NSViewRepresentable {
    let captureID: String
    let preview: () -> NSImage?
    let tap: () -> Void
    let begin: () -> Void
    let end: () -> Void

    func makeNSView(context: Context) -> PageDragSourceView { PageDragSourceView() }

    func updateNSView(_ view: PageDragSourceView, context: Context) {
        view.captureID = captureID
        view.preview = preview
        view.tap = tap
        view.begin = begin
        view.end = end
    }
}

/// Lays a `StripDropView` behind the strip's pages.
private struct StripDropTarget: NSViewRepresentable {
    let viewportWidth: CGFloat
    let over: (CGFloat) -> Bool
    let left: () -> Void
    let drop: () -> Bool
    let edge: (Int, ClosedRange<CGFloat>) -> Void

    func makeNSView(context: Context) -> StripDropView { StripDropView() }

    func updateNSView(_ view: StripDropView, context: Context) {
        view.layout = .strip
        view.viewportWidth = viewportWidth
        view.over = over
        view.left = left
        view.drop = drop
        view.edge = edge
    }
}

/// What follows the pointer: the photograph's pages as they are in the strip (both pages of an open book).
private struct DragPreview: View {
    let urls: [URL]

    var body: some View {
        HStack(spacing: Space.tight) {
            ForEach(urls, id: \.self) { url in
                Group {
                    if let image = ThumbnailCache.shared.cached(url, size: 260) {
                        Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    } else {
                        Rectangle().fill(Palette.face)
                    }
                }
                .frame(width: Columns.thumbnail.width, height: Columns.thumbnail.height)
                .face()
            }
        }
        .padding(Space.tight)
    }
}

/// One page of the strip: its frame on the panel, the selection in the light (dashed while it is being retaken, or
/// moved by the pointer, when it is also dimmed: it is still there, until it is dropped), and its number under it.
struct PageThumb: View {
    let url: URL
    let label: String
    let warning: String?
    let selected: Bool
    let replacing: Bool
    var moving = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            ThumbnailImage(url: url, size: 260)
                .frame(width: Columns.thumbnail.width, height: Columns.thumbnail.height)
                .face()
                .opacity(moving ? Alpha.disabled : 1)
                .overlay(alignment: .topTrailing) {
                    if let warning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.lightText)
                            .padding(Space.hair)
                            .help(warning)
                    }
                }
                .overlay {
                    if replacing || selected || moving {
                        RoundedRectangle(cornerRadius: Corner.fine)
                            .strokeBorder(Palette.light, style: StrokeStyle(lineWidth: Stroke.mark,
                                                                              dash: replacing || moving ? [Space.tight, Space.tight] : []))
                    }
                }
                .paperShadow()
            Text(label)
                .font(Typeface.caption(selected ? .semibold : .regular))
                .monospacedDigit()
                .foregroundStyle(selected ? Palette.ink : Palette.inkSecondary)
                .lineLimit(1)
                .frame(width: Columns.thumbnail.width, height: Size.captionLine, alignment: .leading)
        }
        .contentShape(Rectangle())
    }
}
