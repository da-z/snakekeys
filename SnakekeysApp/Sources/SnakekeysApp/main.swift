//   snakekeys                       the window
//   snakekeys --snapshot <folder>  its screen drawn offscreen into PNGs, with sample data; no window, no keyboard
import Foundation
import SnakekeysKit
import Observation
import FreewingKit

// MARK: - The keyboard, or a stand-in for it

/// Everything one profile holds that the screen shows.
struct ProfileData: Sendable {
    var actuation: [Int: KeyActuation] = [:]
    var rapid: [Int: RapidTrigger] = [:]
    var continuous = false
}

/// What the screen needs of the keyboard; blocking, so only ever called off the UI thread.
protocol Hardware: Sendable {
    func device() throws -> DeviceModel
    func profiles() throws -> [ProfileSlot]
    func activeIndex() throws -> Int?
    func activate(_ index: Int) throws
    func data(_ slot: ProfileSlot) throws -> ProfileData
    func writeActuation(_ slot: ProfileSlot, keys: [Int], millimetres: Double, alsoLive: Bool) throws
    func writeRapid(_ slot: ProfileSlot, keys: [Int], enabled: Bool, up: Double, down: Double, alsoLive: Bool) throws
    func setContinuous(_ slot: ProfileSlot, on: Bool) throws
    func snapTap() throws -> SnapTap
    func setSnapTap(_ value: SnapTap) throws
    func light(_ effect: LightingEffect, persist: Bool) throws
    func lighting() throws -> LightingEffect?
    func brightness() throws -> Int
    func setBrightness(_ percent: Int, persist: Bool) throws
    func startBlink(_ keys: Set<Int>) throws -> Int?
    func stepBlink(_ ticket: Int) throws -> Bool
    func stopBlink() throws
}

final class RealHardware: Hardware, @unchecked Sendable {
    private let lock = NSLock()
    private var keyboard: Keyboard?

    private func open() throws -> Keyboard {
        if let keyboard { return keyboard }
        let k = try Keyboard.open()
        keyboard = k
        return k
    }

    private func locked<T>(_ body: (Keyboard) throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        do { return try body(try open()) } catch { keyboard = nil; throw error }
    }

    func device() throws -> DeviceModel { try locked { $0.model } }
    func profiles() throws -> [ProfileSlot] { try locked { try $0.profiles() } }
    func activeIndex() throws -> Int? { try locked { try $0.activeProfileIndex() } }
    func activate(_ index: Int) throws { try locked { try $0.activateProfile(index) } }
    func data(_ slot: ProfileSlot) throws -> ProfileData {
        try locked { k in
            ProfileData(actuation: try k.actuationTable(slot.target), rapid: try k.rapidTriggerTable(slot.target),
                        continuous: (try? k.continuousRapidTrigger(slot.target)) ?? false)
        }
    }
    func writeActuation(_ slot: ProfileSlot, keys: [Int], millimetres: Double, alsoLive: Bool) throws {
        try locked { k in
            try k.setActuation(slot.target, keys: keys, millimetres: millimetres)
            if alsoLive { try k.setActuation(.live, keys: keys, millimetres: millimetres) }
        }
    }
    func writeRapid(_ slot: ProfileSlot, keys: [Int], enabled: Bool, up: Double, down: Double, alsoLive: Bool) throws {
        try locked { k in
            try k.setRapidTrigger(slot.target, keys: keys, enabled: enabled, upMillimetres: up, downMillimetres: down)
            if alsoLive { try k.setRapidTrigger(.live, keys: keys, enabled: enabled, upMillimetres: up, downMillimetres: down) }
        }
    }
    func setContinuous(_ slot: ProfileSlot, on: Bool) throws { try locked { try $0.setContinuousRapidTrigger(on, profile: slot.target) } }
    func snapTap() throws -> SnapTap { try locked { try $0.snapTap() } }
    func setSnapTap(_ value: SnapTap) throws { try locked { try $0.setSnapTap(value) } }
    func light(_ effect: LightingEffect, persist: Bool) throws { try locked { try $0.setLighting(effect, persist: persist) } }
    func lighting() throws -> LightingEffect? { try locked { try $0.lighting() } }
    func brightness() throws -> Int { try locked { try $0.brightness() } }
    func setBrightness(_ percent: Int, persist: Bool) throws { try locked { try $0.setBrightness(percent, persist: persist) } }
    private let blinker = KeyBlinker()
    private var now: Double { ProcessInfo.processInfo.systemUptime }
    func startBlink(_ keys: Set<Int>) throws -> Int? { try locked { try blinker.start(keys: keys, on: $0, now: now) } }
    func stepBlink(_ ticket: Int) throws -> Bool { try locked { try blinker.step(ticket, on: $0, now: now) } }
    func stopBlink() throws { try locked { try blinker.stop(on: $0) } }
}

