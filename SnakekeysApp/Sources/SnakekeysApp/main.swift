// Snakekeys — pure SwiftUI app for Razer analog keyboards on Linux (per-key actuation, rapid trigger, snap tap, lighting).
import Foundation
import Observation
import SnakekeysKit
import SwiftUI

// MARK: - Industrial Hardware Palette (carbon chassis, studio gray canvas, acid green, electric cyan, safety orange)

private enum Palette {
    static let canvas = Color(red: 0.067, green: 0.075, blue: 0.086)          // #111316 deep carbon night bg
    static let panel = Color(red: 0.102, green: 0.114, blue: 0.133)           // #1A1D22 elevated dark panel
    static let chassis = Color(red: 0.047, green: 0.055, blue: 0.067)         // #0C0E11 recessed matte chassis
    static let activePill = Color(red: 0.165, green: 0.184, blue: 0.216)      // #2A2F37 selected tab/button surface
    static let keycap = Color(red: 0.125, green: 0.137, blue: 0.157)          // #202328 keycap fill
    static let keycapBorder = Color(red: 0.220, green: 0.239, blue: 0.267)    // #383D44 machined graphite edge
    static let ink = Color(red: 0.918, green: 0.933, blue: 0.949)             // #EAEEF2 crisp light ink
    static let steel = Color(red: 0.557, green: 0.584, blue: 0.620)           // #8E959E secondary steel text
    static let divider = Color(red: 0.196, green: 0.212, blue: 0.239)         // #32363D subtle dark divider
    static let acidGreen = Color(red: 0.420, green: 0.878, blue: 0.122)       // #6BE01F actuation / active
    static let electricCyan = Color(red: 0.000, green: 0.659, blue: 1.000)    // #00A8FF rapid trigger / selection
    static let safetyOrange = Color(red: 1.000, green: 0.478, blue: 0.102)    // #FF7A1A snap tap / locked
}

// MARK: - Hardware Abstraction

struct ProfileData: Sendable {
    var actuation: [Int: KeyActuation] = [:]
    var rapid: [Int: RapidTrigger] = [:]
    var continuous = false
}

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
            ProfileData(
                actuation: try k.actuationTable(slot.target),
                rapid: try k.rapidTriggerTable(slot.target),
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
    func lighting() throws -> LightingEffect? { .staticColor(RGB(0x00, 0xA8, 0xFF)) }
    func brightness() throws -> Int { 100 }
    func setBrightness(_ percent: Int, persist: Bool) throws {}
    func startBlink(_ keys: Set<Int>) throws -> Int? { nil }
    func stepBlink(_ ticket: Int) throws -> Bool { false }
    func stopBlink() throws {}
}

// MARK: - View Model

@Observable
final class SnakekeysModel: @unchecked Sendable {
    enum Section: String, CaseIterable, Identifiable {
        case actuation, rapid, snap, light
        var id: String { rawValue }
        var label: String {
            switch self {
            case .actuation: return "Actuation"
            case .rapid: return "Rapid Trigger"
            case .snap: return "Snap Tap"
            case .light: return "Lighting"
            }
        }
        var accent: Color {
            switch self {
            case .actuation: return Palette.acidGreen
            case .rapid: return Palette.electricCyan
            case .snap: return Palette.safetyOrange
            case .light: return Palette.electricCyan
            }
        }
    }

    static let lightSwatches: [(hex: String, color: Color)] = [
        ("#6BE01F", Palette.acidGreen),
        ("#00A8FF", Palette.electricCyan),
        ("#FF7A1A", Palette.safetyOrange),
        ("#FF3B30", Color(red: 1.0, green: 0.23, blue: 0.19)),
        ("#FFD60A", Color(red: 1.0, green: 0.84, blue: 0.04)),
        ("#00C7BE", Color(red: 0.0, green: 0.78, blue: 0.75)),
        ("#BF5AF2", Color(red: 0.75, green: 0.35, blue: 0.95)),
        ("#FFFFFF", Color.white),
    ]

