import AppKit
import XCTest
@testable import CopistaKit

/// The drag of the strip, as the views do it: the places of the strip (`StripLayout`), the pointer AppKit hands
/// `StripDropView` converted into the strip's content however far it is scrolled, and the press that becomes a drag in
/// `PageDragSourceView`. A strip with a front cover, single pages, open books (two pages) and a back cover. The windows
/// are never shown.
@MainActor
final class StripDragTests: XCTestCase {
    private let layout = StripLayout(margin: 20, column: 60, gutter: 20)

    override class func setUp() {
        super.setUp()
        // No Dock icon, no menu bar, nothing on the screen: the windows below are never ordered in.
        NSApplication.shared.setActivationPolicy(.prohibited)
    }

    /// Front cover c0001, pages c0002 (one page), c0003 (two), c0004 (one), c0005 (two), c0006 (one), back cover
    /// c0007; the back cover first in `captures`, as a cover marked after it was taken can be.
    private func manifest() -> BookManifest {
        var m = BookManifest(title: "Strip", application: "tests")
        func capture(_ n: Int, _ role: PageRole, pages: Int) -> CaptureRecord {
            let id = String(format: "c%04d", n)
            let sides: [PageSide] = pages == 2 ? [.left, .right] : [.single]
            return CaptureRecord(id: id, date: Date(), mode: pages == 2 ? .spread : .single, role: role, engine: "none",
                                 original: "originals/\(id).jpg", originalWidth: 10, originalHeight: 10,
                                 pages: sides.map { PageRecord(id: "\(id)-\($0.rawValue)", file: "pages/\(id)-\($0.rawValue).jpg", side: $0, width: 6, height: 8) })
        }
        m.captures = [capture(7, .backCover, pages: 1), capture(2, .page, pages: 1), capture(1, .frontCover, pages: 1),
                      capture(3, .page, pages: 2), capture(4, .page, pages: 1), capture(5, .page, pages: 2),
                      capture(6, .page, pages: 1)]
        m.nextCaptureNumber = 8
        return m
    }

    // MARK: - The places

    func testTheGroupsOfTheStripWithCoversAndSpreads() {
        let groups = StripLayout.groups(manifest())
        XCTAssertEqual(groups.map(\.id), ["c0001", "c0002", "c0003", "c0004", "c0005", "c0006", "c0007"])
        XCTAssertEqual(groups.map(\.first), [0, 1, 2, 4, 5, 7, 8])
        XCTAssertEqual(groups.map(\.last), [0, 1, 3, 4, 6, 7, 8])
    }

    func testTheSlotUnderThePointer() {
        let m = manifest()
        func slot(_ x: CGFloat, _ id: String, current: Int? = nil) -> Int? {
            let pages = m.captures.first { $0.id == id }!.pages.count
            return layout.slot(at: x, in: m, dragging: id, pageCount: pages, currentSlot: current)
        }
        // c0006 (the last page) over the left half of c0003: before c0003, the 2nd of the pages.
        XCTAssertEqual(slot(layout.middle(of: 2) - 10, "c0006"), 1)
        // Over the front cover, and far left of it: the first place among the pages, never before the cover.
        XCTAssertEqual(slot(layout.middle(of: 0), "c0006"), 0)
        XCTAssertEqual(slot(-500, "c0006"), 0)
        // Over the back cover, and far right: after the last page... which is where c0006 is: nothing moves.
        XCTAssertNil(slot(layout.middle(of: 8), "c0006"))
        XCTAssertEqual(slot(layout.middle(of: 8), "c0002"), 5)
        XCTAssertEqual(StripLayout.gapIndex(in: m, dragging: "c0002", slot: 5), 8, "the gap opens before the back cover")
        // Over itself and the gutter after it: nothing moves.
        XCTAssertNil(slot(layout.middle(of: 4), "c0004"))
        XCTAssertNil(slot(layout.left(of: 4, gap: nil, gapWidth: 0) + layout.column + layout.gutter / 2, "c0004"))
        // A spread (two columns) held over a page: the gap is two columns wide and does not flicker once open.
        let x = layout.middle(of: 1) - 10
        let open = slot(x, "c0005")
        XCTAssertEqual(open, 0)
        XCTAssertEqual(layout.gapWidth(pages: 2), 160)
        XCTAssertEqual(slot(x, "c0005", current: open), open)
        // The covers move among the covers only: alone in their run, never.
        for x in stride(from: CGFloat(-100), to: 1000, by: 9) {
            XCTAssertNil(slot(x, "c0001"))
            XCTAssertNil(slot(x, "c0007"))
        }
    }