/// For snapshots and tests: a board where only the spacebar differs.
final class PreviewHardware: Hardware, @unchecked Sendable {
    func device() throws -> DeviceModel { .huntsmanV3ProTKL }
    func profiles() throws -> [ProfileSlot] { ProfileSlot.all }
    func activeIndex() throws -> Int? { 1 }
    func activate(_ index: Int) throws {}
    func data(_ slot: ProfileSlot) throws -> ProfileData {
        var d = ProfileData()
        let base = slot.index < 5 ? [2.0, 1.2, 1.2, 1.2, 0.8][slot.index] : 1.2
        for k in DeviceModel.huntsmanV3ProTKL.keyIndices { d.actuation[k] = KeyActuation(millimetres: base) }
        if slot.index == 1 { d.actuation[0x3D] = KeyActuation(millimetres: 4.0) }
        for k in [0x12, 0x1F, 0x20, 0x21] { d.rapid[k] = RapidTrigger(enabled: true, up: Millimetres.units(0.1), down: Millimetres.units(0.1)) }
        return d
    }
    func writeActuation(_ slot: ProfileSlot, keys: [Int], millimetres: Double, alsoLive: Bool) throws {}
    func writeRapid(_ slot: ProfileSlot, keys: [Int], enabled: Bool, up: Double, down: Double, alsoLive: Bool) throws {}
    func setContinuous(_ slot: ProfileSlot, on: Bool) throws {}
    func snapTap() throws -> SnapTap { SnapTap(enabled: true, first: 0x1F, second: 0x21) }
    func setSnapTap(_ value: SnapTap) throws {}
    func light(_ effect: LightingEffect, persist: Bool) throws {}
    func lighting() throws -> LightingEffect? { .staticColor(RGB(0x0A, 0x84, 0xFF)) }
    func brightness() throws -> Int { 100 }
    func setBrightness(_ percent: Int, persist: Bool) throws {}
    func startBlink(_ keys: Set<Int>) throws -> Int? { nil }
    func stepBlink(_ ticket: Int) throws -> Bool { false }
    func stopBlink() throws {}
}

// MARK: - The screen

@Observable final class SnakekeysScreen: Screen {
    let root = "snakekeys"
    let title = "Snakekeys"

    private let hardware: Hardware
    private let io = DispatchQueue(label: "snakekeys.io")
    /// Runs work on the UI thread (the application's `post`); a snapshot runs it at once.
    var post: (@escaping @Sendable () -> Void) -> Void = { $0() }

    private enum Section: String, CaseIterable {
        case actuation, rapid, snap, light
        var label: String { ["actuation": "Actuation", "rapid": "Rapid Trigger", "snap": "Snap Tap", "light": "Lighting"][rawValue]! }
    }
    private static let palette = ["#FF3B30", "#FF9500", "#FFD60A", "#34C759", "#00C7BE", "#0A84FF", "#BF5AF2", "#FFFFFF"]

    private var model = DeviceModel.huntsmanV3ProTKL
    private var layout: [LayoutKey] { model.layout }
    private var slots: [ProfileSlot] = ProfileSlot.all
    private var profile = 1
    private var active: ProfileSlot?
    private var data = ProfileData()
    private var selected: Set<Int> = []
    private var section = Section.actuation
    private var mm = 1.2
    private var rtUp = 0.3
    private var rtDown = 0.3
    private var snap = SnapTap(enabled: false, first: 0x1F, second: 0x21)
    private var swatch = 5
    private var lightMode: String?
    private var brightness = 100
    private var status = ""
    private var busy = false

