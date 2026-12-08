import Foundation
import Testing
@testable import SnakekeysKit

/// Byte sequences below were seen in usbmon captures of Razer Synapse 4 talking to a real keyboard (the captures are
/// not part of the repository: they hold the keyboard's serial number).
@Suite struct FrameTests {
    @Test func encodesLikeSynapse() {
        // Synapse's write of the spacebar at 2.0 mm (txn 0x0a would differ; the payload and checksum are what matter).
        let args: [UInt8] = [0x00, 0x03, 0x3d, 0x79, 0x92, 0x7f, 0xf8]
        let bytes = Frame(transaction: 0x0a, commandClass: 0x02, command: 0x19, args: args).encoded()
        #expect(bytes.count == 90)
        #expect(Array(bytes[0..<8]) == [0x00, 0x0a, 0x00, 0x00, 0x00, 0x07, 0x02, 0x19])
        #expect(Array(bytes[8..<15]) == args)
        #expect(bytes[88] == bytes[2..<88].reduce(0, ^))
    }

    @Test func checksumOfARealFrame() {
        // A frame Synapse sent: transaction 9, class 2, command 0xA1, arguments 03 00 00 00; its checksum byte was 0xA4.
        let bytes = Frame(transaction: 0x09, commandClass: 0x02, command: 0xA1, args: [3, 0, 0, 0]).encoded()
        #expect(Array(bytes[0..<12]) == [0x00, 0x09, 0, 0, 0, 0x04, 0x02, 0xA1, 0x03, 0, 0, 0])
        #expect(bytes[88] == 0xA4)
        #expect(bytes[89] == 0)
    }

    @Test func replyClaimingMoreArgumentsThanFitIsCut() {
        var raw = [UInt8](repeating: 0, count: 90)
        raw[0] = 2; raw[5] = 126; raw[6] = 2; raw[7] = 0x93   // the keyboard answers some reads with a size of 126
        let frame = Frame(decoding: raw)
        #expect(frame?.args.count == 80)
    }

    @Test func decodesAReply() {
        var raw = [UInt8](repeating: 0, count: 90)
        raw[0] = 2; raw[1] = 0x40; raw[5] = 4; raw[6] = 2; raw[7] = 0xa1
        raw[8...11] = [3, 0, 0x1f, 0x21]
        let frame = Frame(decoding: raw)
        #expect(frame?.replyStatus == .ok)
        #expect(frame?.args == [3, 0, 0x1f, 0x21])
        #expect(frame?.command == 0xa1)
    }

    @Test func rejectsWrongLength() { #expect(Frame(decoding: [1, 2, 3]) == nil) }
}

@Suite struct MillimetreTests {
    @Test func matchesSynapseValues() {
        // 1.2 mm = 0x4CC8, 2.0 mm = 0x7FF8, 3.6 mm = 0xE658, 4.0 mm = 0xFFF0 (all seen on the wire).
        #expect(Millimetres.units(1.2) == 0x4CC8)
        #expect(Millimetres.units(2.0) == 0x7FF8)
        #expect(Millimetres.units(3.6) == 0xE658)
        #expect(Millimetres.units(4.0) == 0xFFF0)
        #expect(KeyActuation(millimetres: 2.0).reset == 0x7992)
        #expect(KeyActuation(millimetres: 4.0).reset == 0xF98A)
    }

    @Test func clampsToTheRange() {
        #expect(Millimetres.units(9) == Millimetres.units(4.0))
        #expect(Millimetres.units(0) == Millimetres.units(0.1))
    }
}

/// A keyboard stand-in that answers like the real one for the commands used.
final class FakeKeyboard: Transport {
    var sent: [Frame] = []
    var tables: [UInt8: [Int: KeyActuation]] = [:]

