import Foundation
import Testing
@testable import SignCodeCore

private func seg(_ id: String, _ text: String, _ s: Segment.Status? = .final) -> Segment { Segment(id: id, text: text, status: s) }
private func transcripts(_ fx: [SessionMachine.Effect]) -> [Transcript] {
    fx.compactMap { if case .emit(.transcript(let t)) = $0 { return t } else { return nil } }
}
private func signing() -> SessionMachine { var m = SessionMachine(); _ = m.handle(.provider(.admitted)); return m }

// MARK: words are never lost

@Test func finalTextThatNeverArrivesKeepsTheLastReading() {
    // What cut the end off a long passage: Done was pressed, the last sentence
    // was still tentative, and the final text didn't come in time.
    var m = signing()
    _ = m.handle(.provider(.delta(item: "u", segments: [seg("a", "Let me explore the reef."), seg("b", "You can collect fish.", .tentative)])))
    _ = m.handle(.stop)
    let fx = m.handle(.timer(.finish))
    let t = transcripts(fx).last
    #expect(t?.locked == "Let me explore the reef. You can collect fish.")
    #expect(t?.final == true && t?.unconfirmed == true)
    #expect(fx.last == .hangUp(reason: "stopped"))
}

@Test func losingTheConnectionKeepsEverythingRecognized() {
    for failure: SessionMachine.Input in [.failed(code: "network", message: "offline"), .provider(.ended(reason: "worker_error")),
                                          .provider(.error(code: "quota_exceeded", message: "", fatal: true))] {
        var m = signing()
        _ = m.handle(.provider(.delta(item: "u", segments: [seg("a", "Fix the bug"), seg("b", "in the login", .tentative)])))
        let fx = m.handle(failure)
        #expect(transcripts(fx).last?.locked == "Fix the bug in the login")
        #expect(fx.contains(.cameraOff) && fx.last == .hangUp(reason: "error"))
    }
}

@Test func closingTheCameraWindowMeansDoneNotDiscard() {
    var m = signing()
    _ = m.handle(.provider(.delta(item: "u", segments: [seg("a", "Hello", .tentative)])))
    #expect(m.handle(.windowClosed).contains(.stopRecognition))
    #expect(transcripts(m.handle(.provider(.done(item: "u", text: "Hello.", segments: [seg("a", "Hello.")], confidence: 0.9)))).last?.locked == "Hello.")
}

@Test func idleStopStillWaitsForTheFinalText() {
    var m = signing()
    let fx = m.handle(.timer(.idle))
    #expect(fx.contains(.stopRecognition) && fx.contains(.cameraOff) && fx.contains(.schedule(.finish)))
    #expect(m.phase == .finishing)
}

// MARK: lifecycle

@Test func doneTurnsTheCameraOffBeforeTheTextIsReady() {
    var m = signing()
    let fx = m.handle(.stop)
    #expect(fx.contains(.cameraOff))
    #expect(!fx.contains { if case .hangUp = $0 { return true }; return false })
    let end = m.handle(.provider(.done(item: "u", text: "All done.", segments: [], confidence: 1)))
    #expect(transcripts(end) == [Transcript(locked: "All done.", final: true, confidence: 1)])
    #expect(end.last == .hangUp(reason: "stopped"))
    #expect(m.handle(.stop).isEmpty && m.handle(.cancel).isEmpty)
}

@Test func cancelEndsWithoutSendingText() {
    var m = signing()
    _ = m.handle(.provider(.delta(item: "u", segments: [seg("a", "Never mind", .tentative)])))
    let fx = m.handle(.cancel)
    #expect(transcripts(fx).isEmpty && fx.last == .hangUp(reason: "canceled"))
}

@Test func stoppingBeforeTheCallIsUpJustEnds() {
    var m = SessionMachine()
    #expect(m.handle(.stop).last == .hangUp(reason: "stopped"))
}

@Test func anUtteranceSignSpeakClosesItselfDoesNotEndTheSession() {
    var m = signing()
    let fx = m.handle(.provider(.done(item: "u1", text: "First part.", segments: [], confidence: 1)))
    #expect(fx.contains(.startRecognition))
    _ = m.handle(.provider(.delta(item: "u2", segments: [seg("z", "Second part.")])))
    _ = m.handle(.stop)
    #expect(transcripts(m.handle(.provider(.done(item: "u2", text: "Second part.", segments: [], confidence: 1)))).last?.locked == "First part. Second part.")
}

