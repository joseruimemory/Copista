import AppKit
import CopistaKit
import SwiftUI

/// The cut, adjusted by hand on the untouched photograph: the paper and the fold of an open book, the four
/// corners of a sheet or a cover, or a plain rectangle. A magnifier follows the handle being dragged.
struct CropEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let record: CaptureRecord
    let photoURL: URL

    @State private var mode: CaptureMode
    @State private var paper: CGRect
    @State private var gutterX: Double
    @State private var quad: Quad
    @State private var image: NSImage?
    @State private var activePoint: CGPoint?

    init(record: CaptureRecord, photoURL: URL) {
        self.record = record
        self.photoURL = photoURL
        let w = Double(record.originalWidth), h = Double(record.originalHeight)
        let fallback = CGRect(x: w * 0.05, y: h * 0.05, width: w * 0.9, height: h * 0.9)
        let paper = record.layout?.paper ?? fallback
        _mode = State(initialValue: record.mode)
        _paper = State(initialValue: paper)
        _gutterX = State(initialValue: record.layout?.gutterX ?? paper.midX)
        _quad = State(initialValue: record.quad ?? Quad(rect: paper))
    }

    private var imageSize: CGSize { CGSize(width: record.originalWidth, height: record.originalHeight) }

    /// The editor is a sheet of twelve columns: the title (C1–C8) and the mode (C9–C12), the photograph on the
    /// glass across all twelve, the help (C1–C8), Detect Again (C1–C2), Cancel (C9–C10) and Apply (C11–C12).
    var body: some View {
        VStack(alignment: .leading, spacing: Space.gap) {
            HStack(spacing: Columns.gutter) {
                Text("Adjust the Cut")
                    .font(Typeface.title())
                    .foregroundStyle(Palette.ink)
                    .columns(8)
                Picker("Mode", selection: $mode) {
                    Text("Open book").tag(CaptureMode.spread)
                    Text("Single page").tag(CaptureMode.single)
                    Text("As is").tag(CaptureMode.raw)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .columns(4)
            }
            GeometryReader { geo in
                let fit = aspectFitRect(imageSize: imageSize, in: geo.size)
                ZStack(alignment: .topLeading) {
                    Palette.glassDeep
                    if let image {
                        Image(nsImage: image).resizable().interpolation(.high)
                            .frame(width: fit.width, height: fit.height)
                            .offset(x: fit.minX, y: fit.minY)
                    } else {
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    overlay(fit: fit)
                    handles(fit: fit)
                    if let point = activePoint, let image {
                        Loupe(image: image, fit: fit, imageSize: imageSize, point: point)
                            .padding(Space.gap)
                    }
                }
                .coordinateSpace(name: "editor")
            }
            .frame(width: Columns.span(12))
            // As tall as eight columns are wide (620): the photograph is 4:3 and keeps most of its size.
            .frame(minHeight: Columns.span(8))
            .clipShape(RoundedRectangle(cornerRadius: Corner.fine))
            Text(help)
                .font(Typeface.body())
                .foregroundStyle(Palette.inkSecondary)
                .columns(8)
            HStack(spacing: Columns.gutter) {
                Button {
                    model.reprocess(record.id, mode: mode)
                    dismiss()
                } label: { Text("Detect Again").frame(maxWidth: .infinity) }
                .columns(2)
                .help("Forget the hand-made cut and find the pages automatically")
                Color.clear.columns(6).frame(height: 0)
                Button(role: .cancel) { dismiss() } label: { Text("Cancel").frame(maxWidth: .infinity) }
                    .keyboardShortcut(.cancelAction)
                    .columns(2)
                Button {
                    model.reprocess(record.id, manual: geometry)
                    dismiss()
                } label: { Text("Apply").frame(maxWidth: .infinity) }
                .keyboardShortcut(.defaultAction)
                .columns(2)
            }
        }
        .padding(Columns.margin)
        .frame(width: Columns.panel(12))
        .background(Palette.panel)
        .columnGrid("Adjust the Cut")
        .task {
            image = await ThumbnailCache.shared.load(photoURL, size: 2600)
        }
    }

    private var help: LocalizedStringKey {
        switch mode {
        // The editor offers the three manual modes only; the automatic one is never its mode.
        case .spread, .auto: return "Drag the corners to the edges of the paper and the round handle to the fold between the pages."
        case .single: return "Drag each corner to a corner of the page; it is straightened from them."
        case .raw: return "Drag the corners to choose what to keep."
        }
    }

    private var geometry: ManualGeometry {
        switch mode {
        case .spread, .auto: return .spread(paper: paper.standardized, gutterX: gutterX)
        case .single: return .single(quad: quad)
        case .raw: return .raw(crop: paper.standardized)
        }
    }

    // MARK: Drawing

    private func toView(_ p: CGPoint, _ fit: CGRect) -> CGPoint {
        CGPoint(x: fit.minX + p.x / imageSize.width * fit.width, y: fit.minY + p.y / imageSize.height * fit.height)
    }

    private func toImage(_ p: CGPoint, _ fit: CGRect) -> CGPoint {
        CGPoint(x: min(imageSize.width, max(0, (p.x - fit.minX) / fit.width * imageSize.width)),
                y: min(imageSize.height, max(0, (p.y - fit.minY) / fit.height * imageSize.height)))
    }

    private func outline() -> [CGPoint] {
        switch mode {
        case .single:
            return [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
        case .spread, .raw, .auto:
            let r = paper.standardized
            return [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        }
    }

    private func overlay(fit: CGRect) -> some View {
        Canvas { context, size in
            let corners = outline().map { toView($0, fit) }
            var shape = Path()
            shape.addLines(corners)
            shape.closeSubpath()
            // darken what will be cut away
            var outside = Path(CGRect(origin: .zero, size: size))
            outside.addPath(shape)
            context.fill(outside, with: .color(Palette.glassDeep.opacity(Alpha.disabled)), style: FillStyle(eoFill: true))
            context.stroke(shape, with: .color(Palette.light), lineWidth: Stroke.mark)
            if mode == .spread {
                let r = paper.standardized
                var fold = Path()
                fold.move(to: toView(CGPoint(x: gutterX, y: r.minY), fit))
                fold.addLine(to: toView(CGPoint(x: gutterX, y: r.maxY), fit))
                context.stroke(fold, with: .color(Palette.light),
                               style: StrokeStyle(lineWidth: Stroke.mark, dash: [Space.base, Space.tight]))
            }
        }
        .allowsHitTesting(false)
    }

    // MARK: Handles

    @ViewBuilder
    private func handles(fit: CGRect) -> some View {
        switch mode {
        case .single:
            handle(at: quad.topLeft, fit: fit) { quad.topLeft = $0 }
            handle(at: quad.topRight, fit: fit) { quad.topRight = $0 }
            handle(at: quad.bottomRight, fit: fit) { quad.bottomRight = $0 }
            handle(at: quad.bottomLeft, fit: fit) { quad.bottomLeft = $0 }
        case .spread, .raw, .auto:
            let r = paper.standardized
            handle(at: CGPoint(x: r.minX, y: r.minY), fit: fit) { p in setRect(minX: p.x, minY: p.y) }
            handle(at: CGPoint(x: r.maxX, y: r.minY), fit: fit) { p in setRect(minY: p.y, maxX: p.x) }
            handle(at: CGPoint(x: r.maxX, y: r.maxY), fit: fit) { p in setRect(maxX: p.x, maxY: p.y) }
            handle(at: CGPoint(x: r.minX, y: r.maxY), fit: fit) { p in setRect(minX: p.x, maxY: p.y) }
            if mode == .spread {
                handle(at: CGPoint(x: gutterX, y: r.midY), fit: fit, round: true) { p in
                    gutterX = min(r.maxX - 10, max(r.minX + 10, p.x))
                }
            }
        }
    }

    private func setRect(minX: Double? = nil, minY: Double? = nil, maxX: Double? = nil, maxY: Double? = nil) {
        let r = paper.standardized
        let x0 = minX ?? r.minX, y0 = minY ?? r.minY, x1 = maxX ?? r.maxX, y1 = maxY ?? r.maxY
        paper = CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
        gutterX = min(paper.maxX - 10, max(paper.minX + 10, gutterX))
    }

    private func handle(at point: CGPoint, fit: CGRect, round: Bool = false,
                        move: @escaping (CGPoint) -> Void) -> some View {
        let v = toView(point, fit)
        return Handle(round: round)
        .contentShape(Rectangle().inset(by: -Space.base))
        .position(v)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("editor"))
                .onChanged { drag in
                    let p = toImage(drag.location, fit)
                    move(p)
                    activePoint = p
                }
                .onEnded { _ in activePoint = nil }
        )
    }
}

/// A magnified view of the photograph around a point, with a cross-hair.
private struct Loupe: View {
    let image: NSImage
    let fit: CGRect
    let imageSize: CGSize
    let point: CGPoint
    /// The magnifier is two columns and their gutter across, and magnifies five times.
    private let size: CGFloat = Columns.span(2)
    private let zoom: CGFloat = 5

    var body: some View {
        let scale = fit.width / imageSize.width * zoom
        ZStack {
            Image(nsImage: image).resizable().interpolation(.high)
                .frame(width: imageSize.width * scale, height: imageSize.height * scale)
                .offset(x: size / 2 - point.x * scale, y: size / 2 - point.y * scale)
                .frame(width: size, height: size, alignment: .topLeading)
                .clipped()
            Path { p in
                p.move(to: CGPoint(x: size / 2, y: 0)); p.addLine(to: CGPoint(x: size / 2, y: size))
                p.move(to: CGPoint(x: 0, y: size / 2)); p.addLine(to: CGPoint(x: size, y: size / 2))
            }
            .stroke(Palette.light, lineWidth: Stroke.line)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(Palette.glassInk, lineWidth: Stroke.mark))
        .overlayShadow()
        .allowsHitTesting(false)
    }
}