    func testTheEndsWhereTheStripMovesByItself() {
        let visible: ClosedRange<CGFloat> = 400...1000
        XCTAssertEqual(layout.edgeDirection(at: 420, visible: visible), -1)
        XCTAssertEqual(layout.edgeDirection(at: 700, visible: visible), 0)
        XCTAssertEqual(layout.edgeDirection(at: 980, visible: visible), 1)
        XCTAssertEqual(StripLayout.visible(rightEdge: 1000, viewportWidth: 600), 400...1000)
        XCTAssertNil(StripLayout.visible(rightEdge: 1000, viewportWidth: 0))
        // Pages at 20, 100, 180…: with 400…1000 in view, the first wholly in view is page 5 (420), the last page 11. The
        // strip moves one page: page 4 or page 6 to its leading edge.
        XCTAssertEqual(layout.firstInView(visible, count: 20, gap: nil, gapWidth: 0), 5)
        XCTAssertEqual(layout.scrollTarget(-1, visible: visible, count: 20, gap: nil, gapWidth: 0), 4)
        XCTAssertEqual(layout.scrollTarget(1, visible: visible, count: 20, gap: nil, gapWidth: 0), 6)
        XCTAssertNil(layout.scrollTarget(1, visible: visible, count: 12, gap: nil, gapWidth: 0), "nothing hidden on the right")
        XCTAssertNil(layout.scrollTarget(-1, visible: 0...600, count: 20, gap: nil, gapWidth: 0))
        // With a gap of two columns open before page 3, the pages from it on are two steps further right: page 3 at
        // 420 is the first in view.
        XCTAssertEqual(layout.firstInView(visible, count: 20, gap: 3, gapWidth: 160), 3)
        XCTAssertEqual(layout.scrollTarget(-1, visible: visible, count: 20, gap: 3, gapWidth: 160), 2)
        XCTAssertNil(layout.scrollTarget(1, visible: visible, count: 10, gap: 3, gapWidth: 160))
    }

    // MARK: - The drop view, scrolled

