import Foundation
import IOKit
import IOKit.usb

/// The few standard UVC controls Copista uses, and nothing else (USB Video Class 1.1, §4.2.2.1 and §4.2.2.3): the
/// camera terminal's auto-exposure mode, only to check that the scanner's own auto-exposure is on, and the processing
/// unit's contrast and gamma, which the light on the paper sets. A vendor's extension units are never addressed.
///
/// Measured on the development scanner: in manual exposure (AE mode 1) its picture is black at every
/// exposure time from 10 ms to 1 s, also after the stream is started again, and gain and brightness change nothing;
/// contrast and gamma act at once, after its auto-exposure, which does not undo them (see `PaperLightController` for
/// what each does).
public enum UVCControl: CaseIterable, Sendable {
    /// CT_AE_MODE_CONTROL: a bitmap, 1 manual, 2 auto, 4 shutter priority, 8 aperture priority.
    case autoExposureMode
    /// PU_CONTRAST_CONTROL.
    case contrast
    /// PU_GAMMA_CONTROL.
    case gamma

    enum Unit { case cameraTerminal, processingUnit }

    var unit: Unit {
        switch self {
        case .autoExposureMode: return .cameraTerminal
        case .contrast, .gamma: return .processingUnit
        }
    }

    /// The control selector.
    var selector: UInt8 {
        switch self {
        case .autoExposureMode: return 0x02
        case .contrast: return 0x03
        case .gamma: return 0x09
        }
    }

    /// Bytes of the value.
    var size: Int {
        switch self {
        case .autoExposureMode: return 1
        case .contrast, .gamma: return 2
        }
    }

    /// The bit of the unit's `bmControls` that says the control is there.
    var bit: Int {
        switch self {
        case .autoExposureMode: return 1
        case .contrast: return 1
        case .gamma: return 5
        }
    }
}

/// The standard class requests (UVC 1.1, §4.2.1).
public enum UVCRequest: UInt8, Sendable {
    case current = 0x81, minimum = 0x82, maximum = 0x83, resolution = 0x84, info = 0x86, defaultValue = 0x87
    static let setCurrent: UInt8 = 0x01
}

public enum UVCError: Error, LocalizedError {
    case deviceNotFound
    case notAVideoDevice
    case unsupported(UVCControl)
    case request(UVCControl, IOReturn)

    public var errorDescription: String? {
        switch self {
        case .deviceNotFound: return "The USB device was not found."
        case .notAVideoDevice: return "The USB device has no UVC video control interface."
        case .unsupported(let control): return "The camera does not offer the control \(control)."
        case .request(let control, let status):
            return "The request for \(control) failed (IOReturn 0x\(String(UInt32(bitPattern: status), radix: 16)))."
        }
    }
}

/// Where the standard controls are, read from the device's configuration descriptor: the VideoControl interface,
/// the camera terminal and the processing unit, with the bitmaps of the controls each declares.
public struct UVCDescriptors: Equatable, Sendable {
    public var interface: UInt8
    public var cameraTerminal: UInt8?
    public var cameraControls: UInt64 = 0
    public var processingUnit: UInt8?
    public var processingControls: UInt64 = 0

    public func supports(_ control: UVCControl) -> Bool {
        switch control.unit {
        case .cameraTerminal: return cameraTerminal != nil && cameraControls & (1 << UInt64(control.bit)) != 0
        case .processingUnit: return processingUnit != nil && processingControls & (1 << UInt64(control.bit)) != 0
        }
    }

    /// Parses a whole configuration descriptor (as the device sends it, little-endian). Nil without a VideoControl
    /// interface (class 0x0E, subclass 0x01).
    public static func parse(configuration bytes: [UInt8]) -> UVCDescriptors? {
        var found: UVCDescriptors?
        var inVideoControl = false
        var i = 0
        while i + 2 <= bytes.count {
            let length = Int(bytes[i]), type = bytes[i + 1]
            guard length >= 2, i + length <= bytes.count else { break }
            let d = Array(bytes[i..<(i + length)])
            if type == 0x04, length >= 9 {   // INTERFACE
                inVideoControl = d[5] == 0x0E && d[6] == 0x01
                if inVideoControl, found == nil { found = UVCDescriptors(interface: d[2]) }
            } else if type == 0x24, inVideoControl, length >= 3 {   // CS_INTERFACE
                switch d[2] {
                case 0x02 where length >= 15 && UInt16(d[4]) | UInt16(d[5]) << 8 == 0x0201:   // VC_INPUT_TERMINAL, ITT_CAMERA
                    found?.cameraTerminal = d[3]
                    found?.cameraControls = bitmap(d, at: 15, size: Int(d[14]))
                case 0x05 where length >= 8:   // VC_PROCESSING_UNIT
                    found?.processingUnit = d[3]
                    found?.processingControls = bitmap(d, at: 8, size: Int(d[7]))
                default:
                    break
                }
            }
            i += length
        }
        return found
    }

