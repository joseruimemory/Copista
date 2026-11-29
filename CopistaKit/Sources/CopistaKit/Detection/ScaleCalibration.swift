import CoreGraphics
import Foundation

/// A sheet of known size used to measure the scale of the photographs.
public enum ReferenceSheet: Equatable, Sendable {
    case a4
    case letter
    case custom(widthMM: Double, heightMM: Double)

    /// Short and long side in millimetres.
    public var sidesMM: (short: Double, long: Double) {
        switch self {
        case .a4: return (210, 297)
        case .letter: return (215.9, 279.4)
        case .custom(let w, let h): return (min(w, h), max(w, h))
        }
    }
}

public struct ScaleMeasurement: Equatable, Sendable {
    /// Pixels per inch at the level of the sheet.
    public var dpi: Double
    /// The outline that was measured.
    public var quad: Quad
    /// How far the camera is from looking straight down: the difference in direction between opposite sides.
    public var keystoneDegrees: Double
    /// Measured long/short ratio divided by the expected one (1 is perfect).
    public var aspectError: Double
}

public enum ScaleCalibration {
    /// Finds a sheet of known size lying flat under the camera and measures the scale from it.
    /// Returns nil if no sheet is found or if its proportions are more than 4 % off the expected ones.
    public static func measure(in photo: CGImage, sheet: ReferenceSheet = .a4) -> ScaleMeasurement? {
        guard let quad = FlatRectifier.detectQuad(in: photo) else { return nil }
        return measure(quad: quad, sheet: sheet)
    }

    public static func measure(quad: Quad, sheet: ReferenceSheet = .a4) -> ScaleMeasurement? {
        let sides = sheet.sidesMM
        let longPx = max(quad.width, quad.height), shortPx = min(quad.width, quad.height)
        guard shortPx > 0 else { return nil }
        let aspectError = (longPx / shortPx) / (sides.long / sides.short)
        guard abs(aspectError - 1) < 0.04 else { return nil }
        let pxPerMM = (longPx / sides.long + shortPx / sides.short) / 2
        return ScaleMeasurement(dpi: pxPerMM * 25.4, quad: quad, keystoneDegrees: quad.keystoneDegrees,
                                aspectError: aspectError)
    }
}
