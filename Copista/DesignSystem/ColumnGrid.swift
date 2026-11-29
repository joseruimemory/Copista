import SwiftUI

/// The drawing grid over a panel, for designing and for agreeing on places by eye ("that goes on C5"): the columns
/// of the Ghost World with the fine grid of My Bright Shadow under them.
///
/// - The **columns** (`Columns`): a tinted band per column, its left edge stronger than its right, and at the top,
///   in the margin, «C1 — 80», «C2 — 160»...: the column and the distance from the start of the panel to its end.
/// - The **margins**, 20 on every side, tinted, with the distance from the top every 40 on the left, as on a ruler.
/// - The **fine grid** of 4 (`Space`), with a stronger line every 20, inside the margins.
/// - At the bottom, the panel's name and its real size.
///
/// It is drawn in the pencil blue (`Palette.pencil`), which nothing else in the app uses, and clicks go through
/// it. It is switched on and off in the Dev menu (⌃⌘G) and, for now, from the toolbar; the state is kept in the
/// user defaults, so that the menu's title is right and the grid is as it was when the app opens again.
struct ColumnGrid: View {
    /// The user-defaults key the menu, the toolbar and every panel read.
    static let defaultsKey = "columnGridVisible"

    let name: String
    @AppStorage(ColumnGrid.defaultsKey, store: CopistaDefaults.store) private var visible = false

    var body: some View {
        if visible {
            Canvas { context, size in Self.draw(name, in: &context, size: size) }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private static func draw(_ name: String, in context: inout GraphicsContext, size: CGSize) {
        let width = size.width, height = size.height
        let margin = Columns.margin
        let pencil = Palette.pencil
        guard width > margin * 2, height > margin * 2 else { return }
        let inside = CGRect(x: margin, y: margin, width: width - margin * 2, height: height - margin * 2)

        // The margins, tinted on the four sides.
        var bands = Path()
        bands.addRect(CGRect(x: 0, y: 0, width: width, height: margin))
        bands.addRect(CGRect(x: 0, y: height - margin, width: width, height: margin))
        bands.addRect(CGRect(x: 0, y: margin, width: margin, height: height - margin * 2))
        bands.addRect(CGRect(x: width - margin, y: margin, width: margin, height: height - margin * 2))
        context.fill(bands, with: .color(pencil.opacity(Alpha.trace)))

        // The fine grid of 4 inside the margins, with a stronger line every 20 and a tick in the left margin.
        let fineStep = Space.tight
        let strongEvery = Int(Space.margin / fineStep)
        var fine = Path(), strong = Path(), ticks = Path()
        for i in 1...Int(height / fineStep) {
            let y = CGFloat(i) * fineStep
            guard y > inside.minY, y < inside.maxY else { continue }
            if i % strongEvery == 0 {
                strong.move(to: CGPoint(x: inside.minX, y: y)); strong.addLine(to: CGPoint(x: inside.maxX, y: y))
                ticks.move(to: CGPoint(x: margin - fineStep, y: y)); ticks.addLine(to: CGPoint(x: margin, y: y))
            } else {
                fine.move(to: CGPoint(x: inside.minX, y: y)); fine.addLine(to: CGPoint(x: inside.maxX, y: y))
            }
        }
        for i in 1...Int(width / fineStep) {
            let x = CGFloat(i) * fineStep
            guard x > inside.minX, x < inside.maxX else { continue }
            if i % strongEvery != 0 {
                fine.move(to: CGPoint(x: x, y: inside.minY)); fine.addLine(to: CGPoint(x: x, y: inside.maxY))
            }
        }
        context.stroke(fine, with: .color(pencil.opacity(Alpha.trace)), lineWidth: Stroke.hairline)
        context.stroke(strong, with: .color(pencil.opacity(Alpha.faint)), lineWidth: Stroke.hairline)
        context.stroke(ticks, with: .color(pencil.opacity(Alpha.half)), lineWidth: Stroke.hairline)

        // The columns: as many whole ones as fit between the margins.
        let count = Columns.count(in: width)
        var leftEdges = Path(), rightEdges = Path()
        for index in 0..<count {
            let x = Columns.start(index + 1)
            let band = CGRect(x: x, y: 0, width: Columns.column, height: height)
            context.fill(Path(band), with: .color(pencil.opacity(Alpha.trace)))
            leftEdges.move(to: CGPoint(x: x, y: 0)); leftEdges.addLine(to: CGPoint(x: x, y: height))
            rightEdges.move(to: CGPoint(x: band.maxX, y: 0)); rightEdges.addLine(to: CGPoint(x: band.maxX, y: height))
            let label = Text(verbatim: "C\(index + 1) — \(Int(band.maxX))")
                .font(Typeface.caption(.medium))
                .foregroundStyle(pencil)
            context.draw(label, at: CGPoint(x: x + Stroke.line, y: Space.tight), anchor: .topLeading)
        }
        context.stroke(leftEdges, with: .color(pencil.opacity(Alpha.half)), lineWidth: Stroke.hairline)
        context.stroke(rightEdges, with: .color(pencil.opacity(Alpha.soft)), lineWidth: Stroke.hairline)

        // The edge of the content: the margins on the four sides.
        context.stroke(Path(inside), with: .color(pencil.opacity(Alpha.half)), lineWidth: Stroke.line)

        // The distance from the top every 40, in the left margin, above its line.
        let numberEvery = Space.margin * 2
        var y = numberEvery
        while y < height - margin {
            let number = Text(verbatim: String(Int(y))).font(Typeface.caption(.regular)).foregroundStyle(pencil)
            context.draw(number, at: CGPoint(x: margin - Space.hair, y: y - Space.hair), anchor: .bottomTrailing)
            y += numberEvery
        }

        // The name and the real size of the panel, in the bottom margin.
        let caption = Text(verbatim: "\(name.uppercased()) · \(Int(width.rounded())) × \(Int(height.rounded()))")
            .font(Typeface.caption())
            .kerning(Typeface.printedKerning)
            .foregroundStyle(pencil)
        context.draw(caption, at: CGPoint(x: width / 2, y: height - margin / 2), anchor: .center)
    }
}

extension View {
    /// Puts the column grid over this panel, with its name at the bottom ("LIVE"). It shows only while the grid
    /// is switched on in the Dev menu.
    func columnGrid(_ name: String) -> some View {
        overlay { ColumnGrid(name: name) }
    }
}