    init(hardware: Hardware) { self.hardware = hardware }

    /// The button name and the palette colour of an effect the keyboard reports.
    private func apply(lighting effect: LightingEffect?) {
        guard let effect else { return }
        var colour: RGB?
        switch effect {
        case .off: lightMode = "off"
        case .staticColor(let c): lightMode = "static"; colour = c
        case .breathing(let c): lightMode = "breathing"; colour = c
        case .spectrum: lightMode = "spectrum"
        case .wave(let reversed): lightMode = reversed ? "wave2" : "wave"
        case .reactive(_, let c): lightMode = "reactive"; colour = c
        case .starlight(_, let c): lightMode = "starlight"; colour = c
        case .wheel: lightMode = "wheel"
        }
        if let colour, let i = Self.palette.firstIndex(where: { RGB(hex: $0) == colour }) { swatch = i }
    }

    private var currentSlot: ProfileSlot { slots.first { $0.index == profile } ?? slots[0] }
    private let unit = 50.0
    private let originX = 44.0
    private let originY = 100.0
    private func keyName(_ i: Int) -> String { model.key(index: i)?.label ?? String(format: "0x%02X", i) }

    var state: JSON {
        let gap = 8.0, tabWidth = min(150.0, (912 - gap * Double(slots.count - 1)) / Double(slots.count))
        let profiles = slots.enumerated().map { i, slot in
            JSON.object([
                "label": .string(slot.name), "index": .number(Double(slot.index)), "active": .bool(slot.index == profile),
                "x": .number(44 + Double(i) * (tabWidth + gap)), "w": .number(tabWidth), "color": .string(slot.ledColor),
            ])
        }
        let sections = Section.allCases.enumerated().map { i, s in
            JSON.object(["label": .string(s.label), "index": .number(Double(i)), "active": .bool(s == section),
                         "x": .number(44 + Double(i) * 138), "name": .string(s.rawValue)])
        }
        let keys = layout.map { key in
            let value = data.actuation[key.index]?.millimetres
            return JSON.object([
                "id": .number(Double(key.index)), "label": .string(key.label),
                "sub": .string(value.map { String(format: "%.1f", $0) } ?? "–"),
                "selected": .bool(selected.contains(key.index)), "level": .number((value ?? 0) / 4.0),
                "rt": .bool(data.rapid[key.index]?.enabled ?? false),
                "x": .number(originX + key.x * unit), "y": .number(originY + key.y * unit),
                "w": .number(key.width * unit - 4), "h": .number(unit - 4),
            ])
        }
        let swatches = Self.palette.enumerated().map { i, c in
            JSON.object(["color": .string(c), "index": .number(Double(i)), "picked": .bool(i == swatch), "disabled": .bool(lightLocked), "x": .number(section == .light ? 44 + Double(i) * 40 : -100)])
        }
        var lightOn: [String: JSON] = [:]
        for name in ["wave", "wave2", "spectrum", "wheel", "static", "breathing", "reactive", "starlight", "off"] {
            lightOn["lightOn_" + name] = .bool(lightMode == name)
        }
        let snapText = "Snap Tap is \(snap.enabled ? "on" : "off"): \(keyName(snap.first)) + \(keyName(snap.second))"
        return .object(lightOn.merging([
            "deviceName": .string(model.name), "profiles": .array(profiles), "keys": .array(keys), "sections": .array(sections), "swatches": .array(swatches),
            "section": .string(section.rawValue), "mm": .number(mm), "mmText": .string(String(format: "%.1f mm", mm)),
            "rtUp": .number(rtUp), "rtDown": .number(rtDown),
            "rtUpText": .string(String(format: "%.1f mm", rtUp)), "rtDownText": .string(String(format: "%.1f mm", rtDown)),
            "continuousOn": .bool(data.continuous), "snapText": .string(snapText),
            "bri": .number(Double(brightness) / 10), "briText": .string("\(brightness)%"),
            "summary": .string(summary), "status": .string(status), "busy": .bool(busy), "locked": .bool(currentSlot.isLocked), "lightLocked": .bool(lightLocked),
        ]) { a, _ in a })
    }