    /// A window (never shown) with the library's width on the left, and the strip's scroll view after it, with the
    /// drop view as wide as the content.
    private func strip(contentWidth: CGFloat = 3000, viewport: CGFloat = 600) -> (NSWindow, NSScrollView, StripDropView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900 + viewport, height: 200), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let scroll = NSScrollView(frame: NSRect(x: 300, y: 20, width: viewport, height: 160))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 160))
        let drop = StripDropView(frame: document.bounds)
        drop.layout = layout
        drop.viewportWidth = viewport
        document.addSubview(drop)
        scroll.documentView = document
        window.contentView?.addSubview(scroll)
        return (window, scroll, drop)
    }

    private func scroll(_ scroll: NSScrollView, to x: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: x, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func testThePointerIsReadInTheContentHoweverFarTheStripIsScrolled() {
        let (window, scrollView, drop) = strip()
        var seen: [CGFloat] = []
        drop.over = { seen.append($0); return true }
        var edges: [Int] = []
        drop.edge = { direction, _ in edges.append(direction) }
        let m = manifest()
        for offset in [0, 400, 1200, 2400] as [CGFloat] {
            scroll(scrollView, to: offset)
            XCTAssertEqual(drop.visibleRange(), offset...(offset + 600))
            // The pointer at 250 points into the strip, which starts 300 points into the window.
            let held = HeldDrag(captureID: "c0006", at: NSPoint(x: 300 + 250, y: 100), in: window)
            XCTAssertEqual(drop.contentX(of: held), offset + 250, accuracy: 0.01)
            XCTAssertEqual(drop.draggingUpdated(held), .move)
            XCTAssertEqual(seen.last ?? -1, offset + 250, accuracy: 0.01)
        }
        XCTAssertTrue(edges.isEmpty, "the middle of the strip is no end")
        // With the strip scrolled 400, the pointer 250 points in is at 650 of the content: in the gutter after the last
        // page (c0006, 580 to 640), before the back cover (660). The first page held there goes after the last.
        scroll(scrollView, to: 400)
        let x = drop.contentX(of: HeldDrag(captureID: "c0002", at: NSPoint(x: 300 + 250, y: 100), in: window))
        XCTAssertEqual(layout.slot(at: x, in: m, dragging: "c0002", pageCount: 1, currentSlot: nil), 5)
        // A drag from anywhere else (another app, a file) is not taken.
        seen = []
        let foreign = HeldDrag(captureID: "c0002", at: NSPoint(x: 550, y: 100), in: window, source: nil)
        XCTAssertEqual(drop.draggingUpdated(foreign), [])
        XCTAssertTrue(seen.isEmpty)
        window.close()
    }

    func testNearAnEndTheStripMovesByItselfAtMostEveryFifthOfASecond() {
        let (window, scrollView, drop) = strip()
        scroll(scrollView, to: 1200)
        var edges: [(Int, ClosedRange<CGFloat>)] = []
        drop.edge = { edges.append(($0, $1)) }
        let left = HeldDrag(captureID: "c0006", at: NSPoint(x: 300 + 10, y: 100), in: window)
        _ = drop.draggingUpdated(left)
        _ = drop.draggingUpdated(left)  // at once: too soon
        XCTAssertEqual(edges.map(\.0), [-1])
        XCTAssertEqual(edges.first?.1, 1200...1800)
        let right = HeldDrag(captureID: "c0006", at: NSPoint(x: 300 + 595, y: 100), in: window)
        Thread.sleep(forTimeInterval: StripDropView.scrollInterval + 0.02)
        _ = drop.draggingUpdated(right)
        XCTAssertEqual(edges.map(\.0), [-1, 1])
        window.close()
    }

    func testDropAndLeaveReachTheModel() {
        let (window, _, drop) = strip()
        var dropped = 0, left = 0
        drop.drop = { dropped += 1; return true }
        drop.left = { left += 1 }
        let held = HeldDrag(captureID: "c0006", at: NSPoint(x: 400, y: 100), in: window)
        XCTAssertTrue(drop.prepareForDragOperation(held))
        XCTAssertTrue(drop.performDragOperation(held))
        drop.draggingExited(held)
        XCTAssertEqual(dropped, 1)
        XCTAssertEqual(left, 1)
        XCTAssertEqual(held.draggingPasteboard.string(forType: .copistaCapture), "c0006")
        window.close()
    }

    // MARK: - Picking up a page

    private func mouse(_ type: NSEvent.EventType, _ point: NSPoint, _ window: NSWindow) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testAClickSelectsAndAPressMovedFourPointsStartsTheDrag() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: [.borderless],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let page = PageDragSourceView(frame: NSRect(x: 20, y: 20, width: 60, height: 80))
        window.contentView?.addSubview(page)
        page.captureID = "c0003"
        var taps = 0, begins = 0, ends = 0
        var carried: [String?] = []
        page.tap = { taps += 1 }
        page.begin = { begins += 1 }
        page.end = { ends += 1 }
        PageDragSourceView.startSession = { _, item, _ in
            carried.append((item.item as? NSPasteboardItem)?.string(forType: .copistaCapture))
        }
        defer { PageDragSourceView.startSession = nil }
        let p = NSPoint(x: 50, y: 60)
        // A click, with the hand moving less than 4 points: selects.
        page.mouseDown(with: mouse(.leftMouseDown, p, window))
        page.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 52, y: 61), window))
        page.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 52, y: 61), window))
        XCTAssertEqual(taps, 1)
        XCTAssertEqual(begins, 0)
        // Moved 4 points: the drag starts, once, carrying the photograph; the mouse up is then no click.
        page.mouseDown(with: mouse(.leftMouseDown, p, window))
        page.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 54, y: 60), window))
        page.mouseDragged(with: mouse(.leftMouseDragged, NSPoint(x: 80, y: 60), window))
        page.mouseUp(with: mouse(.leftMouseUp, NSPoint(x: 80, y: 60), window))
        XCTAssertEqual(begins, 1)
        XCTAssertEqual(taps, 1)
        XCTAssertEqual(carried, ["c0003"])
        // The session's end, whatever it was, reaches the page's end once.
        PageDragSession.shared.finish()
        PageDragSession.shared.finish()
        XCTAssertEqual(ends, 1)
        // The right button and Control-clicks go to the page's menu.
        XCTAssertTrue(PageDragSourceView.takes(.leftMouseDown, modifiers: []))
        XCTAssertFalse(PageDragSourceView.takes(.leftMouseDown, modifiers: .control))
        XCTAssertFalse(PageDragSourceView.takes(.rightMouseDown, modifiers: []))
        XCTAssertFalse(PageDragSourceView.takes(.otherMouseDown, modifiers: []))
        XCTAssertTrue(PageDragSourceView.isDrag(from: .zero, to: NSPoint(x: 0, y: 4)))
        XCTAssertFalse(PageDragSourceView.isDrag(from: .zero, to: NSPoint(x: 2.8, y: 2.8)))
        window.close()
    }
}
