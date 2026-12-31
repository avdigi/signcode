import AppKit
import AVFoundation
import Combine
import SwiftUI
import SignCodeCore

/// Opens the setup window through LaunchServices, so camera permission is
/// asked for SignCode and not for whatever started this.
func openSetup() -> Never {
    guard let app = SessionClient.appURL() else { printError("SignCode.app isn't installed."); exit(1) }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-n", "-a", app.path, "--args", "setup-window"]
    try? p.run(); p.waitUntilExit()
    exit(p.terminationStatus)
}

func runSetupWindow() -> Never {
    let app = NSApplication.shared, keeper = SetupWindow()
    app.setActivationPolicy(.regular)
    app.delegate = keeper
    app.mainMenu = SetupWindow.menu()
    withExtendedLifetime(keeper) { app.run() }
    exit(0)
}

private final class SetupWindow: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentViewController: NSHostingController(rootView: SetupView()))
        window.title = "SignCode"
        window.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true; window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.center(); window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ a: NSApplication) -> Bool { true }

    /// Without an Edit menu, Command-V doesn't work in the key field.
    static func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ items: [(String, Selector, String)]) {
            let m = NSMenu(title: title), i = NSMenuItem()
            items.forEach { m.addItem(withTitle: $0.0, action: $0.1, keyEquivalent: $0.2) }
            i.submenu = m; bar.addItem(i)
        }
        add("SignCode", [("Quit SignCode", #selector(NSApplication.terminate(_:)), "q")])
        add("Edit", [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                     ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")])
        add("Window", [("Close", #selector(NSWindow.performClose(_:)), "w")])
        return bar
    }
}

@MainActor private final class SetupModel: ObservableObject {
    @Published var hasKey = false
    @Published var key = ""
    @Published var keyNote = ""
    @Published var checking = false
    @Published var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @Published var connected: Set<Host> = []
    @Published var present: Set<Host> = []
    @Published var busy: Set<Host> = []
    @Published var notes: [Host: String] = [:]
    private var looked = false

    func look() {
        camera = AVCaptureDevice.authorizationStatus(for: .video)
        #if DEBUG
        if ProcessInfo.processInfo.environment["SIGNCODE_TEST_FRESH"] != nil { camera = .notDetermined; present = [.claude]; return }
        #endif
        guard !looked else { return }
        looked = true
        connected = Set(Host.allCases.filter(\.isConnected)); present = Set(Host.allCases.filter { $0.tool != nil })
        Task.detached { let k = Credentials.readAPIKey() != nil; await MainActor.run { self.hasKey = k } }
    }
    func saveKey() {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Credentials.looksRight(k) else { keyNote = "That isn't a secret key. It starts with s8k_sk_."; return }
        checking = true; keyNote = ""
        Task {
            defer { checking = false }
            do { _ = try await SignSpeakClient(apiKey: k, config: Settings.load().signSpeak).recognitionModels() }
            catch { keyNote = (error as? ProviderError)?.code == "network" ? "Couldn't reach Sign-Speak. Check your internet and try again." : "Sign-Speak didn't accept that key."; return }
            let saved = await Task.detached { Credentials.saveAPIKey(k) }.value
            if saved { hasKey = true; key = "" } else { keyNote = "Your Mac's Keychain didn't save it. Please try again." }
        }
    }
    func allowCamera() {
        if camera == .notDetermined { AVCaptureDevice.requestAccess(for: .video) { _ in Task { @MainActor in self.look() } } }
        else { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!) }
    }
    func connect(_ h: Host) {
        busy.insert(h); notes[h] = nil
        Task {
            let problem = await Task.detached { h.connect() }.value
            busy.remove(h)
            if let problem { notes[h] = problem } else { connected.insert(h) }
        }
    }
}

private struct SetupView: View {
    @StateObject private var m = SetupModel()
    private let coral = Color(red: 1, green: 0.42, blue: 0.29)
    private let tick = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()   // permission may change in System Settings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 60, height: 60).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to SignCode").font(.title2.bold())
                    Text("Sign to Claude Code and ChatGPT Codex.").foregroundStyle(.secondary)
                }
            }.padding(.bottom, 4)

            step(1, "Sign-Speak key", done: m.hasKey) {
                if m.hasKey { note("Saved in your Keychain.") } else {
                    HStack {
                        SecureField("Paste your key", text: $m.key).textFieldStyle(.roundedBorder).onSubmit(m.saveKey)
                        Button(m.checking ? "Checking…" : "Save", action: m.saveKey).disabled(m.key.isEmpty || m.checking)
                    }
                    if m.keyNote.isEmpty { Link("Get a key from Sign-Speak", destination: URL(string: "https://www.sign-speak.com")!).font(.callout) }
                    else { note(m.keyNote, warn: true) }
                }
            }
            step(2, "Camera", done: m.camera == .authorized) {
                if m.camera == .authorized { note("On only while you sign.") } else {
                    Button(m.camera == .notDetermined ? "Allow camera" : "Open System Settings", action: m.allowCamera)
                }
            }
            step(3, "Your apps", done: !m.connected.isEmpty) {
                ForEach(Host.allCases, id: \.self) { h in
                    HStack {
                        Text(h.name)
                        Spacer()
                        if m.busy.contains(h) { ProgressView().controlSize(.small) }
                        else if m.connected.contains(h) { Label("Connected", systemImage: "checkmark").foregroundStyle(.green) }
                        else if m.present.contains(h) { Button("Connect") { m.connect(h) } }
                        else { Text("Not on this Mac").foregroundStyle(.secondary) }
                    }
                    if let n = m.notes[h] { note(n, warn: true) }
                    else if m.connected.contains(h) { note(h.next) }
                }
            }
            Text("While you sign, your video goes to Sign-Speak to be translated. SignCode doesn't save it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(28).padding(.top, 8).frame(width: 460)
        .tint(coral)
        .onAppear(perform: m.look).onReceive(tick) { _ in m.look() }
    }

    private func note(_ s: String, warn: Bool = false) -> some View {
        Text(s).font(.callout).foregroundStyle(warn ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)).fixedSize(horizontal: false, vertical: true)
    }
    private func step<C: View>(_ n: Int, _ title: String, done: Bool, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : "\(n).circle.fill")
                .font(.title2).foregroundStyle(done ? Color.green : coral).accessibilityLabel(done ? "Done" : "Step \(n)")
            VStack(alignment: .leading, spacing: 8) { Text(title).font(.headline); content() }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }
}
