// <module id="Core.ControlSocket" version="1.0.0" domain="DOM-ACTIONS" layer="LAY-IO">
//   <purpose>A local Unix socket so scripts can drive the deck: one command line in, one reply line out. The server and the client both live here.</purpose>
//   <context>The socket file is created with mode 0600 in the user's Application Support folder, so only this user's processes can connect — the same processes that could already edit the profiles. Replies start with "ok" or "error".</context>
//   <map>
//     <symbol name="ControlServer">listens on the socket and hands each line to a handler on the main thread</symbol>
//     <symbol name="ControlClient">sends one line and returns the reply (used by akp03-cli)</symbol>
//     <symbol name="ControlServer.start">binds the socket (0600) and starts accepting</symbol>
//     <symbol name="ControlServer.stop">stops and removes the socket file</symbol>
//     <symbol name="ControlClient.send">one line out, the reply back</symbol>
//     <symbol name="ControlClient.Failure">the app is not running</symbol>
//     <symbol name="ControlSocket.defaultPath">~/Library/Application Support/AKP03Dock/control.sock</symbol>
//   </map>
//   <invariants>
//     <inv id="INV-CTL-1">The socket file is mode 0600</inv>
//   </invariants>
// </module>

import Foundation
import HID

public enum ControlSocket {
    public static var defaultPath: String {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("AKP03Dock/control.sock").path
    }

    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        return addr
    }

    /// Reads up to the first newline (or 64 KB, or EOF).
    static func readLine(_ fd: Int32) -> String {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < 65_536 {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            data.append(buffer, count: n)
            if buffer[..<n].contains(10) { break }
        }
        let text = String(decoding: data, as: UTF8.self)
        return text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }

    static func writeAll(_ fd: Int32, _ text: String) {
        let bytes = Array((text + "\n").utf8)
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if n <= 0 { return }
            sent += n
        }
    }

    static func setTimeout(_ fd: Int32, seconds: Int) {
        var tv = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }
}

/// Listens on a Unix socket. Each connection sends one line and gets one line back.
public final class ControlServer {
    public let path: String
    private let handler: (String) -> String
    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.akp03dock.control")

    /// - Parameter handler: runs on the main thread.
    public init(path: String = ControlSocket.defaultPath, handler: @escaping (String) -> String) {
        self.path = path
        self.handler = handler
    }

    deinit { stop() }

    public func start() throws {
        stop()
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        unlink(path)  // a socket left by a previous run
        guard var addr = ControlSocket.address(path) else { throw POSIXError(.ENAMETOOLONG) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        // Created private: no other user can connect, even for a moment.
        let oldMask = umask(0o077)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(oldMask)
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            let code = errno; close(fd)
            throw POSIXError(.init(rawValue: code) ?? .EIO)
        }
        self.fd = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptOne() }
        source.setCancelHandler { close(fd) }
        source.resume()
        self.source = source
        Log.info("[Control] Listening on \(path)")
    }

    public func stop() {
        guard let source = source else { return }
        source.cancel()
        self.source = nil
        fd = -1
        unlink(path)
    }

    private func acceptOne() {
        let client = accept(fd, nil, nil)
        guard client >= 0 else { return }
        defer { close(client) }
        ControlSocket.setTimeout(client, seconds: 2)
        let line = ControlSocket.readLine(client).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }
        let handler = self.handler
        let reply = DispatchQueue.main.sync { handler(line) }
        ControlSocket.writeAll(client, reply)
    }
}

public enum ControlClient {
    public enum Failure: Error, CustomStringConvertible {
        case notRunning(String)
        public var description: String {
            switch self {
            case .notRunning(let path): return "AKP03 Dock is not running (no socket at \(path))"
            }
        }
    }

    /// Sends `line` and returns the reply line.
    public static func send(_ line: String, path: String = ControlSocket.defaultPath) throws -> String {
        guard var addr = ControlSocket.address(path) else { throw POSIXError(.ENAMETOOLONG) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        ControlSocket.setTimeout(fd, seconds: 5)
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else { throw Failure.notRunning(path) }
        ControlSocket.writeAll(fd, line.replacingOccurrences(of: "\n", with: " "))
        return ControlSocket.readLine(fd)
    }
}