    func exchange(_ request: Frame) throws -> Frame {
        sent.append(request)
        var reply = request
        reply.status = 2
        switch (request.commandClass, request.command) {
        case (2, 0x8f):
            let start = Int(request.args[2])
            var args: [UInt8] = [0, 1]
            for idx in start..<min(start + 9, 0x1f) { args += [UInt8(idx), 2, 2, 0, UInt8(0x04 + idx), 0, 0, 0] }
            reply.args = args
        case (2, 0x99):
            let t = request.args[1], k = Int(request.args[2])
            let v = tables[t]?[k] ?? KeyActuation(millimetres: 1.2)
            reply.args = [0, t, UInt8(k), UInt8(v.reset >> 8), UInt8(v.reset & 0xff), UInt8(v.actuation >> 8), UInt8(v.actuation & 0xff)]
        case (2, 0x19):
            let t = request.args[1]
            var i = 2
            while i + 5 <= request.args.count {
                let a = request.args
                tables[t, default: [:]][Int(a[i])] = KeyActuation(reset: UInt16(a[i + 1]) << 8 | UInt16(a[i + 2]), actuation: UInt16(a[i + 3]) << 8 | UInt16(a[i + 4]))
                i += 5
            }
        default: break
        }
        return reply
    }
}

@Suite struct KeyboardTests {
    @Test func readsTheKeyMapInPages() throws {
        let kb = Keyboard(transport: FakeKeyboard())
        let map = try kb.keyMap()
        #expect(map.count == 30)
        #expect(map[1] == 0x05)
    }

    @Test func writesOneKeyThenReadsItBack() throws {
        let fake = FakeKeyboard()
        let kb = Keyboard(transport: fake)
        try kb.setActuation(.slot(1), keys: [0x3d], millimetres: 3.0)
        #expect(fake.sent.last?.args == [0, 3, 0x3d, 0xB9, 0x8E, 0xBF, 0xF4])   // 3.0 mm: reset 2.9, actuation 3.0
        let a = try kb.actuation(.slot(1), key: 0x3d)
        #expect(abs(a.millimetres - 3.0) < 0.001)
        // Another key is untouched.
        #expect(abs(try kb.actuation(.slot(1), key: 0x12).millimetres - 1.2) < 0.001)
    }

    @Test func writesManyKeysInSeveralPackets() throws {
        let fake = FakeKeyboard()
        let kb = Keyboard(transport: fake)
        let keys = Array(DeviceModel.huntsmanV3ProTKL.keyIndices.prefix(40))
        try kb.setActuation(.live, keys: keys, millimetres: 2.0)
        let writes = fake.sent.filter { $0.command == 0x19 }
        #expect(writes.count == 3)                       // 15 entries per packet
        #expect(writes.allSatisfy { $0.args.count <= Frame.maxArgs })
        #expect(writes[0].args.prefix(2) == [0, 1])       // target 1 = live table
    }

    @Test func targetCodes() {
        #expect(Target.live.code == 1)
        #expect(Target.slot(0).code == 2)
        #expect(Target.slot(4).code == 6)
    }
}

@Suite struct KeyNameTests {
    @Test func names() {
        #expect(KeyNames.name(usage: 0x2C) == "Space")
        #expect(KeyNames.name(usage: 0x1A) == "W")
        #expect(KeyNames.name(usage: 0x3E) == "F5")
        #expect(KeyNames.index(of: "space", in: [0x3d: 0x2C]) == 0x3d)
    }
}

/// Wire formats of the features, from Synapse captures (rapid trigger, continuous, snap tap) and OpenRazer (lighting).
@Suite struct FeatureTests {
    final class Recorder: Transport {
        var sent: [Frame] = []
        var replies: [UInt8: [UInt8]] = [:]          // command -> reply args
        func exchange(_ request: Frame) throws -> Frame {
            sent.append(request)
            var r = request; r.status = 2
            if let a = replies[request.command] { r.args = a }
            return r
        }
    }

    @Test func rapidTriggerEntryLikeSynapse() throws {
        let rec = Recorder(); let kb = Keyboard(transport: rec)
        // Synapse, spacebar rapid trigger on, 0.3 mm both ways: `3d 01 1332 1332` under `00 <target>`.
        try kb.setRapidTrigger(.slot(4), keys: [0x3d], enabled: true, upMillimetres: 0.3, downMillimetres: 0.3)
        #expect(rec.sent.last?.command == 0x1A)
        #expect(rec.sent.last?.args == [0, 6, 0x3d, 1, 0x13, 0x32, 0x13, 0x32])
    }