    static let lightModes: [(id: String, label: String)] = [
        ("wave", "Wave"),
        ("wave2", "Wave Rev"),
        ("spectrum", "Spectrum"),
        ("wheel", "Wheel"),
        ("static", "Static"),
        ("breathing", "Breathing"),
        ("reactive", "Reactive"),
        ("starlight", "Starlight"),
        ("off", "Off"),
    ]

    private let hardware: Hardware
    private let io = DispatchQueue(label: "snakekeys.io")
    private var pollTimer: Timer?

    var model = DeviceModel.huntsmanV3ProTKL
    var slots: [ProfileSlot] = ProfileSlot.all
    var profile = 1
    var active: ProfileSlot?
    var data = ProfileData()
    var selected: Set<Int> = []
    var section: Section = .actuation
    var mm = 1.2
    var rtUp = 0.3
    var rtDown = 0.3
    var snap = SnapTap(enabled: false, first: 0x1F, second: 0x21)
    var swatch = 0
    var lightMode: String?
    var brightness = 100.0
    var status = "Ready"
    var busy = false

    init(hardware: Hardware = RealHardware()) {
        self.hardware = hardware
        detect()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            self?.poll()
        }
    }

    var layout: [LayoutKey] { model.layout }
    var currentSlot: ProfileSlot { slots.first { $0.index == profile } ?? slots[0] }
    var lightLocked: Bool { (active ?? currentSlot).isLocked }

    func keyName(_ i: Int) -> String { model.key(index: i)?.label ?? String(format: "0x%02X", i) }

    var summary: String {
        if section == .light && lightLocked {
            return "Factory Default keeps its own effect. Pick another profile to change it; brightness works here too."
        }
        if section == .light {
            return "Pick a swatch for Static, Breathing, Reactive, and Starlight."
        }
        if section == .snap {
            return "Snap Tap is \(snap.enabled ? "ON" : "OFF"): \(keyName(snap.first)) + \(keyName(snap.second))"
        }
        let slot = currentSlot
        if selected.isEmpty {
            return "Click keys on the deck to select them. \(slot.name)\(slot.isLocked ? " is locked." : ".")"
        }
        let names = layout.filter { selected.contains($0.index) }.map(\.label)
        let list = names.count <= 6 ? names.joined(separator: ", ") : "\(names.count) keys"
        return "\(list) on \(slot.name)\(slot.isLocked ? " (locked)" : "")"
    }

    private func onMain(_ work: @escaping @Sendable () -> Void) {
        DispatchQueue.main.async(execute: work)
    }

    func toggleKey(_ id: Int) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
        blinkSelection()
    }

    func selectAll() {
        selected = Set(model.keyIndices)
        blinkSelection()
    }

    func clearSelection() {
        selected.removeAll()
        blinkSelection()
    }

    func selectProfile(_ index: Int) {
        guard slots.contains(where: { $0.index == index }) else { return }
        profile = index
        busy = true
        status = "Switching keyboard to \(currentSlot.name)…"
        io.async { [self] in
            try? hardware.stopBlink()
            do {
                try hardware.activate(index)
                onMain { [self] in
                    active = slots.first { $0.index == index }
                    load()
                }
            } catch {
                onMain { [self] in
                    busy = false
                    status = "Cannot switch keyboard: \(error)"
                    load()
                }
            }
        }
    }

    func detect() {
        busy = true
        status = "Reading keyboard…"
        io.async { [self] in
            let device: DeviceModel, names: [ProfileSlot], index: Int?
            do {
                device = try hardware.device()
                names = try hardware.profiles()
                index = try hardware.activeIndex()
            } catch {
                onMain { [self] in
                    busy = false
                    status = "Cannot read keyboard: \(error)"
                }
                return
            }
            let snapVal = try? hardware.snapTap()
            let briVal = try? hardware.brightness()
            let lightVal = try? hardware.lighting()
            onMain { [self] in
                apply(lighting: lightVal ?? nil)
                model = device
                if !names.isEmpty { slots = names }
                if let index, let slot = slots.first(where: { $0.index == index }) {
                    active = slot
                    profile = slot.index
                }
                if let snapVal { snap = snapVal }
                if let briVal { brightness = Double(briVal) }
                load()
            }
        }
    }

    func poll() {
        guard !busy else { return }
        io.async { [self] in
            guard let index = try? hardware.activeIndex() else { return }
            let names = try? hardware.profiles()
            onMain { [self] in
                if let names, names != slots { slots = names }
                guard index != active?.index, let slot = slots.first(where: { $0.index == index }) else { return }
                active = slot
                profile = slot.index
                load()
            }
        }
    }

    private func load() {
        let slot = currentSlot
        busy = true
        status = "Reading \(slot.name)…"
        io.async { [self] in
            do {
                let d = try hardware.data(slot)
                onMain { [self] in
                    data = d
                    busy = false
                    let rt = d.rapid.values.filter(\.enabled).count
                    status = "\(slot.name): \(d.actuation.count) keys read, rapid trigger on \(rt)."
                }
            } catch {
                onMain { [self] in
                    busy = false
                    status = "Cannot read keyboard: \(error)"
                }
            }
        }
    }

    private func writable() -> (slot: ProfileSlot, keys: [Int], live: Bool)? {
        let slot = currentSlot
        guard !selected.isEmpty else { status = "Select at least one key."; return nil }
        guard !slot.isLocked else { status = "\(slot.name) is locked; pick another profile."; return nil }
        return (slot, Array(selected).sorted(), slot.index == active?.index)
    }

    func applyActuation() {
        guard let w = writable() else { return }
        let value = (mm * 10).rounded() / 10
        busy = true
        status = "Writing \(w.keys.count) key\(w.keys.count == 1 ? "" : "s")…"
        io.async { [self] in
            do {
                try hardware.writeActuation(w.slot, keys: w.keys, millimetres: value, alsoLive: w.live)
                let d = try hardware.data(w.slot)
                onMain { [self] in
                    data = d
                    busy = false
                    status = String(format: "Set %d key%@ to %.1f mm on %@.", w.keys.count, w.keys.count == 1 ? "" : "s", value, w.slot.name)
                }
            } catch {
                onMain { [self] in busy = false; status = "Write failed: \(error)" }
            }
        }
    }

    func applyRapid(enabled: Bool) {
        guard let w = writable() else { return }
        let up = (rtUp * 10).rounded() / 10
        let down = (rtDown * 10).rounded() / 10
        busy = true
        status = "Writing rapid trigger…"
        io.async { [self] in
            do {
                try hardware.writeRapid(w.slot, keys: w.keys, enabled: enabled, up: up, down: down, alsoLive: w.live)
                let d = try hardware.data(w.slot)
                onMain { [self] in
                    data = d
                    busy = false
                    status = "Rapid trigger \(enabled ? "ON" : "OFF") for \(w.keys.count) key\(w.keys.count == 1 ? "" : "s") on \(w.slot.name)."
                }
            } catch {
                onMain { [self] in busy = false; status = "Write failed: \(error)" }
            }
        }
    }

    func toggleContinuous() {
        let slot = currentSlot
        guard !slot.isLocked else { status = "\(slot.name) is locked; pick another profile."; return }
        let on = !data.continuous
        run("Continuous rapid trigger \(on ? "ON" : "OFF") on \(slot.name).", then: { [self] in data.continuous = on }) { [hardware] in
            try hardware.setContinuous(slot, on: on)
        }
    }

    func setSnapEnabled(_ enabled: Bool) {
        var edited = snap
        edited.enabled = enabled
        let s = edited
        run("Snap Tap \(s.enabled ? "ON" : "OFF").", then: { [self] in snap = s }) { [hardware] in
            try hardware.setSnapTap(s)
        }
    }

    func useSelectedForSnapTap() {
        guard selected.count == 2 else { status = "Select exactly two keys for Snap Tap."; return }
        let keys = layout.filter { selected.contains($0.index) }.sorted { $0.x < $1.x }.map(\.index)
        let s = SnapTap(enabled: true, first: keys[0], second: keys[1])
        run("Snap Tap ON: \(keyName(s.first)) + \(keyName(s.second)).", then: { [self] in snap = s }) { [hardware] in
            try hardware.setSnapTap(s)
        }
    }

    func pickSwatch(_ index: Int) {
        guard Self.lightSwatches.indices.contains(index) else { return }
        swatch = index
        if let last = lightMode, ["static", "breathing", "reactive", "starlight"].contains(last) {
            setLighting(last)
        }
    }

    func setLighting(_ name: String) {
        guard let color = RGB(hex: Self.lightSwatches[swatch].hex) else { return }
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
        run("Lighting set to \(name).") { [hardware] in
            try hardware.stopBlink()
            try hardware.light(effect, persist: true)
        }
    }

    func applyBrightness() {
        let percent = Int(brightness.rounded())
        run("Brightness \(percent)%") { [hardware] in
            try hardware.setBrightness(percent, persist: true)
        }
    }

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
        if let colour, let i = Self.lightSwatches.firstIndex(where: { RGB(hex: $0.hex) == colour }) { swatch = i }
    }

    private func run(_ done: String, then: (@Sendable () -> Void)? = nil, _ work: @escaping @Sendable () throws -> Void) {
        io.async { [self] in
            do {
                try work()
                onMain { [self] in status = done; then?() }
            } catch {
                onMain { [self] in status = "Failed: \(error)" }
            }
        }
    }

    private func blinkSelection() {
        let keys = selected
        io.async { [self] in
            if keys.isEmpty { try? hardware.stopBlink() }
            else if let ticket = (try? hardware.startBlink(keys)) ?? nil { stepBlink(ticket) }
        }
    }

    private func stepBlink(_ ticket: Int, failures: Int = 0) {
        do {
            guard try hardware.stepBlink(ticket) else { return }
            io.asyncAfter(deadline: .now() + 0.02) { [self] in stepBlink(ticket) }
        } catch {
            guard failures < 5 else { return }
            io.asyncAfter(deadline: .now() + 0.5) { [self] in stepBlink(ticket, failures: failures + 1) }
        }
    }
}

