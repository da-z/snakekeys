// Blinking keys white, to show on the board which ones are selected. The keyboard shows either one of its own effects
// or a frame sent to it, never both, so while keys blink the other keys get an imitation of the effect.
import Foundation

/// Where a key's light is in the keyboard's LED grid.
public struct LED: Equatable, Sendable {
    public let row: Int
    public let column: Int
    public init(row: Int, column: Int) { self.row = row; self.column = column }
}

enum LEDGrid {
    static let rows = 6
    static let columns = 22
}

extension Keyboard {
    /// One row of the custom frame (`0f:03`); it is not visible before `showFrame`.
    func writeFrame(row: Int, _ colours: [RGB]) throws {
        let bytes = colours.flatMap { [$0.r, $0.g, $0.b] }
        try light(0x03, [0, 0, UInt8(row), 0, UInt8(colours.count - 1)] + bytes, name: "write frame")
    }

    /// Shows the custom frame instead of the effect. Nothing is stored.
    func showFrame() throws { try light(0x02, [0, 0, 0x08, 0, 0, 0], name: "show frame") }

    /// The current effect, and the `0f:02` arguments that bring back exactly what the keyboard reports (speed and colour
    /// included). Nil for an effect that cannot be put back: one this library does not know, or one with two colours,
    /// which a read of this size does not return whole.
    func restorableLighting() throws -> (effect: LightingEffect, arguments: [UInt8])? {
        let reply = try transportExchange(Frame(commandClass: 0x0F, command: 0x82, args: [0, LightingEffect.led, 0, 0, 0, 0, 0, 0, 0]))
        guard reply.replyStatus == .ok, reply.args.count >= 6 else { throw SnakekeysError.commandFailed(command: "read lighting", status: reply.status) }
        let colours = Int(reply.args[5]), length = 6 + 3 * colours
        guard colours <= 1, reply.args.count >= length, let effect = LightingEffect(readBack: reply.args) else { return nil }
        return (effect, [0, LightingEffect.led] + reply.args[2..<length])
    }

    /// Ends the custom frame by switching to another profile and back to `profile`, then sets the effect again. Setting
    /// an effect alone is accepted and read back, but the keys often keep the frame; a profile switch always ended it.
    func endFrame(returningTo profile: Int, restoring arguments: [UInt8]) throws {
        do {
            try activateProfile(Self.detour(from: profile))
        } catch {
            try? activateProfile(profile)
            throw error
        }
        try activateProfile(profile)
        try light(0x02, arguments, name: "lighting")
    }

    /// The profile `endFrame` switches to on its way back to `profile`.
    static func detour(from profile: Int) -> Int { profile == 1 ? 2 : 1 }

    private func light(_ command: UInt8, _ arguments: [UInt8], name: String) throws {
        let reply = try transportExchange(Frame(commandClass: 0x0F, command: command, args: arguments))
        guard reply.replyStatus == .ok else { throw SnakekeysError.commandFailed(command: name, status: reply.status) }
    }
}

/// Blinks a set of keys three times, one frame per `step`, then puts the lighting effect back. Not thread safe: use it
/// from the queue that talks to the keyboard.
public final class KeyBlinker {
    private static let period = 0.7, lit = 0.4
    public static let duration = 3 * period

    private struct Run {
        var ticket: Int
        let effect: LightingEffect
        var restore: [UInt8]
        let profile: Int
        var returnTo: Int?
        var keys: Set<Int>
        var start: Double
        var shown = false
    }
    private var run: Run?
    private var tickets = 0

    public init() {}

    /// The run in progress, if any.
    public var ticket: Int? { run?.ticket }

    /// Starts blinking `keys` and returns the ticket to call `step` with; an earlier ticket stops working. Nil when the
    /// lighting could not be put back afterwards (then nothing is done). A run that has not ended yet keeps the
    /// effect it saved, since what the keyboard shows now is the frame.
    public func start(keys: Set<Int>, on keyboard: Keyboard, now: Double) throws -> Int? {
        tickets += 1
        if run != nil {
            run?.ticket = tickets
            run?.keys = keys
            run?.start = now
        } else {
            guard let lighting = try keyboard.restorableLighting(), let profile = try keyboard.activeProfileIndex() else { return nil }
            run = Run(ticket: tickets, effect: lighting.effect, restore: lighting.arguments, profile: profile, keys: keys, start: now)
        }
        return tickets
    }

    /// Draws the frame of this moment. False once the run is over, which also puts the effect back.
    public func step(_ ticket: Int, on keyboard: Keyboard, now: Double) throws -> Bool {
        guard let current = run, current.ticket == ticket else { return false }
        let elapsed = now - current.start
        guard elapsed < Self.duration else {
            try stop(on: keyboard)
            return false
        }
        do {
            let on = elapsed.truncatingRemainder(dividingBy: Self.period) < Self.lit
            let blinking = Set(current.keys.compactMap { keyboard.model.led(key: $0) }.map { $0.row * LEDGrid.columns + $0.column })
            for row in 0..<LEDGrid.rows {
                try keyboard.writeFrame(row: row, (0..<LEDGrid.columns).map { column in
                    if blinking.contains(row * LEDGrid.columns + column) { return on ? RGB(255, 255, 255) : RGB(0, 0, 0) }
                    return Self.imitation(of: current.effect, column: column, now: now)
                })
            }
            if !current.shown {
                run?.shown = true  // (before the command: it may take effect even when its reply is lost)
                try keyboard.showFrame()
            }
        } catch {
            try? stop(on: keyboard)
            throw error
        }
        return true
    }

    /// Ends a run early and puts the effect back; does nothing without one. When that fails the run is kept, so that a
    /// later call tries again.
    public func stop(on keyboard: Keyboard) throws {
        guard let current = run else { return }
        if current.shown {
            let origin = current.returnTo ?? current.profile
            var home = origin, restore = current.restore
            // (an Fn hotkey or a profile click may have switched meanwhile: then that profile and its effect are the ones
            // wanted. After a failed switch back, finding the detour profile active is this class's own doing.)
            if let active = try keyboard.activeProfileIndex(), active != origin,
               current.returnTo == nil || active != Keyboard.detour(from: origin) {
                home = active
                restore = try keyboard.restorableLighting()?.arguments ?? restore
            }
            // (kept while switching: a retry after a failure must not take the other profile for the user's)
            run?.returnTo = home
            run?.restore = restore
            try keyboard.endFrame(returningTo: home, restoring: restore)
        }
        run = nil
    }

    private static func imitation(of effect: LightingEffect, column: Int, now: Double) -> RGB {
        let across = Double(column) / Double(LEDGrid.columns)
        switch effect {
        case .off: return RGB(0, 0, 0)
        case .staticColor(let c), .reactive(_, let c): return c
        case .breathing(let c), .starlight(_, let c): return c ?? hue(now / 10)
        case .spectrum: return hue(now / 10)
        case .wave(let reversed), .wheel(let reversed): return hue(now / 5 + (reversed ? across : -across))
        }
    }

    /// A fully saturated colour; `turns` goes once round the colour wheel per unit.
    private static func hue(_ turns: Double) -> RGB {
        let h = (turns - turns.rounded(.down)) * 6
        func channel(_ offset: Double) -> UInt8 {
            let k = (offset + h).truncatingRemainder(dividingBy: 6)
            return UInt8((255 * (1 - max(0, min(k, 4 - k, 1)))).rounded())
        }
        return RGB(channel(5), channel(3), channel(1))
    }
}