@Test func lateAndRepeatedEventsChangeNothing() {
    var m = signing()
    let done = SessionMachine.Input.provider(.done(item: "u", text: "Once.", segments: [], confidence: 1))
    _ = m.handle(done)
    #expect(transcripts(m.handle(done)).isEmpty)
    #expect(transcripts(m.handle(.provider(.delta(item: "u", segments: [seg("a", "Once.")])))).isEmpty)
}

// MARK: transcript

@Test func signSpeaksFinalTextIsUsedExactly() {
    var b = TranscriptBuilder()
    b.delta(itemID: "u", segments: [seg("a", "open the file")])
    b.done(itemID: "u", text: "Open auth.ts,  please — Three. js too.", segments: [seg("b", "x")], confidence: 0.8)
    #expect(b.current.locked == "Open auth.ts,  please — Three. js too.")
}

@Test func lockedPhrasesAppearOnceWhileTentativeTextIsReplaced() {
    var b = TranscriptBuilder()
    b.delta(itemID: "u", segments: [seg("a", "Yes, you can", .tentative)])
    #expect(b.current == Transcript(tentative: "Yes, you can"))
    for tail in ["export", "export your", "export your data"] {
        b.delta(itemID: "u", segments: [seg("a", "Yes, you can"), seg("b", tail, .finalizing)])
        #expect(b.current.locked == "Yes, you can" && b.current.tentative == tail)
    }
}

@Test func uncertainWordsAreTheOnesThatKeptChanging() {
    let r = ["you might want", "you might want to take a picture", "you might want to take a photo",
             "you might want to take a picture of it", "you might want to take a photo of it"]
    #expect(TranscriptBuilder.uncertainWords(in: "You might want to take a picture of it.", readings: r) == ["picture"])
    #expect(TranscriptBuilder.uncertainWords(in: "It's not a zoo.", readings: ["it's", "it's not a"]) == ["zoo"])
    #expect(TranscriptBuilder.uncertainWords(in: "anything", readings: []).isEmpty)
}

/// Real Sign-Speak events from a consented session (2026-12-17), with the words and IDs replaced.
@Test func recordedSessionGrowsAndMatchesSignSpeaksFinalText() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/live-continuous-2026-12-17.jsonl")
    var m = SessionMachine(), all: [SessionMachine.Effect] = [], doneText = ""
    for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map(String.init) {
        let e = SignSpeakEvent(json: line)
        if case .done(_, let t, _, _) = e { doneText = t; all += m.handle(.stop) }
        all += m.handle(.provider(e))
    }
    let ts = transcripts(all)
    #expect(ts.count > 20)
    for (a, b) in zip(ts, ts.dropFirst()) { #expect(b.locked.hasPrefix(a.locked), "locked text only ever grows here") }
    #expect(ts.last?.locked == doneText && ts.last?.final == true)
    #expect(!doneText.isEmpty)
}

// MARK: protocol, settings, adapter

@Test func eventsAndCommandsRoundTrip() {
    let events: [EngineEvent] = [.state(.waiting, detail: "number 2 in line"), .ended(reason: "stopped"),
        .transcript(Transcript(locked: "a \"b\"\nc", tentative: "d", uncertain: ["b"], final: true, unconfirmed: true, confidence: 0.5)),
        .error(code: "c", message: "m", fatal: true), .metric(name: "camera_ready", ms: 751)]
    for e in events {
        #expect(!e.jsonLine().contains("\n"))
        #expect(EngineEvent.parse(line: e.jsonLine()) == e)
    }
    #expect(HostCommand.parse(line: HostCommand.stop.jsonLine()) == .stop && HostCommand.parse(line: "cancel\n") == .cancel)
    #expect(HostCommand.parse(line: "{\"type\":\"approve\"}") == nil)
    var b = LineBuffer()
    #expect(b.append(Data("{\"a\":1}\n{\"b\"".utf8)) == ["{\"a\":1}"] && b.append(Data(":2}\r\n\n".utf8)) == ["{\"b\":2}"])
}

