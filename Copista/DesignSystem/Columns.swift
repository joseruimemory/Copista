import SwiftUI

/// The column system, after the Ghost World design system's: every panel has a margin of 20 at its start and at its
/// end, and between them columns of 60 separated by gutters of 20.
///
/// Elements sit on the columns. A left edge starts on a column, and a control is as wide as whole columns plus
/// the gutters between them: 60, 140, 220, 300... The vertical measures follow the grid of 4 of `Space`, with the
/// strong lines every 20.
///
/// Copista's panels:
///
/// | Panel | Columns | Width |
/// |---|---|---|
/// | Library (the sidebar) | 3 | 260 |
/// | Live (the picture, with its status above and its control bar below) | odd, 9 or more, centred | 740 or more |
/// | Pages (the strip under the live picture) | the same as Live | the same as Live |
/// | Inspector | 4 | 340 |
///
/// The live panel and the strip under it take the largest **odd** number of columns that fits, centred, and the
/// rest of the width is split equally on both sides (`OddColumns`). With an odd number one column sits exactly in
/// the middle, under the centre of the picture: the shutter's, which is exactly one column wide.
///
/// The Dev menu draws them (`ColumnGrid`), labelled at the top «C1 — 80», «C2 — 160»..., each number the
/// distance from the start of the panel to the end of that column.
enum Columns {
    /// The width of one column.
    static let column: CGFloat = 60
    /// The space between two columns.
    static let gutter: CGFloat = Space.margin
    /// The space at the start and at the end of a panel.
    static let margin: CGFloat = Space.margin
    /// From the start of one column to the start of the next.
    static let step: CGFloat = column + gutter

    /// The width of `count` columns and the gutters between them: 60, 140, 220, 300, 380...
    static func span(_ count: Int) -> CGFloat {
        CGFloat(count) * column + CGFloat(max(count - 1, 0)) * gutter
    }

    /// Where column `number` (counted from 1) starts, from the start of its panel: 20, 100, 180...
    static func start(_ number: Int) -> CGFloat {
        margin + CGFloat(number - 1) * step
    }

    /// The width of a panel that holds `count` columns between its margins.
    static func panel(_ count: Int) -> CGFloat {
        span(count) + margin * 2
    }

    /// How many whole columns fit between the margins of a panel this wide.
    static func count(in width: CGFloat) -> Int {
        max(0, Int(((width - margin * 2 + gutter) / step).rounded(.down)))
    }

    /// The largest odd number of whole columns that fits a panel this wide (at least 1).
    static func oddCount(in width: CGFloat) -> Int {
        let whole = count(in: width)
        return whole % 2 == 1 ? whole : max(1, whole - 1)
    }

    // MARK: Copista's panels

    /// The library: 3 columns, 260.
    static let library = 3
    /// The inspector: 4 columns, 340.
    static let inspector = 4
    /// The live picture with the window at its smallest, the DIN sheet: what the sheet leaves between the library
    /// and the inspector, in an odd number of columns (5 at 4 points per millimetre). The status row and the control
    /// bar fit any odd number from 5 up.
    static var liveMinimum: Int {
        oddCount(in: Sheet.window.width - panel(library) - panel(inspector) - Plate.padding * 2)
    }
    /// The height of a page frame this wide: 3:4, the shape of most book pages (60 × 80, 140 × 187).
    static func pageHeight(_ width: CGFloat) -> CGFloat { (width * 4 / 3).rounded() }

    /// The page thumbnails of the strip: one column wide, 60 × 80.
    static let thumbnail = CGSize(width: column, height: pageHeight(column))
}

extension View {
    /// Gives a control the width of `count` columns and their gutters, aligned as given.
    func columns(_ count: Int, alignment: Alignment = .leading) -> some View {
        frame(width: Columns.span(count), alignment: alignment)
    }
}

/// A panel laid out on the largest odd number of columns that fits the space it is given, centred: its content
/// (which keeps its own margins of 20) is exactly `Columns.panel(count)` wide, the column grid is drawn over that,
/// and the rest of the width is split equally on both sides. `content` is told the number of columns.
struct OddColumns<Content: View>: View {
    let name: String
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        GeometryReader { geometry in
            let count = Columns.oddCount(in: geometry.size.width)
            content(count)
                .frame(width: Columns.panel(count), height: geometry.size.height)
                .columnGrid(name)
                .frame(width: geometry.size.width, height: geometry.size.height)
        }
    }
}

/// The DIN sheet of the My Bright Shadow and Ghost World design systems: the window's content, under the title bar,
/// is an A4 sheet lying on its side, 297 × 210 mm, and cutting a sheet in half turns the half upright (A5, A6). The
/// sheet is measured in millimetres, and each device has one number, its points per millimetre: 4 on the Mac, so
/// that the 4-point grid of the spaces falls on the millimetre. The sheet scales with that number; type, spaces
/// and the columns stay in points, because reading depends on the distance to the eyes, not on the screen.
enum Sheet {
    /// Points per millimetre on this device: the one number that changes from one device to another.
    static let pointsPerMillimetre: CGFloat = 4
    /// A length of the sheet, in millimetres, in points.
    static func mm(_ millimetres: CGFloat) -> CGFloat { millimetres * pointsPerMillimetre }
    /// A4 lying down, 297 × 210 mm: the window (1188 × 840 on the Mac), its default and its smallest size.
    static let a4 = CGSize(width: mm(297), height: mm(210))
    /// A5 upright, the A4 cut in half (594 × 840).
    static let a5 = CGSize(width: a4.width / 2, height: a4.height)
    /// A6 upright, the A5 cut in half (420 × 594).
    static let a6 = CGSize(width: a5.height / 2, height: a5.width)
    /// A3 lying down, 420 × 297 mm, two A4 sheets (1680 × 1188 on the Mac): the window when it first opens, so that
    /// the live picture is large.
    static let a3 = CGSize(width: mm(420), height: mm(297))
    /// The window's smallest content, an A4, so that it still fits a laptop screen. The panels come from it: the
    /// library and the inspector keep their columns, and the live picture takes the rest (`Columns.liveMinimum`).
    static let window = a4
    /// The window's content when it first opens.
    static let openingWindow = a3
}
