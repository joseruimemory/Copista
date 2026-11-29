import SwiftUI

/// Type by role, as in the My Bright Shadow design system, aligned with the macOS guidelines: body 13, nothing
/// below 10.
/// Views ask for a role, never for a size.
enum Typeface {
    /// The title of an empty window ("Copista"): serif, like the hero titles of My Bright Shadow.
    static let hero = Font.system(size: 30, weight: .bold, design: .serif)

    /// The title of a panel or a sheet ("Page", "New Book").
    static func title(_ weight: Font.Weight = .medium) -> Font { .system(size: 15, weight: weight) }

    /// Running text: book titles, explanations, control labels.
    static func body(_ weight: Font.Weight = .regular) -> Font { .system(size: 13, weight: weight) }

    /// Metadata that is read: dates, counts, notes.
    static func label(_ weight: Font.Weight = .regular) -> Font { .system(size: 11, weight: weight) }

    /// Technical values: picture sizes, capture ids, frame rates.
    static func labelMono(_ weight: Font.Weight = .regular) -> Font {
        .system(size: 11, weight: weight, design: .monospaced)
    }

    /// Printed labels ("PHOTOGRAPH", "BOOKS"), page numbers under thumbnails, the column grid: the 10-pt minimum.
    static func caption(_ weight: Font.Weight = .semibold) -> Font {
        .system(size: 10, weight: weight, design: .monospaced)
    }

    /// The letter-spacing of printed labels.
    static let printedKerning: CGFloat = 1.2
}

/// A printed label: the function written on the panel, always there, dim at rest and lit when it has a state
/// ("PHOTOGRAPH", "PAGES"). Upper case, monospaced, spaced out.
struct PrintedLabel: View {
    let text: LocalizedStringKey
    var lit = false
    var onGlass = false

    init(_ text: LocalizedStringKey, lit: Bool = false, onGlass: Bool = false) {
        self.text = text
        self.lit = lit
        self.onGlass = onGlass
    }

    var body: some View {
        Text(text)
            .textCase(.uppercase)
            .font(Typeface.caption())
            .kerning(Typeface.printedKerning)
            .foregroundStyle(color)
            .lineLimit(1)
    }

    private var color: Color {
        if onGlass { return lit ? Palette.light : Palette.glassLabel }
        return lit ? Palette.ink : Palette.inkMuted
    }
}

extension View {
    /// The header row of a panel (the printed label of the library, the live status row, the inspector's title): its
    /// last text baseline sits on the bottom of its 20-point row, so on the grid line 40 from the top of every panel,
    /// and the three panels' headers share one baseline whatever their type.
    func headerRow(_ alignment: HorizontalAlignment = .leading) -> some View {
        self
            .alignmentGuide(.bottom) { $0[.lastTextBaseline] }
            .frame(height: Size.statusRow, alignment: Alignment(horizontal: alignment, vertical: .bottom))
    }
}
