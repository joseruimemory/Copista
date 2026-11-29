import AppKit

// The drag of a page of the strip, in AppKit: its session always tells its source when it ends (dropped, dropped where
// nothing takes it, Escape), and the pointer is read in the strip's content as AppKit scrolls it. SwiftUI's `onDrag`
// has no end, and the scroll offset a GeometryReader in the content gives stays at 0 while the strip scrolls, so a page
// dropped on its own place, with the strip scrolled, went to the place under the pointer at the start of the book.
// The views are here, out of the app, so that the tests can drive them.

extension NSPasteboard.PasteboardType {
    /// A photograph of the open scan dragged from the strip (declared in the app's Info.plist as
    /// `com.duodsgn.copista.capture`): only Copista's own views take it.
    public static let copistaCapture = NSPasteboard.PasteboardType("com.duodsgn.copista.capture")
}

/// Picks up a page of the strip: a click selects it, a press moved by a few points starts an AppKit drag session
/// that carries the photograph's identifier (for Copista only). Right clicks and Control-clicks go through, to the
/// page's menu.
public final class PageDragSourceView: NSView {
    public var captureID = ""
    public var preview: () -> NSImage? = { nil }
    public var tap: () -> Void = {}
    public var begin: () -> Void = {}
    public var end: () -> Void = {}
    private var pressed: NSEvent?

    /// How far the pointer moves, pressed, before a click becomes a drag.
    public static let dragDistance: CGFloat = 4

    /// For checks: what starts the session instead of AppKit (which would put the dragged picture on the screen).
    /// Nil in use.
    public static var startSession: ((PageDragSourceView, NSDraggingItem, NSEvent) -> Void)?

    public override init(frame: NSRect) { super.init(frame: frame) }
    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Whether the view takes this event, or lets it through to the page's menu: the left button only, without
    /// Control.
    public static func takes(_ type: NSEvent.EventType, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard !modifiers.contains(.control) else { return false }
        switch type {
        case .leftMouseDown, .leftMouseDragged, .leftMouseUp: return true
        default: return false
        }
    }

    /// Whether the pointer, pressed at `start`, has moved far enough at `now` to start a drag.
    public static func isDrag(from start: NSPoint, to now: NSPoint) -> Bool {
        hypot(now.x - start.x, now.y - start.y) >= dragDistance
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        guard let event = NSApp.currentEvent, Self.takes(event.type, modifiers: event.modifierFlags) else { return nil }
        return super.hitTest(point)
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    public override func mouseDown(with event: NSEvent) { pressed = event }

    public override func mouseDragged(with event: NSEvent) {
        guard let pressed, Self.isDrag(from: pressed.locationInWindow, to: event.locationInWindow) else { return }
        self.pressed = nil
        let item = NSPasteboardItem()
        item.setString(captureID, forType: .copistaCapture)
        let dragging = NSDraggingItem(pasteboardWriter: item)
        let image = preview() ?? NSImage(size: bounds.size)
        // The pages under the pointer as they were in the strip: the top left of the preview on the page's.
        dragging.setDraggingFrame(NSRect(x: 0, y: bounds.height - image.size.height, width: image.size.width,
                                         height: image.size.height), contents: image)
        PageDragSession.shared.end = end
        begin()
        if let start = Self.startSession {
            start(self, dragging, pressed)
        } else {
            beginDraggingSession(with: [dragging], event: pressed, source: PageDragSession.shared)
        }
    }

    public override func mouseUp(with event: NSEvent) {
        if pressed != nil { tap() }
        pressed = nil
    }
}

/// The source of every drag of the strip. It lives as long as the app, so the end of the session reaches it even
/// when the page it started from has scrolled out of the strip and its view is gone; and the end comes whatever
/// happened: a drop, a drop where nothing takes it, Escape.
public final class PageDragSession: NSObject, NSDraggingSource {
    public static let shared = PageDragSession()
    public var end: () -> Void = {}

    public func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    public func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    public func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        finish()
    }

