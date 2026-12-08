import Foundation
import Testing
@testable import SnakekeysKit

private func temporaryFolder() throws -> URL {
    // (short: a Unix socket's path has room for about 100 bytes)
    let url = URL(fileURLWithPath: "/tmp/sk-\(UUID().uuidString.prefix(8))")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private let arrived = DispatchSemaphore(value: 0)
    private var tokens: [String] = []
    func add(_ token: String) { lock.lock(); tokens.append(token); lock.unlock(); arrived.signal() }
    func next() -> String? {
        guard arrived.wait(timeout: .now() + 5) == .success else { return nil }
        lock.lock(); defer { lock.unlock() }
        return tokens.removeFirst()
    }
}

@Suite struct SingleInstanceTests {
    @Test func aSecondInstanceIsRefusedAndItsTokenReachesTheFirst() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = try #require(SingleInstance(folder: folder.path, token: ""))
        let received = Received()
        // (asked before the first one listens for it: the request waits)
        #expect(SingleInstance(folder: folder.path, token: "early") == nil)
        first.serve { received.add($0) }
        #expect(received.next() == "early")
        #expect(SingleInstance(folder: folder.path, token: "") == nil)
        #expect(received.next() == "")
        withExtendedLifetime(first) {}
    }

    @Test func theNextInstanceStartsOnceTheFirstIsGone() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        do { _ = try #require(SingleInstance(folder: folder.path, token: "")) }
        #expect(SingleInstance(folder: folder.path, token: "") != nil)
    }
}