    private static func bitmap(_ d: [UInt8], at offset: Int, size: Int) -> UInt64 {
        var value: UInt64 = 0
        for k in 0..<min(size, 8) where offset + k < d.count { value |= UInt64(d[offset + k]) << UInt64(8 * k) }
        return value
    }
}

/// A UVC camera's standard controls, through IOKit class requests on the device's default control pipe, the way
/// open tools such as uvc-util do. The device is not opened: the requests go beside the video stream of whoever has
/// it (AVFoundation's UVCAssistant). Not thread-safe: one caller at a time.
public final class UVCCamera: @unchecked Sendable {
    public let locationID: UInt32
    public let descriptors: UVCDescriptors
    private let device: UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface650>?>

    /// The USB location of an AVFoundation camera, from its unique ID: for a USB camera, «0x» and the location ID
    /// (8 hexadecimal digits), then the vendor and product IDs (4 each): `0x1410000012345678` is the device 1234:5678
    /// at location 0x14100000.
    public static func location(ofCamera uniqueID: String) -> (locationID: UInt32, vendor: UInt16, product: UInt16)? {
        guard uniqueID.hasPrefix("0x"), uniqueID.count == 18 else { return nil }
        let hex = uniqueID.dropFirst(2)
        guard let location = UInt32(hex.prefix(8), radix: 16),
              let vendor = UInt16(hex.dropFirst(8).prefix(4), radix: 16),
              let product = UInt16(hex.suffix(4), radix: 16) else { return nil }
        return (location, vendor, product)
    }

    /// Whether a USB device with this vendor and product is connected at this location, read from the I/O Registry
    /// without opening it: a virtual camera that gives itself an ID of a USB camera's shape is not one.
    public static func isConnected(locationID: UInt32, vendor: UInt16, product: UInt16) -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
        else { return false }
        defer { IOObjectRelease(iterator) }
        while case let next = IOIteratorNext(iterator), next != 0 {
            defer { IOObjectRelease(next) }
            func number(_ key: String) -> NSNumber? {
                IORegistryEntryCreateCFProperty(next, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? NSNumber
            }
            guard number("locationID")?.uint32Value == locationID else { continue }
            return number("idVendor")?.uint16Value == vendor && number("idProduct")?.uint16Value == product
        }
        return false
    }

