import AppKit
import AVFoundation
import WebKit
import SignCodeCore

/// Runs inside SignCode.app: owns the camera window and the call, and carries
/// out what `SessionMachine` decides. It is started through LaunchServices so
/// macOS ties the camera permission to SignCode rather than to a terminal.
/// One process per session; when the session ends, so does the process.
final class Agent: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate {
    private let out: LineWriter
    private let startedAt: Double
    private let settings: Settings
    private var machine = SessionMachine()
    private var timers: [SessionMachine.Timer: DispatchWorkItem] = [:]
    private var ticket: CallTicket?
    private var ticketTask: Task<Void, Never>?
    private var callURL: URL?
    private var queuedFragments: [String] = []
    private var cameraOn = false, cameraOffSent = false, pageReady = false
    private var endReason: String?
    private var placingCall = false, callOver = true      // is Sign-Speak still holding a call for us?
    private var panel: NSPanel!
    private var web: WKWebView!
    private lazy var log = settings.debugEvents ? DebugLog() : nil

    init(out: LineWriter, startedAt: Double, settings: Settings) {
        self.out = out; self.startedAt = startedAt; self.settings = settings
    }

    // MARK: start

    func start() {
        emit(.state(.connecting))
        buildWindow()
        guard let key = Credentials.readAPIKey() else {
            return feed(.failed(code: "no_api_key", message: "No Sign-Speak key is stored. Run: signcode auth set"))
        }
        let client = SignSpeakClient(apiKey: key, config: settings.signSpeak)
        ticketTask = Task { @MainActor in
            do { self.ticket = try await client.ticket(); self.callWhenReady() }
            catch { self.feed(.failed(code: (error as? ProviderError)?.code ?? "provider_error",
                                      message: (error as? ProviderError)?.message ?? error.localizedDescription)) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if !self.cameraOn && self.machine.phase == .connecting && AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                self.emit(.state(.connecting, detail: "Waiting for camera permission"))
                self.show(status: "Allow camera access in the macOS dialog…")
            }
        }
    }