    /// The end of the session: once, whatever happened.
    public func finish() {
        let end = self.end
        self.end = {}
        end()
    }
}

/// Takes the pages dragged in the strip. It lies behind the pages, as wide as all of them, inside the scrolled
/// content, so the pointer AppKit gives it is already where it is among the pages, however far the strip is
/// scrolled. AppKit asks again every moment while the pointer is still, which keeps the strip scrolling by itself
/// near its ends, a page every 0.22 s.
public final class StripDropView: NSView {
    public var layout = StripLayout(margin: 20, column: 60, gutter: 20)
    public var viewportWidth: CGFloat = 0
    /// The pointer at `x` in the content: whether a drop there would move the photograph.
    public var over: (CGFloat) -> Bool = { _ in false }
    public var left: () -> Void = {}
    public var drop: () -> Bool = { false }
    /// Near an end: the way to scroll, and the part of the content in view.
    public var edge: (Int, ClosedRange<CGFloat>) -> Void = { _, _ in }
    private var lastScroll = Date.distantPast
    /// How often the strip moves by itself, a page at a time.
    public static let scrollInterval: TimeInterval = 0.22

    public override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.copistaCapture])
    }

    public required init?(coder: NSCoder) { fatalError("not from a nib") }

    public override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    public override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender) }
    public override func draggingExited(_ sender: NSDraggingInfo?) { left() }
    public override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { true }
    public override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { drop() }

    /// The pointer of a drag, in the content: AppKit gives it in the window.
    public func contentX(of sender: NSDraggingInfo) -> CGFloat { convert(sender.draggingLocation, from: nil).x }

    private func update(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource is PageDragSession else { return [] }
        let x = contentX(of: sender)
        if let visible = visibleRange() {
            let direction = layout.edgeDirection(at: x, visible: visible)
            if direction != 0, Date().timeIntervalSince(lastScroll) >= Self.scrollInterval {
                lastScroll = Date()
                edge(direction, visible)
            }
        }
        return over(x) ? .move : []
    }

    /// The part of the content in view: the strip's width, up to the right edge of the scrolled area.
    public func visibleRange() -> ClosedRange<CGFloat>? {
        guard let clip = enclosingScrollView?.contentView else { return nil }
        let right = convert(NSPoint(x: clip.bounds.maxX, y: clip.bounds.midY), from: clip).x
        return StripLayout.visible(rightEdge: right, viewportWidth: viewportWidth)
    }
}

/// A drag held at a point of a window, for checks and tests: what AppKit hands the views under the pointer.
public final class HeldDrag: NSObject, NSDraggingInfo {
    public var draggingLocation: NSPoint
    public let window: NSWindow?
    private let pasteboard: NSPasteboard
    private let source: AnyObject?

    /// A photograph of the strip (`captureID`) held at `point` of `window`, from `source` (the strip's session).
    public init(captureID: String, at point: NSPoint, in window: NSWindow?, source: AnyObject? = PageDragSession.shared) {
        draggingLocation = point
        self.window = window
        self.source = source
        pasteboard = NSPasteboard(name: NSPasteboard.Name("copista.check.\(UUID().uuidString)"))
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString(captureID, forType: .copistaCapture)
        pasteboard.writeObjects([item])
    }

    deinit { pasteboard.releaseGlobally() }

    public var draggingDestinationWindow: NSWindow? { window }
    public var draggingSourceOperationMask: NSDragOperation { .move }
    public var draggedImageLocation: NSPoint { draggingLocation }
    public var draggedImage: NSImage? { nil }
    public var draggingPasteboard: NSPasteboard { pasteboard }
    public var draggingSource: Any? { source }
    public var draggingSequenceNumber: Int { 1 }
    public func slideDraggedImage(to screenPoint: NSPoint) {}
    public var draggingFormation: NSDraggingFormation = .none
    public var animatesToDestination = false
    public var numberOfValidItemsForDrop = 1
    public func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                       classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                       using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    public var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    public func resetSpringLoading() {}
}
