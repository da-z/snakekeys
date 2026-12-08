/// High-level access to a Razer analog keyboard: per-key actuation and rapid trigger tables, profiles, snap tap and lighting.
public final class Keyboard {
    let transport: Transport
    public let model: DeviceModel
    private var cachedKeyMap: [Int: Int]?

    public init(transport: Transport, model: DeviceModel = .huntsmanV3ProTKL) {
        self.transport = transport
        self.model = model
    }

    /// Opens the first supported keyboard on the USB bus.
    public static func open() throws -> Keyboard {
        let usb = try USBFSTransport()
        return Keyboard(transport: usb, model: usb.model)
    }

    // Class 2 commands that were seen on the wire (docs/protocol.md).
    enum Command {
        static let setActuation: UInt8 = 0x19
        static let setRapidTrigger: UInt8 = 0x1A
        static let getActuation: UInt8 = 0x99
        static let getRapidTrigger: UInt8 = 0x9A
        static let keyMap: UInt8 = 0x8F
    }

    /// Class 2 command; the reply's arguments.
    func send2(_ cmd: UInt8, _ args: [UInt8], name: String) throws -> [UInt8] {
        try send(0x02, cmd, args, name: name).args
    }

    func transportExchange(_ frame: Frame) throws -> Frame { try transport.exchange(frame) }

    // Profile slots the keyboard has room for (ids 2...9).
    static let slotRange = 0...7

    /// The table number on the wire, for a table that exists; throws for a slot the keyboard has no room for.
    func code(of target: Target) throws -> UInt8 {
        if case .slot(let n) = target, !Self.slotRange.contains(n) {
            throw SnakekeysError.invalidArgument("profile \(n) does not exist (0 to \(Self.slotRange.upperBound))")
        }
        return target.code
    }

    /// As `code(of:)`, for a table that is about to be written: Factory Default (slot 0) is not written.
    func writableCode(of target: Target) throws -> UInt8 {
        let code = try code(of: target)
        if case .slot(0) = target { throw SnakekeysError.locked("Factory Default is locked and is not written") }
        return code
    }

    func checkKey(_ key: Int) throws {
        guard model.keyIndices.contains(key) else { throw SnakekeysError.invalidArgument("key \(key) is not on the \(model.name)") }
    }

    /// Runs a read that may be refused (a key that is not an actuation key, an unused profile): nil then, while a
    /// failure of the USB transfer itself still throws.
    func ifAnswered<T>(_ read: () throws -> T) throws -> T? {
        do { return try read() } catch SnakekeysError.commandFailed { return nil }
    }

    private func send(_ cls: UInt8, _ cmd: UInt8, _ args: [UInt8], name: String) throws -> Frame {
        let reply = try transport.exchange(Frame(commandClass: cls, command: cmd, args: args))
        guard reply.replyStatus == .ok else { throw SnakekeysError.commandFailed(command: name, status: reply.status) }
        return reply
    }

