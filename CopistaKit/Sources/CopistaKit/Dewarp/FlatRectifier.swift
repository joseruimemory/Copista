import CoreGraphics
import CoreImage
import Foundation
import Vision

/// A four-cornered outline in pixel coordinates with the origin at the top-left corner of the image.
public struct Quad: Codable, Equatable, Sendable {
    public var topLeft: CGPoint
    public var topRight: CGPoint
    public var bottomRight: CGPoint
    public var bottomLeft: CGPoint

    public init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    public init(rect: CGRect) {
        self.init(topLeft: CGPoint(x: rect.minX, y: rect.minY), topRight: CGPoint(x: rect.maxX, y: rect.minY),
                  bottomRight: CGPoint(x: rect.maxX, y: rect.maxY), bottomLeft: CGPoint(x: rect.minX, y: rect.maxY))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> Double { hypot(Double(a.x - b.x), Double(a.y - b.y)) }

    /// Mean length of the two horizontal sides.
    public var width: Double { (Self.distance(topLeft, topRight) + Self.distance(bottomLeft, bottomRight)) / 2 }
    /// Mean length of the two vertical sides.
    public var height: Double { (Self.distance(topLeft, bottomLeft) + Self.distance(topRight, bottomRight)) / 2 }

    /// Largest difference, in degrees, between the directions of opposite sides (0 for a parallelogram).
    public var keystoneDegrees: Double {
        func angle(_ a: CGPoint, _ b: CGPoint) -> Double { atan2(Double(b.y - a.y), Double(b.x - a.x)) * 180 / .pi }
        func difference(_ a: Double, _ b: Double) -> Double {
            var d = abs(a - b).truncatingRemainder(dividingBy: 360)
            if d > 180 { d = 360 - d }
            return d
        }
        return max(difference(angle(topLeft, topRight), angle(bottomLeft, bottomRight)),
                   difference(angle(topLeft, bottomLeft), angle(topRight, bottomRight)))
    }
}

/// Finds a flat sheet or a book cover in a photograph and straightens it (perspective only, no curvature).
public enum FlatRectifier {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// The outline of the most prominent document in the image, if Vision finds one.
    public static func detectQuad(in image: CGImage) -> Quad? {
        let request = VNDetectDocumentSegmentationRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let observation = request.results?.first else { return nil }
        let w = Double(image.width), h = Double(image.height)
        // Vision's coordinates are normalised with the origin at the bottom-left corner.
        func point(_ p: CGPoint) -> CGPoint { CGPoint(x: Double(p.x) * w, y: (1 - Double(p.y)) * h) }
        let quad = Quad(topLeft: point(observation.topLeft), topRight: point(observation.topRight),
                        bottomRight: point(observation.bottomRight), bottomLeft: point(observation.bottomLeft))
        // Something that small is not the page.
        guard quad.width > w * 0.08, quad.height > h * 0.08 else { return nil }
        return quad
    }

    /// Maps the quad to an upright rectangle whose sides are the mean lengths of the quad's sides.
    public static func rectify(_ image: CGImage, quad: Quad) -> CGImage? {
        let h = Double(image.height)
        // Core Image's origin is at the bottom-left corner.
        func vector(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: CGFloat(h) - p.y) }
        guard let filter = CIFilter(name: "CIPerspectiveCorrection") else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        filter.setValue(vector(quad.topLeft), forKey: "inputTopLeft")
        filter.setValue(vector(quad.topRight), forKey: "inputTopRight")
        filter.setValue(vector(quad.bottomRight), forKey: "inputBottomRight")
        filter.setValue(vector(quad.bottomLeft), forKey: "inputBottomLeft")
        guard let output = filter.outputImage else { return nil }
        return context.createCGImage(output, from: output.extent, format: .BGRA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    /// Detects and straightens in one step. Returns nil when no document is found.
    public static func rectify(_ image: CGImage) -> (image: CGImage, quad: Quad)? {
        guard let quad = detectQuad(in: image), let flat = rectify(image, quad: quad) else { return nil }
        return (flat, quad)
    }
}

/// Moves the edges of an outline found by Vision onto the real edge of the paper.
///
/// Vision finds the document on a reduced picture, so its corners can be several pixels off, which leaves slivers
/// of the dark mat along the edges of the straightened page. Each edge is searched along its normal, at points
/// spread along it, for the strongest step from dark (outside) to bright (inside); a line is fitted through the
/// steps found (dropping outliers), moved half a pixel and one more inwards to stay clear of the blurred edge,
/// and the corners become the crossings of the four lines. An edge with too few clear steps (a dark cover on a
/// dark mat) keeps Vision's line.
public enum QuadRefiner {
    public static func refine(_ quad: Quad, in image: PixelImage, searchFraction: Double = 0.02) -> Quad {
        let gray = image.gray()
        let corners = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
        let centre = CGPoint(x: corners.map(\.x).reduce(0, +) / 4, y: corners.map(\.y).reduce(0, +) / 4)
        let reach = max(6.0, Double(max(image.width, image.height)) * searchFraction)

        var lines: [(point: CGPoint, direction: CGPoint)] = []
        for k in 0..<4 {
            let a = corners[k], b = corners[(k + 1) % 4]
            let original = (point: a, direction: normalized(CGPoint(x: b.x - a.x, y: b.y - a.y)))
            lines.append(fitEdge(from: a, to: b, centre: centre, gray: gray, reach: reach) ?? original)
        }
        var refined: [CGPoint] = []
        for k in 0..<4 {
            // corner k is where the edge ending at it (k - 1) meets the edge starting at it (k)
            let previous = lines[(k + 3) % 4], next = lines[k]
            guard let p = intersection(previous, next) else { return quad }
            refined.append(p)
        }
        // A refinement that moves a corner a long way is not trusted.
        for (old, new) in zip(corners, refined) where hypot(Double(old.x - new.x), Double(old.y - new.y)) > reach * 1.5 {
            return quad
        }
        return Quad(topLeft: refined[0], topRight: refined[1], bottomRight: refined[2], bottomLeft: refined[3])
    }