    @Test func rapidTriggerSensitivityIsClamped() throws {
        let rec = Recorder(); let kb = Keyboard(transport: rec)
        try kb.setRapidTrigger(.live, keys: [1], enabled: true, upMillimetres: 5, downMillimetres: 0)
        // 1.0 mm = 0x3FFC, 0.1 mm = 0x0666
        #expect(rec.sent.last?.args == [0, 1, 1, 1, 0x3F, 0xFC, 0x06, 0x66])
    }

    @Test func continuousRapidTriggerWritesProfileAndLive() throws {
        let rec = Recorder(); let kb = Keyboard(transport: rec)
        try kb.setContinuousRapidTrigger(true, profile: .slot(4))
        #expect(rec.sent.map(\.args) == [[6, 1], [1, 1]])    // Synapse: `02:20 0601` then `0101`
        #expect(rec.sent.allSatisfy { $0.command == 0x20 })
    }

    @Test func snapTapLikeSynapse() throws {
        let rec = Recorder(); let kb = Keyboard(transport: rec)
        try kb.setSnapTap(SnapTap(enabled: true, first: 0x1f, second: 0x21))   // A and D
        #expect(rec.sent.last?.command == 0x21)
        #expect(rec.sent.last?.args == [6, 1, 0x1f, 0x21])
        rec.replies[0xA1] = [6, 0, 0x1f, 0x21]
        #expect(try kb.snapTap() == SnapTap(enabled: false, first: 0x1f, second: 0x21))
    }

    @Test func lightingEffectBytes() throws {
        // OpenRazer's documented argument layouts, backlight led 0x05.
        #expect(LightingEffect.staticColor(RGB(0xFF, 0, 0xFF)).arguments(persist: false) == [0, 5, 1, 0, 0, 1, 0xFF, 0, 0xFF])
        #expect(LightingEffect.spectrum.arguments(persist: true) == [1, 5, 3, 0, 0, 0])
        #expect(LightingEffect.off.arguments(persist: false) == [0, 5, 0, 0, 0, 0])
        #expect(LightingEffect.wave(reversed: true).arguments(persist: false) == [0, 5, 4, 2, 0x28, 0])   // directions are 1 and 2 on this keyboard (0 is rejected)
        #expect(LightingEffect.wave(reversed: false).arguments(persist: false) == [0, 5, 4, 1, 0x28, 0])
        #expect(LightingEffect.starlight(speed: 2, nil).arguments(persist: false) == [0, 5, 7, 0, 2, 0])
        #expect(RGB(hex: "#E0703F") == RGB(0xE0, 0x70, 0x3F))
    }

    @Test func lightingReadBack() throws {
        // Replies seen from the real keyboard (static blue 0,128,255; reactive green; wave reversed; spectrum).
        #expect(LightingEffect(readBack: [0, 5, 1, 0, 0, 1, 0x00, 0x80, 0xFF]) == .staticColor(RGB(0, 128, 255)))
        #expect(LightingEffect(readBack: [0, 5, 5, 0, 2, 1, 0, 0xFF, 0]) == .reactive(speed: 2, RGB(0, 255, 0)))
        #expect(LightingEffect(readBack: [0, 5, 4, 2, 0x28, 0]) == .wave(reversed: true))
        #expect(LightingEffect(readBack: [0, 5, 3, 0, 0, 0]) == .spectrum)
        #expect(LightingEffect(readBack: [0, 5, 0x0A, 1, 0x28, 0]) == .wheel(reversed: false))
        #expect(LightingEffect(readBack: [0, 5, 9, 0, 0, 0]) == nil)
    }

    @Test func brightnessScales() throws {
        let rec = Recorder(); let kb = Keyboard(transport: rec)
        try kb.setBrightness(100); #expect(rec.sent.last?.args == [0, 5, 255])
        try kb.setBrightness(40, persist: true)
        #expect(rec.sent.suffix(2).map(\.args) == [[0, 5, 102], [1, 5, 102]])   // applied now, then stored
        try kb.setBrightness(50); #expect(rec.sent.last?.args == [0, 5, 127])   // 50 x 2.55 = 127.5, rounded in floating point
        rec.replies[0x84] = [1, 5, 255]
        #expect(try kb.brightness() == 100)
    }
}


@Suite struct SafetyTests {
    final class Quiet: Transport {
        var sent: [Frame] = []
        func exchange(_ request: Frame) throws -> Frame { sent.append(request); var r = request; r.status = 2; return r }
    }

