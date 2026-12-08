import Testing
@testable import SnakekeysKit

/// Answers like the keyboard for the lighting commands the blink uses.
private final class Lights: Transport {
    var sent: [Frame] = []
    var effect: [UInt8] = [0, 5, 3, 0, 0, 1, 0x6E, 0xDA, 0xFD]      // colour cycle, as read from the real keyboard
    var refuseFrames = false
    var refuseEffects = false
    var profile: UInt8 = 3
    /// Profile ids whose activation fails.
    var stuck: Set<UInt8> = []
    func exchange(_ request: Frame) throws -> Frame {
        sent.append(request)
        var reply = request
        reply.status = 2
        if request.command == 0x82 { reply.args = effect }
        if request.commandClass == 0x05, request.command == 0x84 { reply.args = [profile, 0] }
        if request.commandClass == 0x05, request.command == 0x04 {
            if stuck.contains(request.args[0]) { reply.status = 4 } else { profile = request.args[0] }
        }
        if request.command == 0x02, refuseEffects { reply.status = 4 }
        if request.command == 0x03, refuseFrames { reply.status = 3 }
        return reply
    }
    /// The arguments of every effect command (0f:02) so far.
    var effects: [[UInt8]] { sent.filter { $0.command == 0x02 }.map(\.args) }
    /// The profile ids switched to so far.
    var switches: [UInt8] { sent.filter { $0.commandClass == 0x05 && $0.command == 0x04 }.map { $0.args[0] } }
    /// The colour the last frames gave one LED.
    func colour(row: Int, column: Int) -> [UInt8] {
        let args = sent.last { $0.command == 0x03 && $0.args[2] == UInt8(row) }!.args
        return Array(args[5 + 3 * column..<8 + 3 * column])
    }
}

private let esc = 0x6E, w = 0x12, space = 0x3D

@Suite struct BlinkTests {
    @Test func everyKeyOfTheLayoutHasAnLEDOfItsOwn() {
        let model = DeviceModel.huntsmanV3ProTKL
        let leds = model.keyIndices.compactMap { model.led(key: $0) }
        #expect(leds.count == model.layout.count)
        #expect(Set(leds.map { $0.row * 100 + $0.column }).count == leds.count)
        // seen to light up on the real keyboard
        #expect(model.led(key: esc) == LED(row: 0, column: 1))
        #expect(model.led(key: w) == LED(row: 2, column: 3))
        #expect(model.led(key: space) == LED(row: 5, column: 7))
    }

