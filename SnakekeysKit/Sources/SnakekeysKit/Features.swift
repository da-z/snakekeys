// Rapid trigger, snap tap and lighting. Wire formats are in docs/protocol.md; the byte layouts used here were read
// from Synapse captures (rapid trigger, continuous rapid trigger, snap tap) or taken from OpenRazer (lighting).

// MARK: - Rapid trigger

extension Millimetres {
    /// Rapid trigger sensitivity range Synapse offers.
    public static let rapidRange: ClosedRange<Double> = 0.1...1.0
}

// MARK: - Snap tap

/// Snap tap: while both keys are held, the one pressed last wins. `02:21 [6, on, first, second]`, read with `02:a1 [6, 0, 0, 0]`.
public struct SnapTap: Equatable, Sendable {
    public var enabled: Bool
    public var first: Int
    public var second: Int
    public init(enabled: Bool, first: Int, second: Int) {
        self.enabled = enabled; self.first = first; self.second = second
    }
}

// MARK: - Lighting

public struct RGB: Equatable, Sendable {
    public var r: UInt8, g: UInt8, b: UInt8
    public init(_ r: UInt8, _ g: UInt8, _ b: UInt8) { self.r = r; self.g = g; self.b = b }
    public init?(hex: String) {
        let h = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(UInt8(v >> 16 & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v & 0xFF))
    }
}

/// Hardware lighting effects: class 0x0F command 0x02 with `[store, led 0x05, effect, ...]` (OpenRazer's extended matrix
/// effects, which the keyboard accepts: a static colour was seen on the real board).
public enum LightingEffect: Equatable, Sendable {
    case off
    case staticColor(RGB)
    case breathing(RGB?)
    case spectrum
    case wave(reversed: Bool)
    case reactive(speed: Int, RGB)          // speed 1...4
    case starlight(speed: Int, RGB?)        // speed 1...3
    case wheel(reversed: Bool)

    static let led: UInt8 = 0x05            // the backlight

    /// From the arguments `0f:82` answers: `[store, led, effect, direction, speed, colours, r, g, b]` (the colour part only
    /// for effects that take one).
    init?(readBack a: [UInt8]) {
        guard a.count >= 6 else { return nil }
        let colour: RGB? = a.count >= 9 && a[5] >= 1 ? RGB(a[6], a[7], a[8]) : nil
        switch a[2] {
        case 0: self = .off
        case 1: guard let colour else { return nil }; self = .staticColor(colour)
        case 2: self = .breathing(colour)
        case 3: self = .spectrum
        case 4: self = .wave(reversed: a[3] == 2)
        case 5: guard let colour else { return nil }; self = .reactive(speed: Int(a[4]), colour)
        case 7: self = .starlight(speed: Int(a[4]), colour)
        case 0x0A: self = .wheel(reversed: a[3] == 2)
        default: return nil
        }
    }

    func arguments(persist: Bool) -> [UInt8] {
        let head: [UInt8] = [persist ? 1 : 0, Self.led]
        switch self {
        case .off: return head + [0x00, 0, 0, 0]
        case .staticColor(let c): return head + [0x01, 0, 0, 1, c.r, c.g, c.b]
        case .breathing(nil): return head + [0x02, 0, 0, 0]
        case .breathing(let c?): return head + [0x02, 1, 0, 1, c.r, c.g, c.b]
        case .spectrum: return head + [0x03, 0, 0, 0]
        case .wave(let reversed): return head + [0x04, reversed ? 2 : 1, 0x28, 0]     // this keyboard rejects direction 0
        case .reactive(let speed, let c): return head + [0x05, 0, UInt8(min(max(speed, 1), 4)), 1, c.r, c.g, c.b]
        case .starlight(let speed, nil): return head + [0x07, 0, UInt8(min(max(speed, 1), 3)), 0]
        case .starlight(let speed, let c?): return head + [0x07, 0, UInt8(min(max(speed, 1), 3)), 1, c.r, c.g, c.b]
        case .wheel(let reversed): return head + [0x0A, reversed ? 2 : 1, 0x28, 0]
        }
    }
}

// MARK: - Keyboard

extension Keyboard {
    // Rapid trigger -----------------------------------------------------------------------------------------------