    /// The keyboard ignores a new effect while its active profile is Factory Default (brightness still changes).
    private var lightLocked: Bool { (active ?? currentSlot).isLocked }

    private var summary: String {
        if section == .light && lightLocked { return "Factory Default keeps its own effect: pick another profile to change it. Brightness works here too." }
        if section == .light { return "Pick a colour for Static, Breathing, Reactive and Starlight; the rainbow effects use their own colours." }
        if section == .snap { return "" }
        let slot = currentSlot
        if selected.isEmpty { return "Click keys to select them. \(slot.name)" + (slot.isLocked ? " is locked." : ".") }
        let names = layout.filter { selected.contains($0.index) }.map(\.label)
        let list = names.count <= 6 ? names.joined(separator: ", ") : "\(names.count) keys"
        return "\(list) on \(slot.name)" + (slot.isLocked ? " (locked, cannot be changed)" : "")
    }

    func handle(_ command: String, _ params: JSON) -> [ScreenAction] {
        switch command {
        case "profile":
            if let i = params["index"]?.number.map(Int.init), slots.contains(where: { $0.index == i }) { profile = i; switchKeyboard(to: i) }
        case "section":
            if let name = params["name"]?.string, let s = Section(rawValue: name) { section = s }
        case "key":
            if let id = params["id"]?.number.map(Int.init) {
                if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
                blinkSelection()
            }
        case "selectAll": selected = Set(model.keyIndices); blinkSelection()
        case "clear": selected = []; blinkSelection()
        case "reload": detect()
        case "slider": slider(params)
        case "apply": apply()
        case "rtOn": applyRapid(enabled: true)
        case "rtOff": applyRapid(enabled: false)
        case "continuous": toggleContinuous()
        case "snapOn": changeSnap { $0.enabled = true }
        case "snapOff": changeSnap { $0.enabled = false }
        case "snapKeys": useSelectedForSnapTap()
        case "swatch":
            if let i = params["index"]?.number.map(Int.init), Self.palette.indices.contains(i) { swatch = i; if let last = lightMode, ["static", "breathing", "reactive", "starlight"].contains(last) { light(last) } }
        case "light": if let name = params["arg"]?.string { light(name) }
        default: break
        }
        return []
    }

    /// Members the UI wrote itself (a slider's value).
    func wrote(_ patch: JSON) {
        if let v = patch["mm"]?.number { mm = (v * 10).rounded() / 10 }
        if let v = patch["rtUp"]?.number { rtUp = (v * 10).rounded() / 10 }
        if let v = patch["rtDown"]?.number { rtDown = (v * 10).rounded() / 10 }
        if let v = patch["bri"]?.number { brightness = Int((v * 10).rounded()) }
    }

    private func slider(_ params: JSON) {
        guard let name = params["name"]?.string, let v = params["value"]?.number else { return }
        switch name {
        case "actuation": mm = (v * 10).rounded() / 10
        case "rtUp": rtUp = (v * 10).rounded() / 10
        case "rtDown": rtDown = (v * 10).rounded() / 10
        case "brightness":
            brightness = Int((v * 10).rounded())
            let percent = brightness
            run("Brightness \(percent)%") { [hardware] in try hardware.setBrightness(percent, persist: true) }
        default: break
        }
    }

    // MARK: Talking to the keyboard (off the UI thread)

    /// Blinks the selected keys on the keyboard itself. A failure only costs the blink, so it is not reported.
    private func blinkSelection() {
        let keys = selected
        io.async { [self] in
            if keys.isEmpty { try? hardware.stopBlink() }
            else if let ticket = (try? hardware.startBlink(keys)) ?? nil { stepBlink(ticket) }
        }
    }

    /// On the I/O queue: one frame, then the next one after a pause in which other work gets its turn. A failure is
    /// tried again a few times, since the step that ends a blink is what puts the lighting and profile back.
    private func stepBlink(_ ticket: Int, failures: Int = 0) {
        do {
            guard try hardware.stepBlink(ticket) else { return }
            io.asyncAfter(deadline: .now() + 0.02) { [self] in stepBlink(ticket) }
        } catch {
            guard failures < 5 else { return }
            io.asyncAfter(deadline: .now() + 0.5) { [self] in stepBlink(ticket, failures: failures + 1) }
        }
    }

