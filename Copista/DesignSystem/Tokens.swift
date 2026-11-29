import SwiftUI

// The measures of Copista's design system, with the values of the My Bright Shadow design system. Outside
// `DesignSystem/`, views ask for a space, a corner, a transparency or a line by these names, never by a number;
// a number that is not here is an exception and says why in a comment.

/// Space: a grid of 4, with 2 for the hairline gap and 6 for tight groups. Points on any screen.
enum Space {
    /// 2: between lines of the same piece.
    static let hair: CGFloat = 2
    /// 4: a label and its value, an icon and its text.
    static let tight: CGFloat = 4
    /// 6: tight groups (the lines of a caption block).
    static let close: CGFloat = 6
    /// 8: the base step, between sibling pieces.
    static let base: CGFloat = 8
    /// 12: between groups.
    static let gap: CGFloat = 12
    /// 16: between blocks of a column.
    static let block: CGFloat = 16
    /// 20: the margin of a panel, and the gutter between its columns (see `Columns`).
    static let margin: CGFloat = 20
    /// 24: the margin of lists and sheets.
    static let wide: CGFloat = 24
}

/// Corners: three. Braun devices are almost square; round is for what is already a circle.
enum Corner {
    /// 4: fields, labels, the well of the live picture, page frames.
    static let fine: CGFloat = 4
    /// 8: cards, the photograph in the inspector.
    static let medium: CGFloat = 8
    /// 16: a large picture on its own.
    static let large: CGFloat = 16
}

/// Transparency: seven steps. Any transparency is one of these.
enum Alpha {
    /// 0.06: a trace (veils, the margin band of the column grid).
    static let trace: Double = 0.06
    /// 0.15: a tinted background.
    static let faint: Double = 0.15
    /// 0.3: strongly dimmed (guide lines).
    static let soft: Double = 0.3
    /// 0.45: switched off or waiting.
    static let disabled: Double = 0.45
    /// 0.6: half: glows and overlays.
    static let half: Double = 0.6
    /// 0.75: nearly lit.
    static let strong: Double = 0.75
    /// 0.9: nearly opaque.
    static let almost: Double = 0.9
}

/// Lines.
enum Stroke {
    /// 0.5: the hairline: dividers between panels, the edge of a face.
    static let hairline: CGFloat = 0.5
    /// 1: an outline.
    static let line: CGFloat = 1
    /// 2: a mark: the selected page, the cut drawn on a photograph.
    static let mark: CGFloat = 2
}

/// Fixed sizes of pieces, in points.
enum Size {
    /// The smallest target for an icon that is clicked.
    static let target: CGFloat = 28
    /// The shutter: a circle exactly one column wide, 60.
    static let shutter: CGFloat = Columns.column
    /// The small light above the shutter that says it is ready (6).
    static let readyLight: CGFloat = 6
    /// The height of a row of printed labels and status text.
    static let statusRow: CGFloat = 20
    /// A handle dragged over a picture (the corners and the fold of the cut).
    static let handle: CGFloat = 16
    /// The symbol of an empty place ("the camera is off", "select a page").
    static let emptySymbol: CGFloat = 40
    /// The line of a 10-pt caption, under a thumbnail.
    static let captionLine: CGFloat = 12
    /// The height of a key of the control bar (`LightKeyToggleStyle`), and of a one-line field.
    static let key: CGFloat = 26
    /// The light of a key.
    static let keyLight: CGFloat = 5
}

/// The plate of the live instrument. Its edge sits inside the panel's margin band, so that what is on it stays on the
/// columns: an inset of 8 from the panel's edge, then 12 inside the plate, 20 in all, which is the margin.
enum Plate {
    static let inset: CGFloat = Space.base
    static let padding: CGFloat = Columns.margin - Space.base
    static let corner: CGFloat = Corner.medium
}

extension View {
    /// The soft shadow of a plate standing on the panel (My Bright Shadow's: black at 8 %, a small blur, 1 down).
    func plateShadow() -> some View {
        shadow(color: .black.opacity(0.08), radius: 2, x: 0, y: 1)
    }

    /// Paper lying on the panel: thumbnails and cards. (The shadows keep My Bright Shadow's own values.)
    func paperShadow() -> some View {
        shadow(color: .black.opacity(0.08), radius: 2, x: 0, y: 1)
    }

    /// The low relief of a key; it sinks when the key is down.
    func keyShadow(pressed: Bool = false) -> some View {
        shadow(color: .black.opacity(pressed ? 0.1 : 0.18), radius: pressed ? 0.5 : 1.5, x: 0, y: pressed ? 0.5 : 1.5)
    }

    /// A piece floating over a picture: the magnifier of the crop editor.
    func overlayShadow() -> some View {
        shadow(color: .black.opacity(Alpha.half), radius: 10, y: 4)
    }

    /// A face on the panel: the lighter surface of a frame or a field, edged with the ring.
    func face(corner: CGFloat = Corner.fine) -> some View {
        background(
            RoundedRectangle(cornerRadius: corner)
                .fill(Palette.face)
                .overlay(RoundedRectangle(cornerRadius: corner).strokeBorder(Palette.ring, lineWidth: Stroke.hairline))
        )
    }
}

/// The hairline between two panels: 0.5 pt of the ring colour.
struct Hairline: View {
    enum Axis { case horizontal, vertical }
    var axis: Axis = .horizontal
    var color: Color = Palette.ring

    var body: some View {
        Rectangle()
            .fill(color)
            .frame(width: axis == .vertical ? Stroke.hairline : nil, height: axis == .horizontal ? Stroke.hairline : nil)
    }
}