@Test func signSpeakRequestAndEventsMatchTheirDocs() {
    let body = SignSpeakConfig().clientSecretBody()
    let slr = (body["session"] as! [String: Any])["slr"] as! [String: Any]
    #expect(slr["model"] as? String == "iris.5.view" && slr["fps"] as? Int == 30 && slr["continuous"] as? Bool == true)
    #expect(slr["sign_activity_detection"] == nil, "billed per connected minute; not used")
    #expect(SignSpeakConfig().betaHeader == "slr-continuous")
    #expect(SignSpeakEvent(json: #"{"type":"session.waiting","queue_position":2}"#) == .waiting(position: 2))
    #expect(SignSpeakEvent(json: #"{"type":"error","fatal":true,"error":{"code":"x","message":"key s8k_sk_abc-1"}}"#)
            == .error(code: "x", message: "key s8k_sk_<redacted>", fatal: true))
    #expect(SignSpeakEvent(json: "nonsense") == .other && SignSpeakEvent(json: #"{"type":"future.event"}"#) == .other)
}

@Test func badSettingsFallBackToDefaults() {
    #expect(Settings(json: "{ not json") == Settings())
    #expect(Settings(json: #"{"fps":24,"idle_stop_ms":5,"max_video_kbps":"fast","eagerness":"wild"}"#) == Settings())
    // Keys from older versions are ignored rather than breaking anything.
    let s = Settings(json: #"{"fps":15,"finish_timeout_ms":60000,"send_on_pause":true,"on_device_hand_detection":true}"#)
    #expect(s.signSpeak.fps == 15 && s.finishTimeoutMs == 60_000)
}

@Test func joiningSpaces() {
    #expect(TextJoin.separator(before: "", inserting: "hi") == "" && TextJoin.separator(before: "fix", inserting: "it") == " ")
    #expect(TextJoin.separator(before: "fix ", inserting: "it") == "" && TextJoin.separator(before: "done", inserting: ".") == "")
}

// MARK: Codex

@Test func onlyTheSignCommandStartsSigning() {
    for p in ["$sign", " $sign\n", "/sign", "$signcode:sign", "[$sign](/Users/a/skills/sign/SKILL.md)", "[$signcode:sign](/Users/a b/SKILL.md)"] {
        #expect(Codex.signCommand(in: p) == "")
    }
    #expect(Codex.signCommand(in: "$sign In auth.ts,") == "In auth.ts,")
    for p in ["", "sign", "$signature", "$sign-live", "What does $sign do?", "/signin", "Fix the $sign skill"] {
        #expect(Codex.signCommand(in: p) == nil)
    }
}

@Test func codexLinksCarryTheTextExactly() throws {
    let id = "019B3C52-1A2B-7C3D-8E4F-0123456789AB"
    let text = "Add 1+1 & \"quotes\", 50% off?\nThen #2 — café 👋 \\ $HOME"
    let u = try #require(Codex.link(chat: id, text: text))
    #expect(u.absoluteString.hasPrefix("codex://threads/\(id.lowercased())?prompt="))
    #expect(!u.absoluteString.contains("+"))
    #expect(URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems == [URLQueryItem(name: "prompt", value: text)])
    for bad in [nil, "", "../settings", "abc?x=1"] { #expect(Codex.link(chat: bad, text: "Hi")?.absoluteString == "codex://threads/new?prompt=Hi") }
}

@Test func theChatIsReadFromAToolCall() {
    let id = "019b3c52-1a2b-7c3d-8e4f-0123456789ab"
    #expect(Codex.chat(inMeta: ["threadId": id]) == id)
    #expect(Codex.chat(inMeta: ["x-codex-turn-metadata": ["session_id": id]]) == id)
    #expect(Codex.chat(inMeta: ["x-codex-turn-metadata": "{\"thread_id\":\"\(id)\"}"]) == id)
    #expect(Codex.chat(inMeta: ["threadId": "nope"]) == nil)
    #expect(Codex.chat(inMeta: nil) == nil)
}

@Test func onlyPlainSecretKeysAreSaved() {
    #expect(Credentials.looksRight("s8k_sk_abcDEF123-_9"))
    for k in ["", "s8k_pk_abcdefgh1", "s8k_sk_abc def123", "s8k_sk_abcdefgh\nquit", "s8k_sk_\"; delete"] { #expect(!Credentials.looksRight(k)) }
}
