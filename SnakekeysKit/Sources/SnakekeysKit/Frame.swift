/// One 90-byte Razer report: `status, txn, remaining(2), proto, size, class, cmd, args[80], crc, 0`.
/// Layout confirmed against Synapse captures of a Huntsman V3 Pro TKL (see docs/protocol.md).
public struct Frame: Equatable, Sendable {
    public static let length = 90
    public static let maxArgs = 80

    public var status: UInt8
    public var transaction: UInt8
    public var commandClass: UInt8
    public var command: UInt8
    public var args: [UInt8]

    public init(status: UInt8 = 0, transaction: UInt8 = 0, commandClass: UInt8, command: UInt8, args: [UInt8] = []) {
        precondition(args.count <= Frame.maxArgs, "a frame carries at most \(Frame.maxArgs) argument bytes")
        self.status = status
        self.transaction = transaction
        self.commandClass = commandClass
        self.command = command
        self.args = args
    }

    /// Status byte of a reply.
    public enum Status: UInt8, Sendable {
        case new = 0, busy = 1, ok = 2, failed = 3, timeout = 4, unsupported = 5
    }

    public var replyStatus: Status? { Status(rawValue: status) }

    public func encoded() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: Frame.length)
        bytes[0] = status
        bytes[1] = transaction
        bytes[5] = UInt8(args.count)
        bytes[6] = commandClass
        bytes[7] = command
        for (i, a) in args.enumerated() { bytes[8 + i] = a }
        bytes[88] = Frame.checksum(bytes)
        return bytes
    }

    /// XOR of bytes 2 through 87.
    public static func checksum(_ bytes: [UInt8]) -> UInt8 {
        bytes[2..<88].reduce(0, ^)
    }

    public init?(decoding bytes: [UInt8]) {
        guard bytes.count == Frame.length else { return nil }
        let size = Int(bytes[5])
        // A few replies state a size above the 80 bytes that fit; keep what is there.
        let end = min(8 + size, 88)
        self.init(status: bytes[0], transaction: bytes[1], commandClass: bytes[6], command: bytes[7], args: Array(bytes[8..<end]))
    }
}
