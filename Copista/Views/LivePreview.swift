import AppKit
import CopistaKit
import CoreVideo
import QuartzCore
import SwiftUI

/// The live picture. Frames go straight from the video queue to a Core Animation layer (the camera's IOSurface),
/// so that SwiftUI is not redrawn for every frame.
struct LivePreview: NSViewRepresentable {
    let bridge: PreviewBridge

    func makeNSView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.attach(bridge)
        return view
    }

    func updateNSView(_ view: PreviewView, context: Context) {}

    static func dismantleNSView(_ view: PreviewView, coordinator: ()) {
        view.detach()
    }
}

final class PreviewView: NSView {
    private let imageLayer = CALayer()
    private weak var bridge: PreviewBridge?
    private var scheduled = false
    private let lock = NSLock()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Palette.glassDeepNS.cgColor
        imageLayer.contentsGravity = .resizeAspect
        imageLayer.minificationFilter = .trilinear
        imageLayer.magnificationFilter = .linear
        layer?.addSublayer(imageLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func attach(_ bridge: PreviewBridge) {
        self.bridge = bridge
        bridge.onNewFrame = { [weak self] in self?.frameArrived() }
        show(bridge.latest())
    }

    func detach() {
        bridge?.onNewFrame = nil
        bridge = nil
    }

    /// Called on the video queue: coalesces frames so that at most one update waits for the main thread.
    private func frameArrived() {
        lock.lock()
        let alreadyScheduled = scheduled
        scheduled = true
        lock.unlock()
        guard !alreadyScheduled else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.scheduled = false
            self.lock.unlock()
            self.show(self.bridge?.latest())
        }
    }

    private func show(_ pixelBuffer: CVPixelBuffer?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let pixelBuffer, let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() {
            imageLayer.contents = surface
        } else if pixelBuffer == nil {
            imageLayer.contents = nil
        }
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        imageLayer.frame = bounds
        CATransaction.commit()
    }
}

/// The rectangle a picture of `imageSize` occupies when fitted into `container` (aspect fit, centred).
func aspectFitRect(imageSize: CGSize, in container: CGSize) -> CGRect {
    guard imageSize.width > 0, imageSize.height > 0 else { return CGRect(origin: .zero, size: container) }
    let scale = min(container.width / imageSize.width, container.height / imageSize.height)
    let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
    return CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                  width: size.width, height: size.height)
}

/// Drawn over the live picture: an alignment grid and the outline of what will be cut, in the one light.
struct PreviewOverlay: View {
    let frameSize: CGSize
    let showGrid: Bool
    let layout: PageLayout?
    let mode: CaptureMode
    let flash: Bool
    /// The outline was fixed by hand: drawn thicker, and the area outside it darkened.
    var fixed = false

    var body: some View {
        Canvas { context, size in
            let rect = aspectFitRect(imageSize: frameSize, in: size)
            if showGrid {
                var grid = Path()
                // ten divisions each way, and a stronger centre cross
                for i in 1..<10 {
                    let x = rect.minX + rect.width * CGFloat(i) / 10
                    let y = rect.minY + rect.height * CGFloat(i) / 10
                    grid.move(to: CGPoint(x: x, y: rect.minY)); grid.addLine(to: CGPoint(x: x, y: rect.maxY))
                    grid.move(to: CGPoint(x: rect.minX, y: y)); grid.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
                context.stroke(grid, with: .color(Palette.glassInk.opacity(Alpha.faint)), lineWidth: Stroke.hairline)
                var centre = Path()
                centre.move(to: CGPoint(x: rect.midX, y: rect.minY)); centre.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
                centre.move(to: CGPoint(x: rect.minX, y: rect.midY)); centre.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                context.stroke(centre, with: .color(Palette.glassInk.opacity(Alpha.soft)), lineWidth: Stroke.line)
            }
            if let layout, mode != .raw {
                // The paper as it lies: turned with the book when it is tilted, so that one sees the tilt was found.
                // A fixed outline is upright.
                let onPicture = { (p: CGPoint) in CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height) }
                var paper = Path()
                paper.addLines(layout.corners.points.map(onPicture))
                paper.closeSubpath()
                if fixed {
                    var outside = Path(rect)
                    outside.addPath(paper)
                    context.fill(outside, with: .color(Palette.glassDeep.opacity(Alpha.disabled)), style: FillStyle(eoFill: true))
                }
                context.stroke(paper, with: .color(Palette.light), lineWidth: fixed ? Stroke.mark : Stroke.line)
                if mode == .spread, let line = layout.fold {
                    var fold = Path()
                    fold.move(to: onPicture(line.top)); fold.addLine(to: onPicture(line.bottom))
                    context.stroke(fold, with: .color(Palette.light),
                                   style: StrokeStyle(lineWidth: Stroke.line, dash: [Space.close, Space.tight]))
                }
            }
            if flash {
                context.fill(Path(rect), with: .color(Palette.glassInk.opacity(Alpha.soft)))
            }
        }
        .allowsHitTesting(false)
    }
}
