import CoreML
import CoreVideo
import Foundation

public enum DewarpError: Error, LocalizedError {
    case modelMissing
    case badModelOutput(String)
    case cannotPrepareInput

    public var errorDescription: String? {
        switch self {
        case .modelMissing: return "The UVDoc model is missing from the app bundle."
        case .badModelOutput(let what): return "Unexpected output from the UVDoc model: \(what)"
        case .cannotPrepareInput: return "Could not prepare the page for the UVDoc model."
        }
    }
}

/// UVDoc (Verhoeven, Magne and Sorkine-Hornung, 2023; MIT licence) converted to Core ML.
///
/// The network looks at the page reduced to 488 × 712 pixels and returns a 45 × 31 grid that says where each point
/// of the flat page is in the photograph. See `Tools/uvdoc-coreml` for the conversion and its validation.
public final class UVDocModel: @unchecked Sendable {
    public static let inputWidth = 488
    public static let inputHeight = 712
    public static let gridRows = 45
    public static let gridCols = 31

    private let model: MLModel

    /// Whether the compiled model is present in the package resources.
    public static var isAvailable: Bool { modelURL != nil }

    private static var modelURL: URL? {
        Bundle.module.url(forResource: "UVDoc", withExtension: "mlmodelc", subdirectory: "Resources")
    }

    public init(computeUnits: MLComputeUnits = .all) throws {
        guard let url = Self.modelURL else { throw DewarpError.modelMissing }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        model = try MLModel(contentsOf: url, configuration: configuration)
    }

    /// Runs the network on an image that is already 488 × 712.
    public func predict(input: PixelImage) throws -> (grid: WarpGrid, grid3D: [Float]) {
        precondition(input.width == Self.inputWidth && input.height == Self.inputHeight, "wrong input size")
        guard let buffer = input.makePixelBuffer() else { throw DewarpError.cannotPrepareInput }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(pixelBuffer: buffer)])
        let output = try model.prediction(from: provider)
        let count = Self.gridRows * Self.gridCols
        guard let g2 = output.featureValue(for: "grid2d")?.multiArrayValue else {
            throw DewarpError.badModelOutput("grid2d missing")
        }
        let planar = MLShapedArray<Float>(converting: g2).scalars
        guard planar.count == 2 * count else {
            throw DewarpError.badModelOutput("grid2d has \(planar.count) values")
        }
        var grid3D: [Float] = []
        if let g3 = output.featureValue(for: "grid3d")?.multiArrayValue {
            grid3D = MLShapedArray<Float>(converting: g3).scalars
        }
        return (WarpGrid(rows: Self.gridRows, cols: Self.gridCols, planar: planar), grid3D)
    }

    /// Reduces a page of any size to the network's input size (area average, as when it was validated) and runs
    /// the network.
    public func predict(page: PixelImage) throws -> (grid: WarpGrid, grid3D: [Float]) {
        try predict(input: page.areaResized(width: Self.inputWidth, height: Self.inputHeight))
    }
}

/// Something that turns the photograph of a curved page into a flat page.
public protocol PageDewarping: Sendable {
    /// A short identifier stored in the book manifest (for example "uvdoc").
    var identifier: String { get }
    func dewarp(_ page: PixelImage) throws -> PixelImage
}

/// Flattens pages with UVDoc, keeping the scale of the photograph (see `GridRemap.naturalSize`).
public final class UVDocDewarper: PageDewarping, @unchecked Sendable {
    public let identifier = "uvdoc"
    public var interpolation: GridRemap.Interpolation
    private let model: UVDocModel

    public init(model: UVDocModel, interpolation: GridRemap.Interpolation = .bicubic) {
        self.model = model
        self.interpolation = interpolation
    }

    public convenience init() throws {
        self.init(model: try UVDocModel())
    }

    public func dewarp(_ page: PixelImage) throws -> PixelImage {
        let (grid, _) = try model.predict(page: page)
        let size = GridRemap.naturalSize(of: grid, sourceWidth: page.width, sourceHeight: page.height)
        return GridRemap.remap(page, through: grid, outputWidth: size.width, outputHeight: size.height,
                               interpolation: interpolation)
    }
}