    /// Puts the lighting back before the app ends.
    func endBlink() {
        io.sync { try? hardware.stopBlink() }
    }

    /// Runs `work` on the I/O queue; its outcome goes to the status line. `then` runs on the UI thread after success.
    private func run(_ done: String, then: (@Sendable () -> Void)? = nil, _ work: @escaping @Sendable () throws -> Void) {
        io.async { [self] in
            do {
                try work()
                post { [self] in status = done; then?() }
            } catch {
                post { [self] in status = "Failed: \(error)" }
            }
        }
    }

    /// A click on a tab: the keyboard runs that profile too (as its Fn hotkey would), then its data is shown.
    private func switchKeyboard(to index: Int) {
        busy = true; status = "Switching the keyboard to \(currentSlot.name)…"
        io.async { [self] in
            try? hardware.stopBlink()
            do {
                try hardware.activate(index)
                post { [self] in active = slots.first { $0.index == index }; load() }
            } catch {
                post { [self] in busy = false; status = "Cannot switch the keyboard: \(error)"; load() }
            }
        }
    }

    /// Asks the keyboard which profile it runs (Fn+Home, Fn+PgUp, ... change it behind the app's back) and follows it.
    func poll() {
        guard !busy else { return }
        io.async { [self] in
            guard let index = try? hardware.activeIndex() else { return }
            let names = try? hardware.profiles()
            post { [self] in
                if let names, names != slots { slots = names }
                guard index != active?.index, let slot = slots.first(where: { $0.index == index }) else { return }
                active = slot; profile = slot.index; load()
            }
        }
    }

    /// Finds the profiles and the active one, snap tap and brightness, and shows the active profile.
    func detect() {
        busy = true; status = "Reading the keyboard…"
        io.async { [self] in
            // (the keyboard, its profiles and the active one are needed: without them there is nothing to show)
            let device: DeviceModel, names: [ProfileSlot], index: Int?
            do {
                device = try hardware.device()
                names = try hardware.profiles()
                index = try hardware.activeIndex()
            } catch {
                post { [self] in busy = false; status = "Cannot read the keyboard: \(error)" }
                return
            }
            // (snap tap, lighting and brightness are extras: say so when one cannot be read)
            var unread: [String] = []
            func extra<T>(_ what: String, _ read: () throws -> T) -> T? {
                do { return try read() } catch { unread.append(what); return nil }
            }
            let snap = extra("snap tap") { try hardware.snapTap() }
            let bri = extra("brightness") { try hardware.brightness() }
            let lighting = extra("lighting") { try hardware.lighting() }
            let missing = unread
            post { [self] in
                apply(lighting: lighting ?? nil)
                model = device
                if !names.isEmpty { slots = names }
                if let index, let slot = slots.first(where: { $0.index == index }) { active = slot; profile = slot.index }
                if let snap { self.snap = snap }
                if let bri { brightness = bri }
                load()
                if !missing.isEmpty { status = "Could not read: \(missing.joined(separator: ", "))." }
            }
        }
    }

    private func load() {
        let slot = currentSlot
        busy = true; status = "Reading \(slot.name)…"
        io.async { [self] in
            do {
                let d = try hardware.data(slot)
                post { [self] in
                    data = d; busy = false
                    let rt = d.rapid.values.filter(\.enabled).count
                    status = "\(slot.name): \(d.actuation.count) keys read from the keyboard, rapid trigger on \(rt)."
                }
            } catch {
                post { [self] in busy = false; status = "Cannot read the keyboard: \(error)" }
            }
        }
    }

    /// For a write to a profile: the keys, and whether the keyboard's live table needs it too.
    private func writable() -> (slot: ProfileSlot, keys: [Int], live: Bool)? {
        let slot = currentSlot
        guard !selected.isEmpty else { status = "Select at least one key."; return nil }
        guard !slot.isLocked else { status = "\(slot.name) is locked by the keyboard; pick another profile."; return nil }
        return (slot, Array(selected).sorted(), slot.index == active?.index)
    }