// MARK: - SwiftUI Views

struct SnakekeysRootView: View {
    @Bindable var vm: SnakekeysModel

    var body: some View {
        VStack(spacing: 14) {
            headerBar
            profileBar
            keyboardDeck
            controlPanel
            statusBar
        }
        .padding(18)
        .frame(width: 1020, height: 720)
        .background(Palette.canvas)
        .foregroundStyle(Palette.ink)
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Palette.acidGreen)
                    .frame(width: 10, height: 10)
                Text("SNAKEKEYS")
                    .font(.system(size: 16, weight: .bold))
                Text(vm.model.name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.steel)
            }
            Spacer()
            HStack(spacing: 8) {
                Button("Select All") { vm.selectAll() }
                    .buttonStyle(.bordered)
                Button("Clear") { vm.clearSelection() }
                    .buttonStyle(.bordered)
                Button("Reload") { vm.detect() }
                    .buttonStyle(.bordered)
            }
        }
    }

    private var profileBar: some View {
        HStack(spacing: 8) {
            ForEach(vm.slots, id: \.index) { slot in
                let isSelected = slot.index == vm.profile
                Button {
                    vm.selectProfile(slot.index)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(slot.isLocked ? Palette.safetyOrange : (isSelected ? Palette.acidGreen : Palette.steel))
                            .frame(width: 7, height: 7)
                        Text(slot.name)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 10)
                    .background(isSelected ? Palette.activePill : Palette.panel)
                    .foregroundStyle(isSelected ? Color.white : Palette.steel)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var keyboardDeck: some View {
        let unit: CGFloat = 50
        let maxX = vm.layout.map { $0.x + $0.width }.max() ?? 18.25
        let maxY = vm.layout.map { $0.y + 1.0 }.max() ?? 6.2
        let deckW = CGFloat(maxX) * unit + 28
        let deckH = CGFloat(maxY) * unit + 28

        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12)
                .fill(Palette.chassis)
            ForEach(vm.layout, id: \.index) { key in
                keyCapView(key, unit: unit)
                    .offset(x: 14 + CGFloat(key.x) * unit, y: 14 + CGFloat(key.y) * unit)
            }
        }
        .frame(width: deckW, height: deckH)
        .frame(maxWidth: .infinity)
    }

    private func keyCapView(_ key: LayoutKey, unit: CGFloat) -> some View {
        let isSelected = vm.selected.contains(key.index)
        let mmVal = vm.data.actuation[key.index]?.millimetres
        let isRT = vm.data.rapid[key.index]?.enabled ?? false
        let isSnap = vm.snap.enabled && (vm.snap.first == key.index || vm.snap.second == key.index)
        let w = CGFloat(key.width) * unit - 4
        let h = unit - 4
        let barColor: Color = isSnap ? Palette.safetyOrange : (isRT ? Palette.electricCyan : Palette.acidGreen)
        let level = CGFloat(min(1.0, max(0.0, (mmVal ?? 0) / 4.0)))

        return Button {
            vm.toggleKey(key.index)
        } label: {
            ZStack(alignment: .bottomLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(isSelected ? Palette.keycap.opacity(0.95) : Palette.keycap)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(
                                isSelected ? Palette.electricCyan : (isSnap ? Palette.safetyOrange : Palette.keycapBorder),
                                lineWidth: isSelected ? 2 : 1)
                    )
                // Actuation level indicator bar along bottom edge
                RoundedRectangle(cornerRadius: 2)
                    .fill(barColor)
                    .frame(width: max(4, (w - 8) * level), height: 3)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 3)

                VStack(spacing: 1) {
                    Text(key.label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? Palette.electricCyan : Color.white)
                        .lineLimit(1)
                    Text(mmVal.map { String(format: "%.1f", $0) } ?? "–")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(isRT ? Palette.electricCyan : Palette.steel)
                }
                .frame(width: w, height: h - 4)
            }
            .frame(width: w, height: h)
        }
        .buttonStyle(.plain)
    }

    private var controlPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(SnakekeysModel.Section.allCases) { sec in
                    let active = vm.section == sec
                    Button {
                        vm.section = sec
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(active ? sec.accent : Palette.steel.opacity(0.4))
                                .frame(width: 7, height: 7)
                            Text(sec.label)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 12)
                        .background(active ? Palette.activePill : Palette.canvas)
                        .foregroundStyle(active ? Color.white : Palette.steel)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text(vm.summary)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.steel)
                    .lineLimit(1)
            }

            Divider()

            switch vm.section {
            case .actuation:
                actuationControls
            case .rapid:
                rapidControls
            case .snap:
                snapControls
            case .light:
                lightingControls
            }
        }
        .padding(14)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var actuationControls: some View {
        HStack(spacing: 16) {
            Text("Actuation Point")
                .font(.system(size: 13, weight: .medium))
            Slider(value: $vm.mm, in: 0.1...4.0, step: 0.1)
                .frame(width: 280)
            Text(String(format: "%.1f mm", vm.mm))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Palette.acidGreen)
                .frame(width: 60, alignment: .leading)
            Spacer()
            Button("Apply to Selected") { vm.applyActuation() }
                .disabled(vm.currentSlot.isLocked || vm.selected.isEmpty)
                .padding(.vertical, 7)
                .padding(.horizontal, 14)
                .background(vm.currentSlot.isLocked || vm.selected.isEmpty ? Palette.divider : Palette.acidGreen)
                .foregroundStyle(Palette.chassis)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .buttonStyle(.plain)
        }
    }

    private var rapidControls: some View {
        HStack(spacing: 14) {
            Text("Up")
                .font(.system(size: 12, weight: .medium))
            Slider(value: $vm.rtUp, in: 0.1...1.0, step: 0.1)
                .frame(width: 130)
            Text(String(format: "%.1f mm", vm.rtUp))
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 48, alignment: .leading)

            Text("Down")
                .font(.system(size: 12, weight: .medium))
            Slider(value: $vm.rtDown, in: 0.1...1.0, step: 0.1)
                .frame(width: 130)
            Text(String(format: "%.1f mm", vm.rtDown))
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 48, alignment: .leading)

            Spacer()

            Button(vm.data.continuous ? "Continuous: ON" : "Continuous: OFF") { vm.toggleContinuous() }
                .buttonStyle(.bordered)
                .disabled(vm.currentSlot.isLocked)
            Button("Enable RT") { vm.applyRapid(enabled: true) }
                .disabled(vm.currentSlot.isLocked || vm.selected.isEmpty)
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .background(Palette.electricCyan)
                .foregroundStyle(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
            Button("Disable RT") { vm.applyRapid(enabled: false) }
                .buttonStyle(.bordered)
                .disabled(vm.currentSlot.isLocked || vm.selected.isEmpty)
        }
    }

    private var snapControls: some View {
        HStack(spacing: 12) {
            Text("Pair: \(vm.keyName(vm.snap.first)) + \(vm.keyName(vm.snap.second))")
                .font(.system(size: 13, weight: .semibold))
            Spacer()
            Button("Use 2 Selected Keys") { vm.useSelectedForSnapTap() }
                .disabled(vm.selected.count != 2)
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .background(vm.selected.count == 2 ? Palette.safetyOrange : Palette.divider)
                .foregroundStyle(vm.selected.count == 2 ? Color.white : Palette.steel)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .buttonStyle(.plain)
            Button("Turn On") { vm.setSnapEnabled(true) }
                .buttonStyle(.bordered)
            Button("Turn Off") { vm.setSnapEnabled(false) }
                .buttonStyle(.bordered)
        }
    }

    private var lightingControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ForEach(Array(SnakekeysModel.lightSwatches.enumerated()), id: \.offset) { idx, item in
                    Button {
                        vm.pickSwatch(idx)
                    } label: {
                        Circle()
                            .fill(item.color)
                            .frame(width: 22, height: 22)
                            .overlay(
                                Circle()
                                    .stroke(idx == vm.swatch ? Palette.chassis : Palette.divider, lineWidth: idx == vm.swatch ? 2.5 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.lightLocked)
                }
                Spacer()
                Text("Brightness")
                    .font(.system(size: 12, weight: .medium))
                Slider(value: $vm.brightness, in: 0...100, step: 5)
                    .frame(width: 140)
                Text("\(Int(vm.brightness.rounded()))%")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 38, alignment: .leading)
                Button("Set") { vm.applyBrightness() }
                    .buttonStyle(.bordered)
            }
            HStack(spacing: 6) {
                ForEach(SnakekeysModel.lightModes, id: \.id) { mode in
                    let active = vm.lightMode == mode.id
                    Button(mode.label) { vm.setLighting(mode.id) }
                        .disabled(vm.lightLocked)
                        .padding(.vertical, 5)
                        .padding(.horizontal, 10)
                        .background(active ? Palette.chassis : Palette.canvas)
                        .foregroundStyle(active ? Palette.acidGreen : Palette.ink)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .buttonStyle(.plain)
                }
            }
        }
    }

    private var statusBar: some View {
        HStack {
            Text(vm.status)
                .font(.system(size: 12))
                .foregroundStyle(Palette.steel)
            Spacer()
            if vm.busy {
                Text("Working…")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.electricCyan)
            }
        }
    }
}

struct SnakekeysSwiftUIApp: App {
    @State private var vm = SnakekeysModel()

    var body: some Scene {
        WindowGroup("Snakekeys") {
            SnakekeysRootView(vm: vm)
        }
        .windowResizability(.contentSize)
    }
}

MainActor.assumeIsolated {
    _Scenes.drawsDocumentMenuBar = false
    SnakekeysSwiftUIApp.main()
}
