import CoreGraphics

/// The places of the strip of pages while a photograph is dragged in it, in the strip's content (0 is the left edge
/// of the pages' panel, before the margin, and the content scrolls with the pages). Every page has a column; a page
/// starts at `margin + index × step`, and a gap the width of the dragged photograph opens before the place it would
/// go. The app's views ask it (`StripDropView`, the strip, `AppModel.dragOverStrip`), and the tests check it.
public struct StripLayout: Equatable, Sendable {
    /// Before the first page.
    public var margin: CGFloat
    /// The width of a page.
    public var column: CGFloat
    /// Between two pages.
    public var gutter: CGFloat
    /// From the start of one page to the start of the next.
    public var step: CGFloat { column + gutter }

    public init(margin: CGFloat, column: CGFloat, gutter: CGFloat) {
        self.margin = margin
        self.column = column
        self.gutter = gutter
    }

    /// A photograph in the strip: its role, and its first and last page among the pages of the strip.
    public struct Group: Equatable, Sendable {
        public let id: String
        public let role: PageRole
        public let first: Int
        public let last: Int
    }

    /// The photographs of the strip in its order (`BookManifest.orderedPages`): front covers, pages, back covers.
    public static func groups(_ manifest: BookManifest) -> [Group] {
        var groups: [Group] = []
        for (index, entry) in manifest.orderedPages.enumerated() {
            if let last = groups.last, last.id == entry.capture.id {
                groups[groups.count - 1] = Group(id: last.id, role: last.role, first: last.first, last: index)
            } else {
                groups.append(Group(id: entry.capture.id, role: entry.capture.role, first: index, last: index))
            }
        }
        return groups
    }

    /// The page of the strip before which the gap opens for `slot` of the dragged photograph's run (the count of the
    /// strip's pages: after the last one). Nil without a slot.
    public static func gapIndex(in manifest: BookManifest, dragging id: String, slot: Int?) -> Int? {
        guard let slot, let role = manifest.captures.first(where: { $0.id == id })?.role else { return nil }
        let run = groups(manifest).filter { $0.role == role }
        guard let last = run.last else { return nil }
        return slot < run.count ? run[max(0, slot)].first : last.last + 1
    }

    /// The width a gap opens: the dragged photograph's pages and their gutters.
    public func gapWidth(pages: Int) -> CGFloat { CGFloat(max(1, pages)) * step }

    /// The left edge of the strip's page `index`, with a gap before page `gap` (none when nil).
    public func left(of index: Int, gap: Int?, gapWidth: CGFloat) -> CGFloat {
        margin + CGFloat(index) * step + (gap.map { index >= $0 ? gapWidth : 0 } ?? 0)
    }

    /// The middle of the strip's page `index` with no gap open.
    public func middle(of index: Int) -> CGFloat { left(of: index, gap: nil, gapWidth: 0) + column / 2 }

    /// The slot of the run under `x`, as the strip shows it now (with the gap of `currentSlot` open): before the first
    /// photograph whose middle is right of `x`. Outside its run, the nearer end of the run. Nil over its own place,
    /// where nothing would move. Measured on the strip as drawn, the gap does not flicker: opening it moves the
    /// photograph under the pointer away from the pointer, never across it.
    public func slot(at x: CGFloat, in manifest: BookManifest, dragging id: String, pageCount: Int,
                     currentSlot: Int?) -> Int? {
        guard let role = manifest.captures.first(where: { $0.id == id })?.role else { return nil }
        let run = Self.groups(manifest).filter { $0.role == role }
        guard let from = run.firstIndex(where: { $0.id == id }) else { return nil }
        let gap = Self.gapIndex(in: manifest, dragging: id, slot: currentSlot)
        let width = gapWidth(pages: pageCount)
        let slot = run.filter { group in
            let middle = (left(of: group.first, gap: gap, gapWidth: width) + left(of: group.last, gap: gap, gapWidth: width)
                          + column) / 2
            return middle < x
        }.count
        return slot == from || slot == from + 1 ? nil : slot
    }

    /// Which way the strip scrolls by itself with the pointer at `x` and `visible` of the content in view: −1 within
    /// half a column of its left end (with the margin, where the arrow is), 1 at its right end, 0 elsewhere.
    public func edgeDirection(at x: CGFloat, visible: ClosedRange<CGFloat>) -> Int {
        let zone = margin + column / 2
        return x < visible.lowerBound + zone ? -1 : x > visible.upperBound - zone ? 1 : 0
    }

    /// The part of the content in view: `viewportWidth` up to `rightEdge`, the right edge of the scrolled area in the
    /// content (the scroll view can run on under the library, on the left of the strip).
    public static func visible(rightEdge: CGFloat, viewportWidth: CGFloat) -> ClosedRange<CGFloat>? {
        viewportWidth > 0 ? (rightEdge - viewportWidth)...rightEdge : nil
    }

    /// The first page wholly in `visible`, with a gap open before page `gap`: the page at the strip's leading edge.
    public func firstInView(_ visible: ClosedRange<CGFloat>, count: Int, gap: Int?, gapWidth: CGFloat) -> Int? {
        (0..<count).first { left(of: $0, gap: gap, gapWidth: gapWidth) >= visible.lowerBound - 1 }
    }

    /// The page to put at the leading edge of the strip when it scrolls by itself one page `direction`, with `visible`
    /// in view, `count` pages, and a gap open before page `gap`: the page before the first one in view, or the one
    /// after it (when a page is still hidden on the right). Nil at either end. The strip is scrolled to it through its
    /// scroll position, as by its arrows: scrolled another way, it went back there when the drag ended.
    public func scrollTarget(_ direction: Int, visible: ClosedRange<CGFloat>, count: Int, gap: Int?,
                             gapWidth: CGFloat) -> Int? {
        guard count > 0, direction != 0, let first = firstInView(visible, count: count, gap: gap, gapWidth: gapWidth) else {
            return nil
        }
        if direction < 0 { return first > 0 ? first - 1 : nil }
        guard let last = (0..<count).last(where: { left(of: $0, gap: gap, gapWidth: gapWidth) + column <= visible.upperBound + 1 }),
              last + 1 < count else { return nil }
        return first + 1
    }
}