    private func apply() {
        guard let w = writable() else { return }
        let value = mm
        busy = true; status = "Writing \(w.keys.count) key\(w.keys.count == 1 ? "" : "s")…"
        io.async { [self] in
            do {
                try hardware.writeActuation(w.slot, keys: w.keys, millimetres: value, alsoLive: w.live)
                let d = try hardware.data(w.slot)
                post { [self] in
                    data = d; busy = false
                    status = String(format: "Set %d key%@ to %.1f mm on %@.", w.keys.count, w.keys.count == 1 ? "" : "s", value, w.slot.name)
                }
            } catch {
                post { [self] in busy = false; status = "Write failed: \(error)" }
            }
        }
    }

    private func applyRapid(enabled: Bool) {
        guard let w = writable() else { return }
        let up = rtUp, down = rtDown
        busy = true; status = "Writing rapid trigger…"
        io.async { [self] in
            do {
                try hardware.writeRapid(w.slot, keys: w.keys, enabled: enabled, up: up, down: down, alsoLive: w.live)
                let d = try hardware.data(w.slot)
                post { [self] in
                    data = d; busy = false
                    status = "Rapid trigger \(enabled ? "on" : "off") for \(w.keys.count) key\(w.keys.count == 1 ? "" : "s") on \(w.slot.name)."
                }
            } catch {
                post { [self] in busy = false; status = "Write failed: \(error)" }
            }
        }
    }

    private func toggleContinuous() {
        let slot = currentSlot
        guard !slot.isLocked else { status = "\(slot.name) is locked by the keyboard; pick another profile."; return }
        let on = !data.continuous
        run("Continuous rapid trigger \(on ? "on" : "off") on \(slot.name).", then: { [self] in data.continuous = on }) { [hardware] in
            try hardware.setContinuous(slot, on: on)
        }
    }

    private func changeSnap(_ change: (inout SnapTap) -> Void) {
        var edited = snap
        change(&edited)
        let s = edited
        run("Snap Tap \(s.enabled ? "on" : "off").", then: { [self] in snap = s }) { [hardware] in try hardware.setSnapTap(s) }
    }

    private func useSelectedForSnapTap() {
        guard selected.count == 2 else { status = "Select exactly two keys for Snap Tap."; return }
        let keys = layout.filter { selected.contains($0.index) }.sorted { $0.x < $1.x }.map(\.index)
        let s = SnapTap(enabled: true, first: keys[0], second: keys[1])
        run("Snap Tap on: \(keyName(s.first)) + \(keyName(s.second)).", then: { [self] in snap = s }) { [hardware] in try hardware.setSnapTap(s) }
    }

    private func light(_ name: String) {
        guard let color = RGB(hex: Self.palette[swatch]) else { return }
        let effect: LightingEffect
        switch name {
        case "spectrum": effect = .spectrum
        case "static": effect = .staticColor(color)
        case "breathing": effect = .breathing(color)
        case "wave": effect = .wave(reversed: false)
        case "wave2": effect = .wave(reversed: true)
        case "reactive": effect = .reactive(speed: 2, color)
        case "starlight": effect = .starlight(speed: 2, color)
        case "wheel": effect = .wheel(reversed: false)
        default: effect = .off
        }
        lightMode = name
        run("Lighting: \(["spectrum": "colour cycle", "wave": "rainbow wave", "wave2": "rainbow wave (reversed)", "wheel": "rainbow wheel"][name] ?? name).") { [hardware] in
            try hardware.stopBlink()
            try hardware.light(effect, persist: true)
        }
    }

    /// For snapshots: sample state with a few keys selected.
    func preview(selecting keys: [Int], mm value: Double, section s: String = "actuation", profile shown: Int = 1) {
        profile = shown
        data = (try? hardware.data(currentSlot)) ?? ProfileData()
        active = slots.first { $0.index == shown }
        selected = Set(keys); mm = value
        section = Section(rawValue: s) ?? .actuation
        snap = SnapTap(enabled: true, first: 0x1F, second: 0x21)
        apply(lighting: try? hardware.lighting())
        status = "\(currentSlot.name): \(data.actuation.count) keys read from the keyboard, rapid trigger on \(data.rapid.count)."
    }
}

