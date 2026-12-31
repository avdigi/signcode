import Foundation
import SignCodeCore

/// `signcode edit FILE` — the Codex integration.
///
/// Codex's Ctrl+G writes the composer draft to FILE, runs $VISUAL with the
/// terminal handed over, and on exit replaces the composer with FILE's
/// contents *without submitting* (codex-rs/tui/src/app/input.rs,
/// `launch_external_editor` → `apply_external_edit`). So: draft in, draft +
/// confirmed translation out. Cancel leaves FILE untouched.
func runEdit(arguments: [String]) -> Int32 {
    guard let path = arguments.last(where: { !$0.hasPrefix("-") }) else {
        printError("usage: signcode edit FILE"); return 64
    }
    let seed = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
    let tty = Terminal()
    defer { tty.restore() }

    let autostart = ProcessInfo.processInfo.environment["SIGNCODE_EDIT_AUTOSTART"] == "1"
    if !autostart {
        tty.draw(["SignCode — ASL input for this prompt", "",
                  "  Space  start signing (camera on, video sent to Sign-Speak)",
                  "  e      open a text editor instead",
                  "  Esc    back to ChatGPT Codex, prompt unchanged"])
        loop: while true {
            switch tty.readKey() {
            case .char(" "), .char("s"), .enter: break loop
            case .char("e"):
                tty.restore()
                return openFallbackEditor(path)
            case .escape, .ctrlC, .eof: return 0
            default: continue
            }
        }
    }

    let ui = EditSession(seed: seed, tty: tty)
    let result = ui.run()
    switch result {
    case .insert(let text):
        do { try text.write(toFile: path, atomically: true, encoding: .utf8) }
        catch { printError("signcode: could not write \(path): \(error)"); return 1 }
        return 0
    case .unchanged:
        return 0
    case .openEditor(let text):
        try? text.write(toFile: path, atomically: true, encoding: .utf8)
        tty.restore()
        return openFallbackEditor(path)
    }
}

/// The user's real editor, for when they want to type instead.
func openFallbackEditor(_ path: String) -> Int32 {
    let env = ProcessInfo.processInfo.environment
    let candidates = [env["SIGNCODE_FALLBACK_EDITOR"], env["EDITOR"]].compactMap { $0 }
        .filter { !$0.contains("signcode") && !$0.isEmpty }
    let cmd = (candidates.first ?? "vi").split(separator: " ").map(String.init) + [path]
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = cmd
    do { try p.run() } catch { return 1 }
    p.waitUntilExit()
    return p.terminationStatus
}

final class EditSession {
    enum Result { case insert(String), unchanged, openEditor(String) }

    let seed: String
    let tty: Terminal
    var signed = ""
    var interim = ""
    var status = "Starting…"
    var notice: String?
    var ended = false, endedReason = ""
    var stopping = false
    let lock = NSLock()
    let wake = DispatchSemaphore(value: 0)

    init(seed: String, tty: Terminal) { self.seed = seed; self.tty = tty }

    var combined: String {
        let base = seed.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        let added = signed
        guard !added.isEmpty else { return seed }
        return base + TextJoin.separator(before: Substring(base), inserting: added) + added
    }

    func run() -> Result {
        let client: SessionClient
        do { client = try SessionClient() } catch { return .unchanged }
        client.onEvent = { [self] e in
            lock.lock()
            switch e {
            case .state(let st, let d):
                status = d ?? [SessionState.connecting: "Starting the camera…", .waiting: "Waiting for Sign-Speak…",
                               .signing: "Camera on. Go ahead, sign", .finishing: "Camera off. Finishing the text…"][st] ?? status
            case .transcript(let t):
                signed = t.locked; interim = t.tentative
                if t.unconfirmed { notice = "Sign-Speak didn't confirm the last words. Check them." }
            case .error(_, let m, _): notice = m
            case .ended(let r): ended = true; endedReason = r; interim = ""
            case .metric: break
            }
            lock.unlock()
            wake.signal()
        }
        DispatchQueue.global().async { client.start() }

        // Key reader feeds the same wakeup loop.
        var keys: [Terminal.Key] = []
        let keyLock = NSLock()
        Thread.detachNewThread { [self] in
            while true {
                let k = tty.readKey()
                keyLock.lock(); keys.append(k); keyLock.unlock()
                wake.signal()
                if case .eof = k { return }
            }
        }

        while true {
            render()
            _ = wake.wait(timeout: .now() + 0.5)
            keyLock.lock(); let pending = keys; keys = []; keyLock.unlock()
            lock.lock(); let isEnded = ended; lock.unlock()
            for k in pending {
                switch k {
                case .enter:
                    if isEnded { return signed.isEmpty ? .unchanged : .insert(combined) }
                    if !stopping { stopping = true; client.send(.stop) }
                case .escape, .ctrlC, .eof:
                    client.send(.cancel)
                    waitForEnd(seconds: 3)
                    return .unchanged
                case .char("e") where isEnded:
                    return .openEditor(combined)
                default: break
                }
            }
            lock.lock(); let finishedAfterStop = ended && stopping; lock.unlock()
            if finishedAfterStop { return signed.isEmpty ? .unchanged : .insert(combined) }
        }
    }