    private func buildWindow() {
        let c = WKWebViewConfiguration()
        c.userContentController.add(self, contentWorld: .page, name: "signcode")
        c.mediaTypesRequiringUserActionForPlayback = []
        c.websiteDataStore = .nonPersistent()
        let size = NSSize(width: 320, height: settings.showPreview ? 420 : 170)
        web = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: c)
        web.uiDelegate = self; web.navigationDelegate = self
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel, .utilityWindow], backing: .buffered, defer: false)
        panel.title = "SignCode"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true          // never takes typing away from Claude
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = web
        panel.delegate = self
        if let f = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: f.maxX - size.width - 16, y: f.minY + 16)) }
        panel.setFrameAutosaveName("camera")         // remembers where it was put
        panel.orderFrontRegardless()
        web.loadHTMLString(cameraPageHTML, baseURL: Self.origin)   // camera access needs a secure origin; nothing is loaded from it
    }
    private static let origin = URL(string: "https://signcode.localhost/")!

    // MARK: machine

    func feed(_ input: SessionMachine.Input) { machine.handle(input).forEach(perform) }

    private func perform(_ effect: SessionMachine.Effect) {
        switch effect {
        case .emit(let e): emit(e); render(e)
        case .startRecognition:
            metric("ready"); page("window.aslSend(a)", SignSpeakClient.startEvent(fps: settings.signSpeak.fps))
        case .stopRecognition: page("window.aslSend(a)", SignSpeakClient.stopEvent)
        case .cameraOff:
            guard !cameraOffSent else { return }
            cameraOffSent = true
            // A moment for the last frames to leave.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.page("window.aslCameraOff()") }
        case .schedule(let t):
            timers[t]?.cancel()
            let w = DispatchWorkItem { [weak self] in self?.feed(.timer(t)) }
            timers[t] = w
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(t == .idle ? settings.idleStopMs : settings.finishTimeoutMs), execute: w)
        case .cancel(let t): timers.removeValue(forKey: t)?.cancel()
        case .hangUp(let reason): hangUp(reason)
        }
    }

    private func hangUp(_ reason: String) {
        endReason = reason
        ticketTask?.cancel()
        releaseCall()
        page("window.aslClose()")
        // The page confirms with "closed"; don't depend on it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.finish() }
    }

    /// A call lasts until it's hung up, and holds one of the account's few
    /// slots. So always hang up, even one still being placed (`sendOffer`
    /// comes back here), and don't quit before Sign-Speak has heard it.
    private func releaseCall(attempt: Int = 1) {
        guard !placingCall else { return }
        guard callURL != nil else { callOver = true; return }
        call("DELETE", body: nil, type: nil) { _, resp, _ in
            // 401 and 404 mean it's already gone.
            let done = [200, 202, 204, 401, 404].contains(resp?.statusCode ?? 0)
            if done || attempt == 3 { self.callOver = true } else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.releaseCall(attempt: attempt + 1) }
            }
        }
    }

    private func finish() {
        guard let reason = endReason else { return }
        endReason = nil
        panel.delegate = nil; panel.orderOut(nil)
        out.write(EngineEvent.ended(reason: reason).jsonLine())
        out.close()
        quitWhenReleased(by: Date() + 25)
    }
    private func quitWhenReleased(by limit: Date) {
        if callOver || Date() > limit { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { exit(0) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.quitWhenReleased(by: limit) }
    }

    private func emit(_ e: EngineEvent) {
        // A closed pipe means Claude is gone: turn the camera off.
        if !out.write(e.jsonLine()) { DispatchQueue.main.async { self.feed(.hostGone) } }
    }
    private func metric(_ name: String) { emit(.metric(name: name, ms: Int(Date().timeIntervalSince1970 * 1000 - startedAt))) }

    // MARK: window contents

    private func render(_ e: EngineEvent) {
        switch e {
        case .state(.waiting, let d): show(status: "Waiting for Sign-Speak" + (d.map { " (\($0))" } ?? "") + "…")
        case .state(.signing, _): show(status: "Go ahead, sign")
        case .state(.finishing, _): page("window.aslShow(a)", ["status": "Finishing the text…", "finishing": true] as [String: Any])
        case .transcript(let t): page("window.aslShow(a)", ["locked": t.locked, "tentative": t.tentative])
        case .error(_, let m, _): show(status: m)
        default: break
        }
    }
    private func show(status: String) { page("window.aslShow(a)", ["status": status]) }

    private func page(_ js: String, _ arg: Any = NSNull()) {
        guard pageReady else { return }
        web.callAsyncJavaScript(js, arguments: ["a": arg], in: nil, in: .page, completionHandler: nil)
    }

    // MARK: call signalling

    private func callWhenReady() {
        guard cameraOn, let t = ticket, machine.phase == .connecting else { return }
        page("window.aslCall(a)", ["iceServers": (try? JSONSerialization.jsonObject(with: Data(t.iceServersJSON.utf8))) ?? [],
                                   "channel": SignSpeakClient.dataChannel, "fps": settings.signSpeak.fps,
                                   "maxKbps": settings.maxVideoKbps, "stats": settings.debugEvents] as [String: Any])
    }

    private func call(_ method: String, body: String?, type: String?, then: ((Data?, HTTPURLResponse?, Error?) -> Void)? = nil) {
        guard let t = ticket, let url = method == "POST" ? t.callsURL : callURL else { return }
        var r = URLRequest(url: url, timeoutInterval: method == "DELETE" ? 5 : 20)
        r.httpMethod = method
        r.setValue("Bearer \(t.bearer)", forHTTPHeaderField: "Authorization")
        if let type { r.setValue(type, forHTTPHeaderField: "Content-Type") }
        r.httpBody = body.map { Data($0.utf8) }
        URLSession.shared.dataTask(with: r) { d, resp, err in DispatchQueue.main.async { then?(d, resp as? HTTPURLResponse, err) } }.resume()
    }

    private func sendOffer(_ sdp: String) {
        guard machine.phase == .connecting else { return }
        placingCall = true; callOver = false
        call("POST", body: sdp, type: "application/sdp") { data, resp, err in
            self.placingCall = false
            if resp?.statusCode == 201 {
                self.callURL = resp?.value(forHTTPHeaderField: "Location").flatMap { URL(string: $0, relativeTo: self.ticket?.callsURL)?.absoluteURL }
            }
            guard self.machine.phase == .connecting else { return self.releaseCall() }   // canceled meanwhile
            if let err { return self.feed(.failed(code: "network", message: err.localizedDescription)) }
            guard resp?.statusCode == 201, let answer = data.map({ String(decoding: $0, as: UTF8.self) }) else {
                let e = ProviderError.from(body: data, status: resp?.statusCode ?? 0)
                return self.feed(.failed(code: e.code, message: e.message))
            }
            self.page("window.aslAnswer(a)", Self.startSharp(answer, maxKbps: self.settings.maxVideoKbps))
            let q = self.queuedFragments; self.queuedFragments = []
            q.forEach(self.sendFragment)
        }
    }
    private func sendFragment(_ f: String) {
        if callURL == nil { queuedFragments.append(f) } else { call("PATCH", body: f, type: "application/trickle-ice-sdpfrag") }
    }

    /// WebRTC starts near 250 kbps and takes about 30 s to ramp up (measured),
    /// so the first sentences used to be sent blurry. These hints, read by
    /// WebKit's WebRTC from the answer, start it near 1 Mbps.
    static func startSharp(_ sdp: String, maxKbps: Int) -> String {
        var video = false
        return sdp.components(separatedBy: "\r\n").map { line in
            if line.hasPrefix("m=") { video = line.hasPrefix("m=video") }
            guard video, line.hasPrefix("a=fmtp:") else { return line }
            return line + ";x-google-start-bitrate=\(min(1200, maxKbps));x-google-min-bitrate=\(min(600, maxKbps));x-google-max-bitrate=\(maxKbps)"
        }.joined(separator: "\r\n")
    }

    // MARK: from the page

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any], let kind = m["kind"] as? String else { return }
        switch kind {
        case "camera_on": cameraOn = true; metric("camera_on"); callWhenReady()
        case "camera_off": if (m["live"] as? Int) == 0 && cameraOn { cameraOn = false; metric("camera_off") }
        case "offer": sendOffer(m["sdp"] as? String ?? "")
        case "candidates": sendFragment(m["fragment"] as? String ?? "")
        case "event":
            let json = m["data"] as? String ?? ""
            log?.write(json)
            feed(.provider(SignSpeakEvent(json: json)))
        case "failed": feed(.failed(code: m["code"] as? String ?? "failed", message: m["message"] as? String ?? ""))
        case "button": feed((m["action"] as? String) == "stop" ? .stop : .cancel)
        case "stats":
            let s = m.filter { $0.key != "kind" }
            if let d = try? JSONSerialization.data(withJSONObject: ["stats": s], options: .sortedKeys) { log?.write(String(decoding: d, as: UTF8.self)) }
        case "closed": finish()
        default: break
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { feed(.windowClosed); return false }

    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        pageReady = true
        guard machine.phase == .connecting else { return page("window.aslClose()") }
        page("window.aslOpenCamera(a)", ["preview": settings.showPreview, "fps": settings.signSpeak.fps] as [String: Any])
    }
    func webView(_ w: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo,
                 type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        // Only our page, only the camera. macOS still asks the person the first time.
        decisionHandler(type == .camera && origin.host == Self.origin.host ? .grant : .deny)
    }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(a.request.url == Self.origin ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) {
        pageReady = false
        feed(.failed(code: "camera_page_crashed", message: "The camera window stopped unexpectedly."))
    }
}

func runAgent(events: String, commands: String, startedAt: Double) -> Never {
    signal(SIGPIPE, SIG_IGN)
    let giveUp = DispatchWorkItem { exit(3) }       // the host died before connecting
    DispatchQueue.global().asyncAfter(deadline: .now() + 20, execute: giveUp)
    guard let out = LineWriter(path: events) else { exit(2) }
    let fd = open(commands, O_RDONLY)
    guard fd >= 0 else { exit(2) }
    giveUp.cancel()
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let agent = Agent(out: out, startedAt: startedAt, settings: .load())
    DispatchQueue.main.async { agent.start() }
    readLines(fd: fd) { line in
        DispatchQueue.main.async {
            guard let line else { return agent.feed(.hostGone) }
            if let c = HostCommand.parse(line: line) { agent.feed(c == .stop ? .stop : .cancel) }
        }
    }
    withExtendedLifetime(agent) { app.run() }
    exit(0)
}
