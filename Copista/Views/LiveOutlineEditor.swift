import CopistaKit
import SwiftUI

/// Handles over the live picture to move the fixed outline: the four corners of the paper and, for an open book,
/// the fold. The outline is kept in fractions of the picture, so it follows the window's size.
struct LiveOutlineEditor: View {
    let frameSize: CGSize
    let mode: CaptureMode
    @Binding var layout: PageLayout

    var body: some View {
        GeometryReader { geo in
            let fit = aspectFitRect(imageSize: frameSize, in: geo.size)
            let p = layout.paper
            ZStack(alignment: .topLeading) {
                Color.clear
                handle(CGPoint(x: p.minX, y: p.minY), fit) { set(minX: $0.x, minY: $0.y) }
                handle(CGPoint(x: p.maxX, y: p.minY), fit) { set(minY: $0.y, maxX: $0.x) }
                handle(CGPoint(x: p.maxX, y: p.maxY), fit) { set(maxX: $0.x, maxY: $0.y) }
                handle(CGPoint(x: p.minX, y: p.maxY), fit) { set(minX: $0.x, maxY: $0.y) }
                if mode == .spread {
                    handle(CGPoint(x: layout.gutterX ?? p.midX, y: p.midY), fit, round: true) { point in
                        layout.gutterX = min(p.maxX - 0.01, max(p.minX + 0.01, point.x))
                    }
                }
            }
            .coordinateSpace(name: "live")
        }
    }

    private func set(minX: Double? = nil, minY: Double? = nil, maxX: Double? = nil, maxY: Double? = nil) {
        let r = layout.paper
        let x0 = minX ?? r.minX, y0 = minY ?? r.minY, x1 = maxX ?? r.maxX, y1 = maxY ?? r.maxY
        let paper = CGRect(x: min(x0, x1), y: min(y0, y1), width: max(0.02, abs(x1 - x0)), height: max(0.02, abs(y1 - y0)))
        layout.paper = paper
        if let g = layout.gutterX { layout.gutterX = min(paper.maxX - 0.01, max(paper.minX + 0.01, g)) }
    }

    private func handle(_ point: CGPoint, _ fit: CGRect, round: Bool = false,
                        move: @escaping (CGPoint) -> Void) -> some View {
        let v = CGPoint(x: fit.minX + point.x * fit.width, y: fit.minY + point.y * fit.height)
        return Handle(round: round)
        .contentShape(Rectangle().inset(by: -Space.base))
        .position(v)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named("live"))
                .onChanged { drag in
                    let x = min(1, max(0, (drag.location.x - fit.minX) / fit.width))
                    let y = min(1, max(0, (drag.location.y - fit.minY) / fit.height))
                    move(CGPoint(x: x, y: y))
                }
        )
        .help(round ? "Drag to the fold between the pages" : "Drag to a corner of the paper")
    }
}

/// A handle over a picture: a square for a corner, a circle for the fold. The light with a face-coloured edge, so
/// that it shows on paper and on the black mat alike.
struct Handle: View {
    var round = false

    var body: some View {
        Group {
            if round {
                Circle().fill(Palette.light)
                    .overlay(Circle().stroke(Palette.glassInk, lineWidth: Stroke.mark))
            } else {
                RoundedRectangle(cornerRadius: Corner.fine).fill(Palette.glassInk)
                    .overlay(RoundedRectangle(cornerRadius: Corner.fine).stroke(Palette.light, lineWidth: Stroke.mark))
            }
        }
        .frame(width: Size.handle, height: Size.handle)
    }
}