    func waitForEnd(seconds: Double) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            lock.lock(); let e = ended; lock.unlock()
            if e { return }
            _ = wake.wait(timeout: .now() + 0.2)
        }
    }

    func render() {
        lock.lock(); defer { lock.unlock() }
        var lines = ["SignCode — \(ended ? "session ended (\(endedReason))" : status)", ""]
        let seedTail = seed.split(separator: "\n", omittingEmptySubsequences: false).suffix(4).joined(separator: "\n")
        if !seed.isEmpty { lines.append("\u{1B}[2m" + seedTail + "\u{1B}[0m") }
        let added = signed
        lines.append((added.isEmpty ? "" : added) + (interim.isEmpty ? "" : " \u{1B}[2;3m" + interim + "\u{1B}[0m"))
        lines.append("")
        if let notice { lines.append("\u{1B}[33m" + notice + "\u{1B}[0m") }
        if ended {
            lines.append("Enter  keep \(signed.isEmpty ? "(nothing translated)" : "translated text") · e  edit in text editor · Esc  discard")
        } else {
            lines.append("Enter  done — put it in the ChatGPT Codex prompt (not sent) · Esc  cancel")
        }
        tty.draw(lines)
    }
}

/// Minimal raw-mode terminal on /dev/tty, alternate screen.
final class Terminal {
    enum Key: Equatable { case char(Character), enter, escape, backspace, ctrlC, eof, other }
    private var original = termios()
    private let fd: Int32
    private var active = false

    init() {
        fd = open("/dev/tty", O_RDWR)
        guard fd >= 0, tcgetattr(fd, &original) == 0 else { return }
        var raw = original
        raw.c_lflag &= ~tcflag_t(ECHO | ICANON | ISIG | IEXTEN)
        raw.c_iflag &= ~tcflag_t(IXON | ICRNL)
        withUnsafeMutablePointer(to: &raw.c_cc) {
            $0.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { $0[Int(VMIN)] = 1; $0[Int(VTIME)] = 0 }
        }
        tcsetattr(fd, TCSAFLUSH, &raw)
        write("\u{1B}[?1049h\u{1B}[?25l")
        active = true
    }

    func restore() {
        guard active else { return }
        active = false
        write("\u{1B}[?25h\u{1B}[?1049l")
        tcsetattr(fd, TCSAFLUSH, &original)
    }

    func write(_ s: String) { _ = s.withCString { Darwin.write(fd, $0, strlen($0)) } }

    func draw(_ lines: [String]) {
        write("\u{1B}[H\u{1B}[2J" + lines.joined(separator: "\r\n").replacingOccurrences(of: "\n", with: "\r\n").replacingOccurrences(of: "\r\r\n", with: "\r\n"))
    }

    func readKey() -> Key {
        var b: UInt8 = 0
        let n = read(fd, &b, 1)
        if n <= 0 { return .eof }
        switch b {
        case 3: return .ctrlC
        case 13, 10: return .enter
        case 127, 8: return .backspace
        case 27:
            // Swallow the rest of an escape sequence (arrows etc.) without blocking long.
            // poll() does not work on tty devices on macOS: peek non-blocking instead.
            usleep(30_000)
            let flags = fcntl(fd, F_GETFL)
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            var junk = [UInt8](repeating: 0, count: 8)
            let more = read(fd, &junk, 8)
            _ = fcntl(fd, F_SETFL, flags)
            return more > 0 ? .other : .escape
        default:
            return b < 128 ? .char(Character(UnicodeScalar(b))) : .other
        }
    }
}