    @Test func aBlinkSendsFramesThenShowsThemAndStoresNothing() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        #expect(try blinker.start(keys: [space], on: keyboard, now: 100) != nil)
        let ticket = try #require(blinker.ticket)
        #expect(try blinker.step(ticket, on: keyboard, now: 100))
        let frames = lights.sent.filter { $0.command == 0x03 }
        #expect(frames.count == 6)
        #expect(frames[2].commandClass == 0x0F)
        #expect(Array(frames[2].args.prefix(5)) == [0, 0, 2, 0, 21])
        #expect(frames[2].args.count == 71)
        #expect(lights.effects == [[0, 0, 8, 0, 0, 0]])
        #expect(lights.sent.last?.command == 0x02)          // shown only once the frame is there
        #expect(lights.colour(row: 5, column: 7) == [255, 255, 255])
        #expect(try blinker.step(ticket, on: keyboard, now: 100.5))
        #expect(lights.colour(row: 5, column: 7) == [0, 0, 0])
        #expect(lights.effects.count == 1)
    }

    @Test func theEndSwitchesProfilesAwayAndBackThenSetsTheEffect() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        #expect(try !blinker.step(ticket, on: keyboard, now: KeyBlinker.duration))
        #expect(lights.switches == [4, 3])
        #expect(lights.effects.last == [0, 5, 3, 0, 0, 1, 0x6E, 0xDA, 0xFD])
        #expect(lights.sent.last?.command == 0x02)          // after the switches
        #expect(blinker.ticket == nil)
    }

    @Test func aNewSelectionKeepsTheEffectReadBeforeTheFirst() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        lights.effect = [0, 5, 0, 0, 0, 0]
        let second = try #require(try blinker.start(keys: [w], on: keyboard, now: 1))
        #expect(try !blinker.step(ticket, on: keyboard, now: 1))                 // the first run's steps end here
        #expect(try blinker.step(second, on: keyboard, now: 1))
        #expect(lights.colour(row: 2, column: 3) == [255, 255, 255])
        try blinker.stop(on: keyboard)
        #expect(lights.effects.last == [0, 5, 3, 0, 0, 1, 0x6E, 0xDA, 0xFD])
        #expect(try !blinker.step(second, on: keyboard, now: 1.1))              // a stopped run does nothing more
    }

    @Test func otherKeysKeepAStaticColour() throws {
        let lights = Lights(), blinker = KeyBlinker()
        lights.effect = [0, 5, 1, 0, 0, 1, 10, 20, 30]
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        #expect(lights.colour(row: 2, column: 3) == [10, 20, 30])
    }

    @Test func anEffectThatCannotBePutBackIsLeftAlone() throws {
        let lights = Lights()
        lights.effect = [0, 5, 8, 0, 0, 0]      // a custom frame someone else is showing
        #expect(try KeyBlinker().start(keys: [esc], on: Keyboard(transport: lights), now: 0) == nil)
        #expect(lights.sent.allSatisfy { $0.command == 0x82 })
        lights.effect = [0, 5, 2, 2, 0, 2, 1, 2, 3]      // breathing between two colours
        #expect(try KeyBlinker().start(keys: [esc], on: Keyboard(transport: lights), now: 0) == nil)
    }

    @Test func aRestoreThatFailsIsTriedAgain() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        lights.refuseEffects = true                       // showing the frame gets no good reply, nor does ending it
        #expect(throws: SnakekeysError.self) { _ = try blinker.step(ticket, on: keyboard, now: 0) }
        #expect(blinker.ticket != nil)
        lights.refuseEffects = false
        try blinker.stop(on: keyboard)
        #expect(lights.effects.last == [0, 5, 3, 0, 0, 1, 0x6E, 0xDA, 0xFD])
        #expect(blinker.ticket == nil)
    }

    @Test func aProfileSwitchMidBlinkKeepsTheNewProfilesLighting() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        lights.profile = 5
        lights.effect = [0, 5, 1, 0, 0, 1, 9, 8, 7]
        try blinker.stop(on: keyboard)
        #expect(lights.switches.last == 5)
        #expect(lights.effects.last == [0, 5, 1, 0, 0, 1, 9, 8, 7])
    }

    @Test func aFailedSwitchBackIsRetriedToTheUsersProfile() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        lights.stuck = [3]                                  // the way back fails, leaving the other profile active
        #expect(throws: SnakekeysError.self) { try blinker.stop(on: keyboard) }
        #expect(lights.profile == 4)
        lights.stuck = []
        try blinker.stop(on: keyboard)
        #expect(lights.profile == 3)
        #expect(blinker.ticket == nil)
    }

    @Test func theNextStepRetriesAFailedEnd() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        lights.stuck = [3]
        #expect(throws: SnakekeysError.self) { _ = try blinker.step(ticket, on: keyboard, now: KeyBlinker.duration) }
        lights.stuck = []
        #expect(try !blinker.step(ticket, on: keyboard, now: KeyBlinker.duration + 0.5))
        #expect(lights.profile == 3)
        #expect(blinker.ticket == nil)
    }

    @Test func aRetryDoesNotOverrideAProfilePickedSince() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        lights.stuck = [3]
        #expect(throws: SnakekeysError.self) { try blinker.stop(on: keyboard) }
        lights.stuck = []
        lights.profile = 6                                  // an Fn hotkey
        lights.effect = [0, 5, 1, 0, 0, 1, 9, 8, 7]
        try blinker.stop(on: keyboard)
        #expect(lights.profile == 6)
        #expect(lights.effects.last == [0, 5, 1, 0, 0, 1, 9, 8, 7])
    }

    @Test func aRefusedFrameStillPutsTheEffectBack() throws {
        let lights = Lights(), blinker = KeyBlinker()
        let keyboard = Keyboard(transport: lights)
        let ticket = try #require(try blinker.start(keys: [esc], on: keyboard, now: 0))
        _ = try blinker.step(ticket, on: keyboard, now: 0)
        lights.refuseFrames = true
        #expect(throws: SnakekeysError.self) { _ = try blinker.step(ticket, on: keyboard, now: 0.1) }
        #expect(lights.effects.last == [0, 5, 3, 0, 0, 1, 0x6E, 0xDA, 0xFD])
        #expect(blinker.ticket == nil)
    }
}