    public func serial() throws -> String {
        let reply = try send(0x00, 0x82, [0x00], name: "serial")
        return String(decoding: reply.args.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// Key index (as used in the tables) to USB HID usage, read from the keyboard.
    public func keyMap() throws -> [Int: Int] {
        if let cachedKeyMap { return cachedKeyMap }
        var map: [Int: Int] = [:]
        var start = 1
        while start < 0x60 {
            let reply = try send(0x02, Command.keyMap, [0, 1, UInt8(start)], name: "key map")
            var added = 0
            var i = 2
            while i + 8 <= reply.args.count {
                let e = Array(reply.args[i..<i + 8])
                if e[1] == 2, e[2] == 2 { map[Int(e[0])] = Int(e[4]); added += 1 }
                i += 8
            }
            guard added > 0, let last = map.keys.max(), last + 1 > start else { break }
            start = last + 1
        }
        cachedKeyMap = map
        return map
    }

    public func actuation(_ target: Target, key: Int) throws -> KeyActuation {
        try checkKey(key)
        let reply = try send(0x02, Command.getActuation, [0, try code(of: target), UInt8(key), 0, 0, 0, 0], name: "read actuation")
        guard reply.args.count >= 7, reply.args[2] == UInt8(key) else { throw SnakekeysError.unexpectedReply("actuation of key \(key)") }
        let a = reply.args
        return KeyActuation(reset: UInt16(a[3]) << 8 | UInt16(a[4]), actuation: UInt16(a[5]) << 8 | UInt16(a[6]))
    }

    /// Every key of the layout (or just `keys`) of one table.
    public func actuationTable(_ target: Target, keys: [Int]? = nil) throws -> [Int: KeyActuation] {
        var table: [Int: KeyActuation] = [:]
        for key in keys ?? model.keyIndices { if let v = try ifAnswered({ try actuation(target, key: key) }) { table[key] = v } }
        return table
    }

    public func rapidTrigger(_ target: Target, key: Int) throws -> RapidTrigger {
        try checkKey(key)
        let reply = try send(0x02, Command.getRapidTrigger, [0, try code(of: target), UInt8(key), 0, 0, 0, 0, 0], name: "read rapid trigger")
        let a = reply.args
        guard a.count >= 8, a[2] == UInt8(key) else { throw SnakekeysError.unexpectedReply("rapid trigger of key \(key)") }
        return RapidTrigger(enabled: a[3] != 0, up: UInt16(a[4]) << 8 | UInt16(a[5]), down: UInt16(a[6]) << 8 | UInt16(a[7]))
    }

    /// Writes one actuation value to each listed key of a table. Keys not listed keep their value.
    public func setActuation(_ target: Target, keys: [Int], millimetres: Double) throws {
        guard millimetres.isFinite else { throw SnakekeysError.invalidArgument("the actuation point must be a number") }
        let tableCode = try writableCode(of: target)
        try keys.forEach(checkKey)
        let entry = KeyActuation(millimetres: millimetres)
        let perPacket = (Frame.maxArgs - 2) / 5
        for chunk in stride(from: 0, to: keys.count, by: perPacket).map({ Array(keys[$0..<min($0 + perPacket, keys.count)]) }) {
            var args: [UInt8] = [0, tableCode]
            for key in chunk {
                args.append(UInt8(key))
                args += [UInt8(entry.reset >> 8), UInt8(entry.reset & 0xFF), UInt8(entry.actuation >> 8), UInt8(entry.actuation & 0xFF)]
            }
            _ = try send(0x02, Command.setActuation, args, name: "write actuation")
        }
    }

    /// Writes rapid trigger settings for the listed keys. Keys not listed keep theirs.
    public func setRapidTrigger(_ target: Target, _ settings: [Int: RapidTrigger]) throws {
        let tableCode = try writableCode(of: target)
        try settings.keys.forEach(checkKey)
        let perPacket = (Frame.maxArgs - 2) / 6
        let keys = settings.keys.sorted()
        for start in stride(from: 0, to: keys.count, by: perPacket) {
            var args: [UInt8] = [0, tableCode]
            for key in keys[start..<min(start + perPacket, keys.count)] {
                let s = settings[key]!
                args += [UInt8(key), s.enabled ? 1 : 0, UInt8(s.up >> 8), UInt8(s.up & 0xFF), UInt8(s.down >> 8), UInt8(s.down & 0xFF)]
            }
            _ = try send(0x02, Command.setRapidTrigger, args, name: "write rapid trigger")
        }
    }

    public func rapidTriggerTable(_ target: Target, keys: [Int]? = nil) throws -> [Int: RapidTrigger] {
        var table: [Int: RapidTrigger] = [:]
        for key in keys ?? model.keyIndices { if let v = try ifAnswered({ try rapidTrigger(target, key: key) }) { table[key] = v } }
        return table
    }

    /// The profiles stored on the keyboard, with the names and LED colours it holds (a profile renamed in Synapse shows
    /// its new name). `05:85` gives `id, 0xFA, 16-byte GUID, UTF-8 name`, `05:8C` gives `id, r, g, b`; profile 1 is the
    /// last-used Synapse profile and has no name of its own, so the list starts at 2 (= slot 0). Unused ids are skipped.
    public func profiles() throws -> [ProfileSlot] {
        var found: [ProfileSlot] = []
        for id in 2...9 {
            guard let info = try ifAnswered({ try send(0x05, 0x85, [UInt8(id)] + [UInt8](repeating: 0, count: 68), name: "read profile").args }),
                  info.count > 18, info[0] == UInt8(id) else { continue }
            let nameBytes = info[18...].prefix { $0 != 0 }
            guard !nameBytes.isEmpty else { continue }
            let c = try ifAnswered({ try send(0x05, 0x8C, [UInt8(id), 0, 0, 0], name: "read profile colour").args }) ?? []
            let colour = c.count >= 4 ? String(format: "#%02X%02X%02X", c[1], c[2], c[3]) : "#888888"
            let index = id - 2
            found.append(ProfileSlot(
                index: index, name: String(decoding: nameBytes, as: UTF8.self),
                hotkey: index < ProfileSlot.presetHotkeys.count ? ProfileSlot.presetHotkeys[index] : "",
                ledColor: colour, isLocked: index == 0))
        }
        return found
    }

    /// Makes the keyboard run profile `index` (what the Fn hotkeys do): `05:04 <id>` with id = index + 2. Verified by reading `05:84` back.
    public func activateProfile(_ index: Int) throws {
        guard Self.slotRange.contains(index) else { throw SnakekeysError.invalidArgument("profile \(index) does not exist (0 to \(Self.slotRange.upperBound))") }
        _ = try send(0x05, 0x04, [UInt8(index + 2)], name: "switch profile")
        guard try activeProfileIndex() == index else { throw SnakekeysError.unexpectedReply("the keyboard did not switch to profile \(index)") }
    }

    /// The number of the profile the keyboard is running (slot + 2 is its id), read from `05:84`; it changes with the Fn hotkeys.
    public func activeProfileIndex() throws -> Int? {
        let reply = try send(0x05, 0x84, [0, 0], name: "read active profile")
        guard let code = reply.args.first, code >= 2 else { return nil }
        return Int(code) - 2
    }
}
