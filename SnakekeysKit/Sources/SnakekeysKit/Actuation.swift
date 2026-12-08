/// Actuation distances are stored as millimetres x 16380 in a big-endian 16-bit field.
public enum Millimetres {
    public static let unitsPerMillimetre = 16380.0
    /// Distance between the reset point and the actuation point that Synapse always writes (0.1 mm).
    public static let hysteresis: UInt16 = 1638
    public static let range: ClosedRange<Double> = 0.1...4.0

    public static func units(_ mm: Double) -> UInt16 {
        guard mm.isFinite else { return UInt16((range.lowerBound * unitsPerMillimetre).rounded()) }   // (not a number: the smallest)
        return UInt16((min(max(mm, range.lowerBound), range.upperBound) * unitsPerMillimetre).rounded())
    }
    public static func value(_ units: UInt16) -> Double { Double(units) / unitsPerMillimetre }
}

/// Where a table lives: a profile stored on the keyboard (slot 0 is the locked Factory Default), or the "live" table
/// (target 1) that Synapse writes next to the stored one. The live table is not what the keys use: the keyboard runs the
/// stored table of its active profile, so write the stored slot.
public enum Target: Hashable, Sendable {
    case live
    case slot(Int)          // 0 = Factory Default ... 4 = High Sensitivity

    public var code: UInt8 {
        switch self {
        case .live: 1
        case .slot(let n): UInt8(truncatingIfNeeded: n + 2)   // (Keyboard checks the slot is 0...7 before it sends)
        }
    }
}

public struct ProfileSlot: Hashable, Sendable, Identifiable {
    public let index: Int
    public let name: String
    public let hotkey: String
    /// The colour of the keyboard's profile LED while this profile runs (Razer's manual), as RGB hex.
    public let ledColor: String
    public let isLocked: Bool
    public var id: Int { index }
    public var target: Target { .slot(index) }

    public init(index: Int, name: String, hotkey: String, ledColor: String, isLocked: Bool) {
        self.index = index; self.name = name; self.hotkey = hotkey; self.ledColor = ledColor; self.isLocked = isLocked
    }

    /// Hotkeys of the five presets; a profile of another number has none.
    public static let presetHotkeys = ["Fn+Home", "Fn+PgUp", "Fn+Del", "Fn+End", "Fn+PgDn"]

    public static let all: [ProfileSlot] = [
        ProfileSlot(index: 0, name: "Factory Default", hotkey: "Fn+Home", ledColor: "#3FC15A", isLocked: true),
        ProfileSlot(index: 1, name: "FPS Rapid Trigger", hotkey: "Fn+PgUp", ledColor: "#EE4B3D", isLocked: false),
        ProfileSlot(index: 2, name: "Analog WASD", hotkey: "Fn+Del", ledColor: "#3B7DFF", isLocked: false),
        ProfileSlot(index: 3, name: "Racing", hotkey: "Fn+End", ledColor: "#F1C232", isLocked: false),
        ProfileSlot(index: 4, name: "High Sensitivity", hotkey: "Fn+PgDn", ledColor: "#31C9D6", isLocked: false),
    ]
}

public struct KeyActuation: Hashable, Sendable {
    public var reset: UInt16
    public var actuation: UInt16
    public var millimetres: Double { Millimetres.value(actuation) }
    public var resetMillimetres: Double { Millimetres.value(reset) }

    public init(reset: UInt16, actuation: UInt16) {
        self.reset = reset
        self.actuation = actuation
    }
    public init(millimetres: Double) {
        let a = Millimetres.units(millimetres)
        self.init(reset: a > Millimetres.hysteresis ? a - Millimetres.hysteresis : 0, actuation: a)
    }
}

public struct RapidTrigger: Equatable, Sendable {
    public var enabled: Bool
    public var up: UInt16
    public var down: UInt16
    public var upMillimetres: Double { Millimetres.value(up) }
    public var downMillimetres: Double { Millimetres.value(down) }

    public init(enabled: Bool, up: UInt16, down: UInt16) { self.enabled = enabled; self.up = up; self.down = down }
}
