/// One key of the board as drawn: its table index (what the actuation commands take), a label and a box in key units.
public struct LayoutKey: Equatable, Sendable, Identifiable {
    public let index: Int
    public let label: String
    public let x: Double
    public let y: Double
    public let width: Double
    public var id: Int { index }
}

/// The ANSI tenkeyless layout, with the table index of each key.
/// The indices follow the keyboard's own matrix (read from its key map, docs/protocol.md): the main block's rows are
/// 14 apart (0x01, 0x10, 0x1E, 0x2C, 0x3A), the navigation cluster's columns 5 apart from 0x4B, and the function row
/// is 0x6E (Esc) and 0x70...0x7E.
public enum TKLLayout {
    public static let keys: [LayoutKey] = build()

    public static let indices: [Int] = keys.map(\.index)

    /// Razer's standard LED grid: the columns used by each row of keys, left to right. Esc, W and Space are checked on
    /// the keyboard.
    static let leds: [Int: LED] = {
        let columns: [[Int]] = [
            [1] + Array(3...17), Array(1...17), Array(1...17), Array(1...12) + [14],
            [1] + Array(3...12) + [14, 16], [1, 2, 3, 7, 11, 14, 15, 16, 17],
        ]
        var out: [Int: LED] = [:]
        for (row, y) in Set(keys.map(\.y)).sorted().enumerated() {
            for (key, column) in zip(keys.filter { $0.y == y }, columns[row]) { out[key.index] = LED(row: row, column: column) }
        }
        return out
    }()

    public static func key(index: Int) -> LayoutKey? { keys.first { $0.index == index } }

    private static func build() -> [LayoutKey] {
        var out: [LayoutKey] = []
        func add(_ index: Int, _ label: String, _ x: Double, _ y: Double, _ w: Double = 1) {
            out.append(LayoutKey(index: index, label: label, x: x, y: y, width: w))
        }
        // Function row
        add(0x6E, "Esc", 0, 0)
        for i in 0..<12 {
            let gap = [0, 0, 0, 0, 0.5, 0.5, 0.5, 0.5, 1, 1, 1, 1][i]
            add(0x70 + i, "F\(i + 1)", 2 + Double(i) + gap, 0)
        }
        add(0x7C, "PrtSc", 15.25, 0); add(0x7D, "ScrLk", 16.25, 0); add(0x7E, "Pause", 17.25, 0)
        // Number row
        add(0x01, "`", 0, 1.5)
        for (i, l) in ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "="].enumerated() { add(0x02 + i, l, 1 + Double(i), 1.5) }
        add(0x0F, "Backspace", 13, 1.5, 2)
        add(0x4B, "Ins", 15.25, 1.5); add(0x50, "Home", 16.25, 1.5); add(0x55, "PgUp", 17.25, 1.5)
        // Top letter row
        add(0x10, "Tab", 0, 2.5, 1.5)
        for (i, l) in ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "[", "]"].enumerated() { add(0x11 + i, l, 1.5 + Double(i), 2.5) }
        add(0x1D, "\\", 13.5, 2.5, 1.5)
        add(0x4C, "Del", 15.25, 2.5); add(0x51, "End", 16.25, 2.5); add(0x56, "PgDn", 17.25, 2.5)
        // Home row
        add(0x1E, "Caps", 0, 3.5, 1.75)
        for (i, l) in ["A", "S", "D", "F", "G", "H", "J", "K", "L", ";", "'"].enumerated() { add(0x1F + i, l, 1.75 + Double(i), 3.5) }
        add(0x2B, "Enter", 12.75, 3.5, 2.25)
        // Bottom letter row
        add(0x2C, "Shift", 0, 4.5, 2.25)
        for (i, l) in ["Z", "X", "C", "V", "B", "N", "M", ",", ".", "/"].enumerated() { add(0x2E + i, l, 2.25 + Double(i), 4.5) }
        add(0x39, "Shift", 12.25, 4.5, 2.75)
        add(0x53, "Up", 16.25, 4.5)
        // Space row
        add(0x3A, "Ctrl", 0, 5.5, 1.25); add(0x3B, "Win", 1.25, 5.5, 1.25); add(0x3C, "Alt", 2.5, 5.5, 1.25)
        add(0x3D, "Space", 3.75, 5.5, 6.25)
        add(0x3E, "Alt", 10, 5.5, 1.25); add(0x40, "Ctrl", 13.75, 5.5, 1.25)
        add(0x4F, "Left", 15.25, 5.5); add(0x54, "Down", 16.25, 5.5); add(0x59, "Right", 17.25, 5.5)
        return out
    }
}