    /// Turns rapid trigger on or off for the listed keys of one table, with the given sensitivities (mm).
    /// Keys not listed keep their settings.
    public func setRapidTrigger(_ target: Target, keys: [Int], enabled: Bool, upMillimetres: Double, downMillimetres: Double) throws {
        guard upMillimetres.isFinite, downMillimetres.isFinite else { throw SnakekeysError.invalidArgument("the sensitivities must be numbers") }
        let clamp = { (v: Double) in min(max(v, Millimetres.rapidRange.lowerBound), Millimetres.rapidRange.upperBound) }
        let value = RapidTrigger(enabled: enabled, up: Millimetres.units(clamp(upMillimetres)), down: Millimetres.units(clamp(downMillimetres)))
        try setRapidTrigger(target, Dictionary(uniqueKeysWithValues: keys.map { ($0, value) }))
    }

    /// Continuous rapid trigger is a per-profile flag: `02:20 [table, on]`; Synapse writes the stored profile and the live table.
    public func continuousRapidTrigger(_ target: Target) throws -> Bool {
        let reply = try send2(0xA0, [try code(of: target), 0], name: "read continuous rapid trigger")
        return reply.count >= 2 && reply[1] != 0
    }

    public func setContinuousRapidTrigger(_ on: Bool, profile: Target) throws {
        var targets = [profile]
        if profile != .live { targets.append(.live) }
        for target in targets { _ = try send2(0x20, [try writableCode(of: target), on ? 1 : 0], name: "write continuous rapid trigger") }
    }

    // Snap tap ----------------------------------------------------------------------------------------------------

    public func snapTap() throws -> SnapTap {
        let a = try send2(0xA1, [6, 0, 0, 0], name: "read snap tap")
        guard a.count >= 4, a[0] == 6 else { throw SnakekeysError.unexpectedReply("snap tap") }
        return SnapTap(enabled: a[1] != 0, first: Int(a[2]), second: Int(a[3]))
    }

    public func setSnapTap(_ value: SnapTap) throws {
        try checkKey(value.first)
        try checkKey(value.second)
        _ = try send2(0x21, [6, value.enabled ? 1 : 0, UInt8(value.first), UInt8(value.second)], name: "write snap tap")
    }

    // Lighting ----------------------------------------------------------------------------------------------------

    /// Sets a hardware lighting effect. With `persist`, the keyboard keeps it across unplugging; without, until it is
    /// switched off or another profile loads.
    public func setLighting(_ effect: LightingEffect, persist: Bool = false) throws {
        // (stored alone, a value may not show until the next start: it is sent to apply now, then again to store)
        for store in persist ? [false, true] : [false] {
            let reply = try transportExchange(Frame(commandClass: 0x0F, command: 0x02, args: effect.arguments(persist: store)))
            guard reply.replyStatus == .ok else { throw SnakekeysError.commandFailed(command: "lighting", status: reply.status) }
        }
    }

    /// The lighting effect the keyboard is showing now, read back with `0f:82` (a request of 9 bytes gets the colour too).
    public func lighting() throws -> LightingEffect? {
        let reply = try transportExchange(Frame(commandClass: 0x0F, command: 0x82, args: [0, LightingEffect.led, 0, 0, 0, 0, 0, 0, 0]))
        guard reply.replyStatus == .ok, reply.args.count >= 6 else { throw SnakekeysError.commandFailed(command: "read lighting", status: reply.status) }
        return LightingEffect(readBack: reply.args)
    }

    /// Brightness 0...100 (the keyboard stores 0...255).
    public func brightness() throws -> Int {
        let reply = try transportExchange(Frame(commandClass: 0x0F, command: 0x84, args: [1, LightingEffect.led, 0]))
        guard reply.replyStatus == .ok, reply.args.count >= 3 else { throw SnakekeysError.commandFailed(command: "read brightness", status: reply.status) }
        return Int((Double(reply.args[2]) / 2.55).rounded())
    }

    public func setBrightness(_ percent: Int, persist: Bool = false) throws {
        let value = UInt8((Double(min(max(percent, 0), 100)) * 2.55).rounded())
        for store in persist ? [false, true] : [false] {
            let reply = try transportExchange(Frame(commandClass: 0x0F, command: 0x04, args: [store ? 1 : 0, LightingEffect.led, value]))
            guard reply.replyStatus == .ok else { throw SnakekeysError.commandFailed(command: "brightness", status: reply.status) }
        }
    }
}
