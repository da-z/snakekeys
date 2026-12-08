import Foundation
import SnakekeysKit

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let usage = """
usage: snakekeysctl <command>
  info                          model, serial number and the active profile
  profiles                      the profiles on the keyboard and how their actuation values are spread
  get <slot> [key]              actuation of every key, or of one key (a label such as space, w, F5)
  set <slot> <mm> <key>...      set the actuation point of the listed keys (0.1 - 4.0 mm)
  rapid <slot> get <key>...     read rapid trigger of keys
  rapid <slot> <on|off> <up mm> <down mm> <key>...   rapid trigger for keys (0.1 - 1.0 mm)
  continuous <slot> [on|off]    read or switch continuous rapid trigger of a profile
  snaptap [on|off]              read or switch snap tap
  light <off|spectrum|static #RRGGBB|breathing [#RRGGBB]|wave [reverse]|reactive #RRGGBB|starlight [#RRGGBB]|wheel> [keep]
                                lighting effect; "keep" also stores it on the keyboard
  brightness [0-100] [keep]     read or set the backlight brightness
slot is a profile's number (0 Factory Default, 1 FPS Rapid Trigger, 2 Analog WASD, 3 Racing, 4 High Sensitivity, then
any profile of your own); `profiles` lists them. Snakekeys never writes Factory Default.
"""

func target(_ s: String) -> Target {
    guard let n = Int(s), (0...7).contains(n) else { fail("slot must be 0-7") }
    return .slot(n)
}

nonisolated(unsafe) var layout: [LayoutKey] = TKLLayout.keys

func keyIndex(_ name: String, _ map: [Int: Int]) -> Int? {
    layout.first { $0.label.lowercased() == name.lowercased() }?.index ?? KeyNames.index(of: name, in: map)
}

/// "on" or "off", nothing else: a typo must not switch a feature off.
func onOff(_ word: String) -> Bool {
    switch word { case "on": return true; case "off": return false; default: fail("expected on or off, not \(word)") }
}

func mm(_ v: Double) -> String { String(format: "%.1f", v) }

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage) }
if command == "--version" || command == "version" { print("snakekeysctl \(Snakekeys.version)"); exit(0) }

