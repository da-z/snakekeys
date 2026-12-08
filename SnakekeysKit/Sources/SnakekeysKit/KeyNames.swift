/// Names for USB HID keyboard usages (page 0x07), as the key map reports them.
public enum KeyNames {
    public static func name(usage: Int) -> String {
        switch usage {
        case 0x04...0x1D: return String(UnicodeScalar(UInt8(0x41 + usage - 0x04)))
        case 0x1E...0x26: return String(usage - 0x1E + 1)
        case 0x27: return "0"
        case 0x3A...0x45: return "F\(usage - 0x3A + 1)"
        default: return table[usage] ?? String(format: "0x%02X", usage)
        }
    }

    /// A key's index in the keyboard's tables from a name such as "space", "w" or "F5", using the live key map.
    public static func index(of name: String, in keyMap: [Int: Int]) -> Int? {
        let wanted = name.lowercased()
        return keyMap.first { self.name(usage: $0.value).lowercased() == wanted }?.key
    }

    private static let table: [Int: String] = [
        0x28: "Enter", 0x29: "Esc", 0x2A: "Backspace", 0x2B: "Tab", 0x2C: "Space", 0x2D: "-", 0x2E: "=",
        0x2F: "[", 0x30: "]", 0x31: "\\", 0x32: "#", 0x33: ";", 0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".",
        0x38: "/", 0x39: "Caps", 0x46: "PrtSc", 0x47: "ScrLk", 0x48: "Pause", 0x49: "Ins", 0x4A: "Home",
        0x4B: "PgUp", 0x4C: "Del", 0x4D: "End", 0x4E: "PgDn", 0x4F: "Right", 0x50: "Left", 0x51: "Down",
        0x52: "Up", 0x64: "ISO \\", 0x65: "Menu", 0xE0: "LCtrl", 0xE1: "LShift", 0xE2: "LAlt", 0xE3: "LWin",
        0xE4: "RCtrl", 0xE5: "RShift", 0xE6: "RAlt", 0xE7: "RWin",
    ]
}
