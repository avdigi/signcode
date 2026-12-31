import Foundation
import SignCodeCore

/// Writes lines to a pipe and reports a vanished reader instead of crashing.
final class LineWriter {
    private var fd: Int32
    private let lock = NSLock()
    init?(path: String) { fd = open(path, O_WRONLY); if fd < 0 { return nil } }
    init(fd: Int32) { self.fd = fd }

    @discardableResult func write(_ line: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard fd >= 0 else { return false }
        let bytes = Array((line + "\n").utf8)
        var sent = 0
        while sent < bytes.count {
            let n = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + sent, bytes.count - sent) }
            if n < 0 { if errno == EINTR { continue }; return false }
            sent += n
        }
        return true
    }
    func close() { lock.lock(); if fd >= 0 { Darwin.close(fd); fd = -1 }; lock.unlock() }
}

/// Reads lines on a background thread, then calls back with nil at the end.
func readLines(fd: Int32, _ onLine: @escaping (String?) -> Void) {
    Thread.detachNewThread {
        var buffer = LineBuffer(), chunk = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { return onLine(nil) }
            buffer.append(Data(chunk[0..<n])).forEach(onLine)
        }
    }
}

/// Sign-Speak's events for one session (`debug_events`): text, never video.
final class DebugLog {
    static let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/SignCode")
    private let writer: LineWriter
    init?() {
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH-mm-ss"
        let fd = open(Self.directory.appendingPathComponent("events-\(f.string(from: Date())).jsonl").path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
        guard fd >= 0 else { return nil }
        writer = LineWriter(fd: fd)
    }
    func write(_ line: String) { writer.write(line) }
}

func printError(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