do {
    let keyboard = try Keyboard.open()
    layout = keyboard.model.layout
    let map = try keyboard.keyMap()
    switch command {
    case "info":
        print("model: \(keyboard.model.name)\nserial: \(try keyboard.serial())")
        let names = try keyboard.profiles()
        if let i = try keyboard.activeProfileIndex() { print("active profile: \(names.first { $0.index == i }?.name ?? "#\(i)")") }
    case "profiles":
        for slot in try keyboard.profiles() {
            let table = try keyboard.actuationTable(slot.target)
            var spread: [Double: Int] = [:]
            for v in table.values { spread[(v.millimetres * 10).rounded() / 10, default: 0] += 1 }
            let text = spread.sorted { $0.key < $1.key }.map { "\(mm($0.key)) mm x\($0.value)" }.joined(separator: ", ")
            print("\(slot.index)  \(slot.name.padding(toLength: 18, withPad: " ", startingAt: 0)) \(slot.hotkey.padding(toLength: 8, withPad: " ", startingAt: 0)) \(text)\(slot.isLocked ? "  (locked)" : "")")
        }
    case "get":
        guard args.count >= 2 else { fail(usage) }
        let t = target(args[1])
        if args.count >= 3 {
            guard let key = keyIndex(args[2], map) else { fail("unknown key \(args[2])") }
            let a = try keyboard.actuation(t, key: key)
            print("\(args[2]): actuation \(mm(a.millimetres)) mm, reset \(mm(a.resetMillimetres)) mm")
        } else {
            for key in layout {
                let a = try keyboard.actuation(t, key: key.index)
                print("\(String(format: "%02x", key.index))  \(key.label.padding(toLength: 10, withPad: " ", startingAt: 0)) \(mm(a.millimetres)) mm")
            }
        }
    case "set":
        guard args.count >= 4, let value = Double(args[2]), Millimetres.range.contains(value) else { fail(usage) }
        let t = target(args[1])
        let keys = args[3...].map { name -> Int in
            guard let k = keyIndex(name, map) else { fail("unknown key \(name)") }
            return k
        }
        try keyboard.setActuation(t, keys: keys, millimetres: value)
        for (name, key) in zip(args[3...], keys) {
            let a = try keyboard.actuation(t, key: key)
            print("\(name): now \(mm(a.millimetres)) mm")
        }
    case "light":
        guard args.count >= 2 else { fail(usage) }
        let keep = args.last == "keep"
        let rest = args.dropFirst().filter { $0 != "keep" }
        func rgb(_ i: Int) -> RGB? { rest.count > i ? RGB(hex: rest[i]) : nil }
        let effect: LightingEffect
        switch rest.first {
        case "off": effect = .off
        case "spectrum", "rainbow": effect = .spectrum
        case "static": guard let c = rgb(1) else { fail("static needs a colour: #RRGGBB") }; effect = .staticColor(c)
        case "breathing": effect = .breathing(rgb(1))
        case "wave": effect = .wave(reversed: rest.contains("reverse"))
        case "reactive": guard let c = rgb(1) else { fail("reactive needs a colour") }; effect = .reactive(speed: 2, c)
        case "starlight": effect = .starlight(speed: 2, rgb(1))
        case "wheel": effect = .wheel(reversed: rest.contains("reverse"))
        default: fail(usage)
        }
        try keyboard.setLighting(effect, persist: keep)
        print("lighting: \(rest.joined(separator: " "))\(keep ? " (kept across unplugging)" : "")")
    case "brightness":
        if let v = args.dropFirst().compactMap(Int.init).first { try keyboard.setBrightness(v, persist: args.last == "keep") }
        print("brightness: \(try keyboard.brightness())%")
    case "snaptap":
        if args.count >= 2 {
            var s = try keyboard.snapTap(); s.enabled = onOff(args[1])
            try keyboard.setSnapTap(s)
        }
        let s = try keyboard.snapTap()
        func name(_ i: Int) -> String { layout.first { $0.index == i }?.label ?? String(format: "0x%02X", i) }
        print("snap tap: \(s.enabled ? "on" : "off"), keys \(name(s.first)) + \(name(s.second))")
    case "rapid":
        guard args.count >= 4 else { fail(usage) }
        let t = target(args[1])
        if args[2] == "get" {
            for name in args[3...] {
                guard let key = keyIndex(name, map) else { fail("unknown key \(name)") }
                let r = try keyboard.rapidTrigger(t, key: key)
                print("\(name): rapid trigger \(r.enabled ? "on" : "off"), up \(mm(r.upMillimetres)) mm, down \(mm(r.downMillimetres)) mm")
            }
            break
        }
        guard args.count >= 6, let up = Double(args[3]), let down = Double(args[4]) else { fail(usage) }
        let keys = args[5...].map { name -> Int in
            guard let k = keyIndex(name, map) else { fail("unknown key \(name)") }
            return k
        }
        try keyboard.setRapidTrigger(t, keys: keys, enabled: onOff(args[2]), upMillimetres: up, downMillimetres: down)
        for (name, key) in zip(args[5...], keys) {
            let r = try keyboard.rapidTrigger(t, key: key)
            print("\(name): rapid trigger \(r.enabled ? "on" : "off"), up \(mm(r.upMillimetres)) mm, down \(mm(r.downMillimetres)) mm")
        }
    case "continuous":
        guard args.count >= 2 else { fail(usage) }
        let t = target(args[1])
        if args.count >= 3 { try keyboard.setContinuousRapidTrigger(onOff(args[2]), profile: t) }
        print("continuous rapid trigger: \(try keyboard.continuousRapidTrigger(t) ? "on" : "off")")
    default:
        fail(usage)
    }
} catch {
    fail("error: \(error)")
}