    @Test func unknownKeysAreRefusedAndNothingIsSent() {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        #expect(throws: SnakekeysError.self) { try kb.setActuation(.slot(1), keys: [0x3d, 300], millimetres: 2.0) }
        #expect(throws: SnakekeysError.self) { try kb.setActuation(.slot(1), keys: [-1], millimetres: 2.0) }
        #expect(throws: SnakekeysError.self) { _ = try kb.actuation(.slot(1), key: 0x0E) }   // a slot of the matrix with no key
        #expect(rec.sent.isEmpty)
    }

    @Test func slotsOutsideTheKeyboardAreRefused() {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        #expect(throws: SnakekeysError.self) { try kb.setActuation(.slot(8), keys: [0x3d], millimetres: 2.0) }
        #expect(throws: SnakekeysError.self) { try kb.setActuation(.slot(-1), keys: [0x3d], millimetres: 2.0) }
        #expect(throws: SnakekeysError.self) { try kb.activateProfile(99) }
        #expect(rec.sent.isEmpty)
    }

    @Test func factoryDefaultIsNeverWritten() {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        #expect(throws: SnakekeysError.locked("Factory Default is locked and is not written")) { try kb.setActuation(.slot(0), keys: [0x3d], millimetres: 2.0) }
        #expect(throws: SnakekeysError.self) { try kb.setRapidTrigger(.slot(0), keys: [0x3d], enabled: true, upMillimetres: 0.3, downMillimetres: 0.3) }
        #expect(throws: SnakekeysError.self) { try kb.setContinuousRapidTrigger(true, profile: .slot(0)) }
        #expect(rec.sent.isEmpty)
    }

    @Test func notANumberIsRefused() {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        #expect(throws: SnakekeysError.self) { try kb.setActuation(.slot(1), keys: [0x3d], millimetres: .nan) }
        #expect(throws: SnakekeysError.self) { try kb.setRapidTrigger(.slot(1), keys: [0x3d], enabled: true, upMillimetres: .nan, downMillimetres: 0.3) }
        #expect(Millimetres.units(.nan) == Millimetres.units(0.1))   // never traps
        #expect(rec.sent.isEmpty)
    }

    @Test func snapTapKeysMustExist() {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        #expect(throws: SnakekeysError.self) { try kb.setSnapTap(SnapTap(enabled: true, first: 0x1f, second: 0xEE)) }
        #expect(rec.sent.isEmpty)
    }

    @Test func continuousOnTheLiveTableIsWrittenOnce() throws {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        try kb.setContinuousRapidTrigger(true, profile: .live)
        #expect(rec.sent.count == 1)
    }

    @Test func aFullRapidTriggerFrameFitsTheLimit() throws {
        let rec = Quiet(); let kb = Keyboard(transport: rec)
        let keys = Array(DeviceModel.huntsmanV3ProTKL.keyIndices.prefix(13))
        try kb.setRapidTrigger(.slot(1), keys: keys, enabled: true, upMillimetres: 0.3, downMillimetres: 0.3)
        #expect(rec.sent.count == 1)
        #expect(rec.sent[0].args.count == 80)           // 2 + 13 x 6: exactly the most a frame carries
    }

