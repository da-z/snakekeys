// One running app per user: only one program can hold the keyboard, so a second copy could do nothing with it.
import Foundation
#if canImport(Glibc)
import Glibc
private let streamSocket = Int32(SOCK_STREAM.rawValue)
#elseif canImport(Musl)
import Musl
private let streamSocket = SOCK_STREAM
#endif

/// Holds a lock file while it lives; the kernel drops the lock however the process ends, so none is ever left behind.
/// A later instance hands its desktop activation token to the first one over a socket beside the lock.
public final class SingleInstance {
    private let lock: Int32
    private let listener: Int32

    /// Nil when another instance already runs in `folder`; that one has then been sent `token`.
    public init?(folder: String, token: String) {
        let socketPath = folder + "/snakekeys.sock"
        let file = open(folder + "/snakekeys.lock", O_RDWR | O_CREAT | O_CLOEXEC, mode_t(0o600))
        // (a lock file that cannot be made must not keep the app from starting)
        if file >= 0, flock(file, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK {
            close(file)
            Self.send(token, to: socketPath)
            return nil
        }
        lock = file
        unlink(socketPath)
        let server = socket(AF_UNIX, streamSocket, 0)
        _ = fcntl(server, F_SETFD, FD_CLOEXEC)
        let bound = Self.withAddress(socketPath) { bind(server, $0, $1) == 0 }
        if bound { _ = listen(server, 4) }
        listener = server
    }

    /// Calls `handler` (on a thread of its own) with the token of each later instance.
    public func serve(_ handler: @escaping @Sendable (String) -> Void) {
        let server = listener
        Thread.detachNewThread {
            while true {
                let client = accept(server, nil, nil)
                if client < 0 {
                    if errno == EINTR { continue }
                    return
                }
                var wait = timeval(tv_sec: 1, tv_usec: 0)
                setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                var message: [UInt8] = []
                var buffer = [UInt8](repeating: 0, count: 512)
                while message.count < 4096 {
                    let n = read(client, &buffer, buffer.count)
                    if n <= 0 { break }
                    message += buffer[0..<n]
                }
                close(client)
                handler(String(decoding: message, as: UTF8.self))
            }
        }
    }

    deinit {
        shutdown(listener, Int32(SHUT_RDWR))  // (wakes the thread in accept)
        close(listener)
        if lock >= 0 { close(lock) }
    }

    private static func send(_ token: String, to path: String) {
        let client = socket(AF_UNIX, streamSocket, 0)
        defer { close(client) }
        guard withAddress(path, { connect(client, $0, $1) == 0 }) else { return }
        let bytes = Array(token.utf8)
        _ = bytes.withUnsafeBytes { Foundation.send(client, $0.baseAddress, $0.count, Int32(MSG_NOSIGNAL)) }
    }

    private static func withAddress(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Bool) -> Bool {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return false }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
}
