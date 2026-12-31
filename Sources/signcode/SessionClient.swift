import Foundation
import SignCodeCore

/// Starts SignCode.app for one session and talks to it over two private pipes.
final class SessionClient {
    private let dir: URL
    private var commands: LineWriter?
    private var early: [HostCommand] = []
    private var over = false
    private let lock = NSLock()
    /// Called on background threads, in order. `.ended` is always last.
    var onEvent: (EngineEvent) -> Void = { _ in }

    init() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("signcode-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for name in ["events", "commands"] where mkfifo(path(name), 0o600) != 0 {
            throw ProviderError(code: "pipe_failed", message: String(cString: strerror(errno)))
        }
    }
    deinit { try? FileManager.default.removeItem(at: dir) }
    private func path(_ n: String) -> String { dir.appendingPathComponent(n).path }

    static func appURL() -> URL? {
        // The command is a link to SignCode.app/Contents/MacOS/signcode.
        let app = URL(fileURLWithPath: Bundle.main.executablePath ?? CommandLine.arguments[0]).resolvingSymlinksInPath()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        if app.pathExtension == "app" { return app }
        let installed = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/SignCode.app")
        return FileManager.default.fileExists(atPath: installed.path) ? installed : nil
    }

    func start() {
        #if DEBUG
        // Tests: a program that speaks the wire protocol stands in for the app.
        if let stand = ProcessInfo.processInfo.environment["SIGNCODE_TEST_SESSION"] { return startStandIn(stand) }
        #endif
        guard let app = Self.appURL() else { return fail("not_installed", "SignCode.app is missing. Run scripts/install.sh.") }
        let open = Process()
        open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -n: one instance per session. -g: don't take focus from Claude.
        open.arguments = ["-n", "-g", "-a", app.path, "--args", "agent", "--events", path("events"), "--commands", path("commands"),
                          "--started", String(Int(Date().timeIntervalSince1970 * 1000))]
        open.standardOutput = FileHandle.nullDevice; open.standardError = FileHandle.nullDevice
        do { try open.run() } catch { return fail("launch_failed", error.localizedDescription) }

        let connected = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in
            let fd = Darwin.open(path("events"), O_RDONLY)      // waits for the app to open its end
            guard fd >= 0 else { return }
            let w = LineWriter(path: path("commands"))
            lock.lock(); commands = w; early.forEach { w?.write($0.jsonLine()) }; early = []; lock.unlock()
            connected.signal()
            readLines(fd: fd) { [self] line in
                if let line { EngineEvent.parse(line: line).map(deliver) }
                else { fail("app_quit", "SignCode stopped unexpectedly.") }   // ignored after a normal end
            }
        }
        if connected.wait(timeout: .now() + 20) == .timedOut { fail("app_timeout", "SignCode.app didn't start.") }
    }

    #if DEBUG
    private func startStandIn(_ path: String) {
        let p = Process(), i = Pipe(), o = Pipe()
        p.executableURL = URL(fileURLWithPath: path); p.standardInput = i; p.standardOutput = o
        do { try p.run() } catch { return fail("launch_failed", "\(error)") }
        lock.lock(); commands = LineWriter(fd: dup(i.fileHandleForWriting.fileDescriptor)); lock.unlock()
        let fd = dup(o.fileHandleForReading.fileDescriptor)
        readLines(fd: fd) { [self] line in
            if let line { EngineEvent.parse(line: line).map(deliver) } else { fail("app_quit", "SignCode stopped unexpectedly.") }
        }
    }
    #endif

    func send(_ c: HostCommand) {
        lock.lock(); defer { lock.unlock() }
        if let commands { commands.write(c.jsonLine()) } else { early.append(c) }
    }

    private func deliver(_ e: EngineEvent) {
        lock.lock()
        let skip = over
        if case .ended = e { over = true }
        lock.unlock()
        if !skip { onEvent(e) }
    }
    private func fail(_ code: String, _ message: String) {
        deliver(.error(code: code, message: message, fatal: true)); deliver(.ended(reason: "error"))
    }
}

/// `signcode session`: events on stdout, commands on stdin. If the host goes
/// away (stdin closes, or a signal arrives) the camera goes off.
func runSession() -> Never {
    signal(SIGPIPE, SIG_IGN)
    let out = LineWriter(fd: STDOUT_FILENO), done = DispatchSemaphore(value: 0)
    guard let client = try? SessionClient() else {
        out.write(EngineEvent.error(code: "setup_failed", message: "Couldn't create SignCode's private pipes.", fatal: true).jsonLine())
        out.write(EngineEvent.ended(reason: "error").jsonLine())
        exit(1)
    }
    client.onEvent = { e in
        if !out.write(e.jsonLine()) { client.send(.cancel) }
        if case .ended = e { done.signal() }
    }
    let sources = [SIGINT, SIGTERM, SIGHUP].map { sig -> DispatchSourceSignal in
        signal(sig, SIG_IGN)
        let s = DispatchSource.makeSignalSource(signal: sig, queue: .global())
        s.setEventHandler { client.send(.cancel) }; s.resume()
        return s
    }
    readLines(fd: STDIN_FILENO) { line in
        guard let line else { return client.send(.cancel) }
        HostCommand.parse(line: line).map(client.send)
    }
    client.start()
    withExtendedLifetime(sources) { done.wait() }
    exit(0)
}