    private static func normalized(_ v: CGPoint) -> CGPoint {
        let n = max(1e-9, hypot(Double(v.x), Double(v.y)))
        return CGPoint(x: Double(v.x) / n, y: Double(v.y) / n)
    }

    @inline(__always)
    private static func sample(_ gray: GrayImage, _ x: Double, _ y: Double) -> Double {
        let x0 = Int(x.rounded(.down)), y0 = Int(y.rounded(.down))
        guard x0 >= 0, y0 >= 0, x0 + 1 < gray.width, y0 + 1 < gray.height else { return -1 }
        let fx = x - Double(x0), fy = y - Double(y0)
        let a = Double(gray[x0, y0]), b = Double(gray[x0 + 1, y0])
        let c = Double(gray[x0, y0 + 1]), d = Double(gray[x0 + 1, y0 + 1])
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }

    private static func fitEdge(from a: CGPoint, to b: CGPoint, centre: CGPoint, gray: GrayImage,
                                reach: Double) -> (point: CGPoint, direction: CGPoint)? {
        let dir = normalized(CGPoint(x: b.x - a.x, y: b.y - a.y))
        var normal = CGPoint(x: -dir.y, y: dir.x)
        // the normal must point outwards, away from the centre
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        if (mid.x - centre.x) * normal.x + (mid.y - centre.y) * normal.y < 0 { normal = CGPoint(x: -normal.x, y: -normal.y) }

        var found: [CGPoint] = []
        let samples = 48
        for i in 0..<samples {
            let t = 0.06 + 0.88 * Double(i) / Double(samples - 1)
            let cx = Double(a.x) + (Double(b.x) - Double(a.x)) * t, cy = Double(a.y) + (Double(b.y) - Double(a.y)) * t
            var bestStep = 0.0, bestS = 0.0
            var s = -reach
            while s <= reach {
                // inside (towards the centre) minus outside, two pixels apart
                let inside = sample(gray, cx + Double(normal.x) * (s - 1), cy + Double(normal.y) * (s - 1))
                let outside = sample(gray, cx + Double(normal.x) * (s + 1), cy + Double(normal.y) * (s + 1))
                if inside >= 0, outside >= 0, inside - outside > bestStep { bestStep = inside - outside; bestS = s }
                s += 0.5
            }
            if bestStep >= 30 { found.append(CGPoint(x: cx + Double(normal.x) * bestS, y: cy + Double(normal.y) * bestS)) }
        }
        guard found.count >= samples / 3 else { return nil }

        // Total least squares, twice, dropping points more than 2 px from the first line.
        func fit(_ pts: [CGPoint]) -> (CGPoint, CGPoint) {
            let n = Double(pts.count)
            let mx = pts.map { Double($0.x) }.reduce(0, +) / n, my = pts.map { Double($0.y) }.reduce(0, +) / n
            var sxx = 0.0, syy = 0.0, sxy = 0.0
            for p in pts {
                let dx = Double(p.x) - mx, dy = Double(p.y) - my
                sxx += dx * dx; syy += dy * dy; sxy += dx * dy
            }
            let angle = 0.5 * atan2(2 * sxy, sxx - syy)
            return (CGPoint(x: mx, y: my), CGPoint(x: cos(angle), y: sin(angle)))
        }
        var (point, direction) = fit(found)
        let kept = found.filter { p in
            abs((Double(p.x) - Double(point.x)) * Double(direction.y) - (Double(p.y) - Double(point.y)) * Double(direction.x)) <= 2
        }
        if kept.count >= samples / 3 { (point, direction) = fit(kept) }
        // keep the direction of the original edge, and step 1.5 px inwards
        if Double(direction.x) * Double(dir.x) + Double(direction.y) * Double(dir.y) < 0 {
            direction = CGPoint(x: -direction.x, y: -direction.y)
        }
        point = CGPoint(x: Double(point.x) - Double(normal.x) * 1.5, y: Double(point.y) - Double(normal.y) * 1.5)
        return (point, direction)
    }

    private static func intersection(_ l1: (point: CGPoint, direction: CGPoint),
                                     _ l2: (point: CGPoint, direction: CGPoint)) -> CGPoint? {
        let d = Double(l1.direction.x) * Double(l2.direction.y) - Double(l1.direction.y) * Double(l2.direction.x)
        guard abs(d) > 1e-6 else { return nil }
        let dx = Double(l2.point.x) - Double(l1.point.x), dy = Double(l2.point.y) - Double(l1.point.y)
        let t = (dx * Double(l2.direction.y) - dy * Double(l2.direction.x)) / d
        return CGPoint(x: Double(l1.point.x) + Double(l1.direction.x) * t, y: Double(l1.point.y) + Double(l1.direction.y) * t)
    }
}
