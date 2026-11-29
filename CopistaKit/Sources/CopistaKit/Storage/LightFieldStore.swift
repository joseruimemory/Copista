import Foundation
import IOKit

/// Who a scanner is, for keeping its light map: the USB vendor and product, and the serial number the scanner gives
/// (`vendor:product:serial`, the IDs in hexadecimal). Read from the I/O Registry, without opening the device, every time:
/// no serial number is written in the code.
public enum ScannerIdentity {
    /// The identity of an AVFoundation camera on USB, from its unique ID (see `UVCCamera.location(ofCamera:)`);
    /// nil for a camera that is not on USB.
    public static func of(cameraID: String) -> String? {
        guard let location = UVCCamera.location(ofCamera: cameraID) else { return nil }
        let base = String(format: "%04x:%04x", location.vendor, location.product)
        guard let serial = serialNumber(locationID: location.locationID), !serial.isEmpty else { return base }
        return base + ":" + serial
    }

    /// The serial number of the USB device at this location, when it gives one.
    static func serialNumber(locationID: UInt32) -> String? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let next = IOIteratorNext(iterator), next != 0 {
            defer { IOObjectRelease(next) }
            let location = IORegistryEntryCreateCFProperty(next, "locationID" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            guard location?.uint32Value == locationID else { continue }
            for key in ["USB Serial Number", "kUSBSerialNumberString"] {
                if let serial = IORegistryEntryCreateCFProperty(next, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? String {
                    return serial.trimmingCharacters(in: .whitespaces)
                }
            }
            return nil
        }
        return nil
    }
}

/// The light maps, one folder per scanner, one file per calibration, in Application Support: a new calibration never
/// replaces an old one, and the newest is used. Maps of another format version are left where they are, unused.
public struct LightFieldStore: Sendable {
    public let folder: URL

    /// `~/Library/Application Support/Copista/Light`.
    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Copista", isDirectory: true)
            .appendingPathComponent("Light", isDirectory: true)
    }

    public init(folder: URL = LightFieldStore.defaultFolder) {
        self.folder = folder
    }

    /// The folder of one scanner (its identity, with the colons as dashes; «unknown» without one).
    func folder(for scanner: String?) -> URL {
        let name = (scanner?.isEmpty == false ? scanner! : "unknown")
            .map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? String($0) : "-" }.joined()
        return folder.appendingPathComponent(name, isDirectory: true)
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Keeps a map, beside the ones before it. Returns its file.
    @discardableResult
    public func save(_ field: LightField) throws -> URL {
        let dir = folder(for: field.scanner)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.timeZone = TimeZone(identifier: "UTC")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        var url = dir.appendingPathComponent("light-v\(field.version)-\(stamp.string(from: field.date)).json")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("light-v\(field.version)-\(stamp.string(from: field.date))-\(n).json")
            n += 1
        }
        try Self.encoder.encode(field).write(to: url, options: .atomic)
        return url
    }

    /// A map kept in a file.
    public static func load(_ url: URL) throws -> LightField {
        try decoder.decode(LightField.self, from: Data(contentsOf: url))
    }

    /// Every map of this format version, newest first.
    public func all() -> [LightField] {
        let fm = FileManager.default
        guard let scanners = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var found: [LightField] = []
        for dir in scanners {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            for file in files where file.pathExtension == "json" {
                if let data = try? Data(contentsOf: file), let field = try? Self.decoder.decode(LightField.self, from: data),
                   field.version == LightField.formatVersion {
                    found.append(field)
                }
            }
        }
        return found.sorted { $0.date > $1.date }
    }

    /// The newest map of a scanner.
    public func latest(for scanner: String) -> LightField? {
        all().first { $0.scanner == scanner }
    }

    /// The newest map of any scanner.
    public func latest() -> LightField? {
        all().first
    }
}