// MARK: - The window

final class SnakekeysApp: ScreenWindowDelegate {
    private let app: Application
    private let resources: UIResources
    private var window: ScreenWindow?
    private var poller: Application.Timer?
    private let size = (width: 1000, height: 700)

    init() throws {
        // (this file is Sources/SnakekeysApp/main.swift: the package's UI folder is two up)
        let package = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let folder = try UIResources.locate("snakekeys", source: package.appendingPathComponent("UI"))
        resources = try UIResources(folder: folder, name: "snakekeys")
        app = try Application(name: "Snakekeys", resources: resources)
        try app.setResizable(false)   // (one fixed layout: the window keeps the size it is opened with)
    }

    private var theme: String { app.environment["dark"]?.bool == false ? "Mode/light" : "Mode/dark" }
    func themes(of screenWindow: ScreenWindow) -> [String] { [theme] }
    func screenWindow(_ screenWindow: ScreenWindow, perform request: AnyHashable, of origin: Screen) {}
    func screenWindowClosed(_ screenWindow: ScreenWindow) { window = nil }

    func run(_ instance: SingleInstance?) throws {
        let screen = SnakekeysScreen(hardware: RealHardware())
        screen.post = { [app] work in _ = app.post(work) }
        window = try ScreenWindow(
            app, showing: screen, width: size.width, height: size.height, bundle: resources.bundle, delegate: self)
        // (opening the app again brings this window forward)
        instance?.serve { [weak app, weak self] token in
            _ = app?.post { [weak self] in _ = self?.window?.window.activate(token) }
        }
        screen.detect()
        poller = try? app.startTimer(ms: 1500, repeats: true) { [weak screen] in screen?.poll() }
        app.run()
        screen.endBlink()
    }

    func snapshot(to folder: URL) throws -> [URL] {
        var shots: [ScreenSnapshot] = []
        for (section, keys, mm) in [("actuation", [0x3D], 3.0), ("rapid", [0x12, 0x1F], 3.0), ("snap", [0x1F, 0x21], 3.0), ("light", [], 3.0)] {
            for mode in ["dark", "light"] where mode == "dark" || section == "actuation" {
                let screen = SnakekeysScreen(hardware: PreviewHardware())
                screen.preview(selecting: keys, mm: mm, section: section)
                shots.append(ScreenSnapshot("snakekeys-\(section)-\(mode)", screen, ["Mode/\(mode)"], size))
            }
        }
        // (Factory Default: what would write to it is disabled)
        for section in ["actuation", "rapid", "light"] {
            let screen = SnakekeysScreen(hardware: PreviewHardware())
            screen.preview(selecting: [0x3D], mm: 2.0, section: section, profile: 0)
            shots.append(ScreenSnapshot("snakekeys-\(section)-locked", screen, ["Mode/dark"], size))
        }
        return try app.snapshots(shots, bundle: resources.bundle, to: folder)
    }
}

do {
    let arguments = Array(CommandLine.arguments.dropFirst())
    if arguments == ["--version"] {
        print("snakekeys \(Snakekeys.version)")
    } else if arguments.isEmpty {
        let environment = ProcessInfo.processInfo.environment
        var instance: SingleInstance?
        if let folder = environment["XDG_RUNTIME_DIR"] {
            instance = SingleInstance(folder: folder, token: environment["XDG_ACTIVATION_TOKEN"] ?? "")
            if instance == nil {
                FileHandle.standardError.write(Data("snakekeys: already running\n".utf8))
                exit(0)
            }
        }
        try SnakekeysApp().run(instance)
    } else if arguments.count == 2, arguments[0] == "--snapshot" {
        for file in try SnakekeysApp().snapshot(to: URL(fileURLWithPath: arguments[1])) { print(file.path) }
    } else {
        FileHandle.standardError.write(Data("usage: snakekeys [--version | --snapshot <folder>]\n".utf8))
        exit(2)
    }
} catch {
    FileHandle.standardError.write(Data("snakekeys: \(error)\n".utf8))
    exit(1)
}