    public init(locationID: UInt32) throws {
        self.locationID = locationID
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
        else { throw UVCError.deviceNotFound }
        defer { IOObjectRelease(iterator) }
        var service: io_service_t = 0
        while case let next = IOIteratorNext(iterator), next != 0 {
            let location = IORegistryEntryCreateCFProperty(next, "locationID" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? NSNumber
            if location?.uint32Value == locationID { service = next; break }
            IOObjectRelease(next)
        }
        guard service != 0 else { throw UVCError.deviceNotFound }
        defer { IOObjectRelease(service) }

        var plugIn: UnsafeMutablePointer<UnsafeMutablePointer<IOCFPlugInInterface>?>?
        var score: Int32 = 0
        guard IOCreatePlugInInterfaceForService(service, Self.deviceUserClientType, Self.plugInInterface, &plugIn, &score)
                == KERN_SUCCESS, let plugIn else { throw UVCError.deviceNotFound }
        defer { _ = plugIn.pointee?.pointee.Release(plugIn) }
        var interface: UnsafeMutablePointer<UnsafeMutablePointer<IOUSBDeviceInterface650>?>?
        let result = withUnsafeMutablePointer(to: &interface) { pointer in
            pointer.withMemoryRebound(to: LPVOID?.self, capacity: 1) {
                plugIn.pointee?.pointee.QueryInterface(plugIn, CFUUIDGetUUIDBytes(Self.deviceInterface650), $0)
            }
        }
        guard result == S_OK, let interface else { throw UVCError.deviceNotFound }
        device = interface

        var configuration: IOUSBConfigurationDescriptorPtr?
        guard interface.pointee?.pointee.GetConfigurationDescriptorPtr(interface, 0, &configuration) == kIOReturnSuccess,
              let configuration else {
            _ = interface.pointee?.pointee.Release(interface)
            throw UVCError.notAVideoDevice
        }
        let total = Int(UInt16(littleEndian: configuration.pointee.wTotalLength))
        let bytes = [UInt8](UnsafeRawBufferPointer(start: UnsafeRawPointer(configuration), count: total))
        guard let parsed = UVCDescriptors.parse(configuration: bytes) else {
            _ = interface.pointee?.pointee.Release(interface)
            throw UVCError.notAVideoDevice
        }
        descriptors = parsed
    }

    deinit {
        _ = device.pointee?.pointee.Release(device)
    }

    public func supports(_ control: UVCControl) -> Bool { descriptors.supports(control) }

    /// Reads a control (GET_CUR, GET_MIN, GET_MAX, GET_RES, GET_INFO or GET_DEF), as an unsigned number.
    public func get(_ control: UVCControl, _ request: UVCRequest = .current) throws -> Int {
        let size = request == .info ? 1 : control.size
        var buffer = [UInt8](repeating: 0, count: size)
        try transfer(control, type: 0xA1, request: request.rawValue, buffer: &buffer)
        var value = 0
        for (k, byte) in buffer.enumerated() { value |= Int(byte) << (8 * k) }
        return value
    }

    /// Writes a control (SET_CUR).
    public func set(_ control: UVCControl, to value: Int) throws {
        var buffer = (0..<control.size).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
        try transfer(control, type: 0x21, request: UVCRequest.setCurrent, buffer: &buffer)
    }

    /// One class request to the camera terminal or the processing unit of the VideoControl interface.
    private func transfer(_ control: UVCControl, type: UInt8, request: UInt8, buffer: inout [UInt8]) throws {
        guard supports(control) else { throw UVCError.unsupported(control) }
        let unit: UInt8
        switch control.unit {
        case .cameraTerminal: unit = descriptors.cameraTerminal ?? 0
        case .processingUnit: unit = descriptors.processingUnit ?? 0
        }
        var request = IOUSBDevRequestTO(
            bmRequestType: type, bRequest: request, wValue: UInt16(control.selector) << 8,
            wIndex: UInt16(unit) << 8 | UInt16(descriptors.interface), wLength: UInt16(buffer.count),
            pData: nil, wLenDone: 0, noDataTimeout: 1000, completionTimeout: 1000)
        let status: IOReturn = buffer.withUnsafeMutableBytes { bytes in
            request.pData = bytes.baseAddress
            return device.pointee?.pointee.DeviceRequestTO(device, &request) ?? kIOReturnNoDevice
        }
        guard status == kIOReturnSuccess else { throw UVCError.request(control, status) }
    }

    // The IOKit UUIDs, which are C macros (IOUSBLib.h, IOCFPlugIn.h).
    private static let deviceUserClientType = CFUUIDGetConstantUUIDWithBytes(
        nil, 0x9D, 0xC7, 0xB7, 0x80, 0x9E, 0xC0, 0x11, 0xD4, 0xA5, 0x4F, 0x00, 0x0A, 0x27, 0x05, 0x28, 0x61)!
    private static let plugInInterface = CFUUIDGetConstantUUIDWithBytes(
        nil, 0xC2, 0x44, 0xE8, 0x58, 0x10, 0x9C, 0x11, 0xD4, 0x91, 0xD4, 0x00, 0x50, 0xE4, 0xC6, 0x42, 0x6F)!
    private static let deviceInterface650 = CFUUIDGetConstantUUIDWithBytes(
        nil, 0x4A, 0xAC, 0x1B, 0x2E, 0x24, 0xC2, 0x47, 0x6A, 0x96, 0x4D, 0x91, 0x33, 0x35, 0x34, 0xF2, 0xCC)!
}
