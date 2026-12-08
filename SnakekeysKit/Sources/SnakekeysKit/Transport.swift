#if canImport(Glibc)
import Glibc
#endif
import Foundation

public enum SnakekeysError: Error, CustomStringConvertible, Equatable {
    case deviceNotFound
    case cannotOpen(String)
    case transfer(String)
    case commandFailed(command: String, status: UInt8)
    case invalidArgument(String)
    case locked(String)
    case unexpectedReply(String)

    public var description: String {
        switch self {
        case .deviceNotFound: "no supported Razer keyboard found (supported: \(DeviceModel.supported.map(\.name).joined(separator: ", ")))"
        case .cannotOpen(let m): "cannot open the keyboard: \(m)"
        case .transfer(let m): "USB transfer failed: \(m)"
        case .commandFailed(let c, let s): "keyboard rejected \(c) (status \(s))"
        case .invalidArgument(let m): m
        case .locked(let m): m
        case .unexpectedReply(let m): "unexpected reply: \(m)"
        }
    }
}

/// Anything that can send one request frame and return the keyboard's answer.
public protocol Transport: AnyObject {
    func exchange(_ request: Frame) throws -> Frame
}

/// Talks to the keyboard through Linux usbfs: control transfers on interface 3, no libusb.
public final class USBFSTransport: Transport {
    static let interface: UInt16 = 3
    public let model: DeviceModel

    private let fd: Int32
    private var nextTransaction: UInt8 = 0x40

    /// The `/dev/bus/usb/BBB/DDD` node of the first connected supported keyboard, with its model.
    public static func findNode(models: [DeviceModel] = DeviceModel.supported) -> (node: String, model: DeviceModel)? {
        let base = "/sys/bus/usb/devices"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: base) else { return nil }
        for name in names.sorted() where !name.contains(":") {
            func read(_ f: String) -> String? { try? String(contentsOfFile: "\(base)/\(name)/\(f)", encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
            guard let vendor = read("idVendor"), let product = read("idProduct"),
                  let model = models.first(where: { $0.vendorID == vendor && $0.productID == product }),
                  let bus = read("busnum").flatMap(Int.init), let dev = read("devnum").flatMap(Int.init) else { continue }
            return (String(format: "/dev/bus/usb/%03d/%03d", bus, dev), model)
        }
        return nil
    }

    /// Opens the first supported keyboard, or the device node `path` for a keyboard of `model`.
    public init(path: String? = nil, model: DeviceModel? = nil) throws {
        let node: String
        if let path {
            guard let model else { throw SnakekeysError.invalidArgument("a device path needs the model of the keyboard behind it") }
            node = path
            self.model = model
        } else {
            guard let found = Self.findNode() else { throw SnakekeysError.deviceNotFound }
            node = found.node
            self.model = model ?? found.model
        }
        let fd = open(node, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { throw SnakekeysError.cannotOpen("\(node): \(String(cString: strerror(errno))) (is the udev rule installed?)") }
        var iface = UInt32(Self.interface)
        guard ioctl(fd, UInt(USBDEVFS_CLAIMINTERFACE), &iface) == 0 else {
            let message = String(cString: strerror(errno))
            close(fd)
            throw SnakekeysError.cannotOpen("claiming interface \(Self.interface): \(message)")
        }
        self.fd = fd
    }

    deinit {
        var iface = UInt32(Self.interface)
        _ = ioctl(fd, UInt(USBDEVFS_RELEASEINTERFACE), &iface)
        close(fd)
    }

    private func control(type: UInt8, request: UInt8, value: UInt16, buffer: inout [UInt8]) throws {
        let length = UInt16(buffer.count)
        try buffer.withUnsafeMutableBytes { raw in
            var transfer = usbdevfs_ctrltransfer(
                bRequestType: type, bRequest: request, wValue: value, wIndex: Self.interface,
                wLength: length, timeout: 2000, data: raw.baseAddress)
            let n = ioctl(fd, UInt(USBDEVFS_CONTROL), &transfer)
            guard n >= 0 else { throw SnakekeysError.transfer(String(cString: strerror(errno))) }
        }
    }

    public func exchange(_ request: Frame) throws -> Frame {
        var out = request
        out.transaction = nextTransaction
        nextTransaction = nextTransaction &+ 1
        var bytes = out.encoded()
        try control(type: 0x21, request: 0x09, value: 0x0300, buffer: &bytes)
        for _ in 0..<50 {
            usleep(10_000)
            var reply = [UInt8](repeating: 0, count: Frame.length)
            try control(type: 0xA1, request: 0x01, value: 0x0300, buffer: &reply)
            guard let frame = Frame(decoding: reply) else { throw SnakekeysError.unexpectedReply("short report") }
            // (the keyboard keeps its last answer until it has the next one: only the answer to this request counts)
            let ours = frame.transaction == out.transaction && frame.commandClass == out.commandClass && frame.command == out.command
            if ours, frame.replyStatus != .busy, frame.replyStatus != .new { return frame }
        }
        throw SnakekeysError.transfer("no answer from the keyboard")
    }
}

// usbdevfs constants and struct (linux/usbdevice_fs.h), written out because Glibc does not export them.
struct usbdevfs_ctrltransfer {
    var bRequestType: UInt8
    var bRequest: UInt8
    var wValue: UInt16
    var wIndex: UInt16
    var wLength: UInt16
    var timeout: UInt32
    var data: UnsafeMutableRawPointer?
}
let USBDEVFS_CONTROL: UInt32 = 0xC018_5500        // _IOWR('U', 0, struct usbdevfs_ctrltransfer)
let USBDEVFS_CLAIMINTERFACE: UInt32 = 0x8004_550F // _IOR('U', 15, unsigned int)
let USBDEVFS_RELEASEINTERFACE: UInt32 = 0x8004_5510 // _IOR('U', 16, unsigned int)