    @Test func usbfsStructMatchesTheKernel() {
        // struct usbdevfs_ctrltransfer on 64-bit Linux: 24 bytes, data pointer at 16.
        #expect(MemoryLayout<usbdevfs_ctrltransfer>.size == 24)
        #expect(MemoryLayout<usbdevfs_ctrltransfer>.offset(of: \.data) == 16)
        // _IOWR('U', 0, 24 bytes), _IOR('U', 15, unsigned), _IOR('U', 16, unsigned)
        func ioc(dir: UInt32, nr: UInt32, size: UInt32) -> UInt32 { dir << 30 | size << 16 | 0x55 << 8 | nr }
        #expect(USBDEVFS_CONTROL == ioc(dir: 3, nr: 0, size: 24))
        #expect(USBDEVFS_CLAIMINTERFACE == ioc(dir: 2, nr: 15, size: 4))
        #expect(USBDEVFS_RELEASEINTERFACE == ioc(dir: 2, nr: 16, size: 4))
    }
}

@Suite struct ReadTests {
    /// Answers like the keyboard for the reads: profile names and colours, rapid trigger, the key map's paging.
    final class Reader: Transport {
        var answers: [UInt16: [UInt8]] = [:]    // class << 8 | command
        var switched: UInt8 = 2
        func exchange(_ request: Frame) throws -> Frame {
            var r = request; r.status = 2
            let id = UInt16(request.commandClass) << 8 | UInt16(request.command)
            if id == 0x0504 { switched = request.args[0]; return r }          // switch profile
            if id == 0x0584 { r.args = [switched, 0]; return r }               // active profile
            if id == 0x0585 {                                                 // name of a profile
                let pid = request.args[0]
                guard pid == 3 || pid == 7 else { r.status = 3; return r }    // 3: FPS Rapid Trigger; 7: unused (empty name)
                r.args = [pid, 0xFA] + [UInt8](repeating: 9, count: 16) + (pid == 3 ? Array("FPS Rapid Trigger".utf8) : []) + [0, 0]
                return r
            }
            if id == 0x058C { r.args = [request.args[0], 0xEE, 0x4B, 0x3D]; return r }
            if let a = answers[id] { r.args = a }
            return r
        }
    }

    @Test func profilesCarryTheirOwnNamesAndColours() throws {
        let kb = Keyboard(transport: Reader())
        let profiles = try kb.profiles()
        #expect(profiles.count == 1)                          // id 7 has no name, the other ids are refused
        #expect(profiles[0].index == 1)
        #expect(profiles[0].name == "FPS Rapid Trigger")
        #expect(profiles[0].ledColor == "#EE4B3D")
        #expect(profiles[0].hotkey == "Fn+PgUp")
    }

    @Test func switchingProfilesIsCheckedByReadingBack() throws {
        let reader = Reader(); let kb = Keyboard(transport: reader)
        try kb.activateProfile(1)
        #expect(try kb.activeProfileIndex() == 1)
        final class Stuck: Transport {
            func exchange(_ request: Frame) throws -> Frame {
                var r = request; r.status = 2
                if request.command == 0x84 { r.args = [2, 0] }   // always Factory Default
                return r
            }
        }
        #expect(throws: SnakekeysError.self) { try Keyboard(transport: Stuck()).activateProfile(3) }
    }

    @Test func rapidTriggerReadsBack() throws {
        let reader = Reader()
        reader.answers[0x029A] = [0, 3, 0x12, 1, 0x0C, 0xCC, 0x13, 0x32]
        let r = try Keyboard(transport: reader).rapidTrigger(.slot(1), key: 0x12)
        #expect(r.enabled)
        #expect(abs(r.upMillimetres - 0.2) < 0.001)
        #expect(abs(r.downMillimetres - 0.3) < 0.001)
    }

    @Test func aRefusedReadSkipsTheKeyButATransferErrorStops() throws {
        final class Failing: Transport {
            var refuse = true
            func exchange(_ request: Frame) throws -> Frame {
                if !refuse { throw SnakekeysError.transfer("unplugged") }
                var r = request; r.status = 3; return r
            }
        }
        let t = Failing(); let kb = Keyboard(transport: t)
        #expect(try kb.actuationTable(.slot(1)).isEmpty)       // every read refused: no keys, no crash
        t.refuse = false
        #expect(throws: SnakekeysError.transfer("unplugged")) { _ = try kb.actuationTable(.slot(1)) }
    }
}


@Suite struct VersionTests {
    @Test func versionFileAndConstantAgree() throws {
        // Tests/SnakekeysKitTests/<this file> -> the repository root is four folders up.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let file = try String(contentsOf: root.appendingPathComponent("VERSION"), encoding: .utf8)
        #expect(file.trimmingCharacters(in: .whitespacesAndNewlines) == Snakekeys.version)
        #expect(Snakekeys.version.split(separator: ".").count == 3)    // MAJOR.MINOR.PATCH
    }
}
