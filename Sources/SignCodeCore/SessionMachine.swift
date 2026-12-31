import Foundation

/// All the decisions of one signing session, with no camera, network or clock
/// in it: inputs go in, effects come out. That makes every path (including the
/// ones that used to lose words) testable without signing anything.
///
///     connecting ──admitted──► signing ──stop──► finishing ──final text──► ended
///
/// Promises:
///  * Words that were recognized are never thrown away unless the person cancels.
///    If the final text doesn't arrive, the last tentative reading is kept.
///  * The camera goes off as soon as the person is done, not when the text is.
public struct SessionMachine {
    public enum Phase: Equatable { case connecting, signing, finishing, ended }
    public enum Timer: Hashable { case idle, finish }
    public enum Input: Equatable {
        case provider(SignSpeakEvent)
        case stop, cancel
        /// The camera window was closed: the person is done, not discarding.
        case windowClosed
        case hostGone
        case timer(Timer)
        /// Camera, WebRTC or network failure.
        case failed(code: String, message: String)
    }
    public enum Effect: Equatable {
        case emit(EngineEvent)
        case startRecognition, stopRecognition
        case cameraOff
        case hangUp(reason: String)
        case schedule(Timer), cancel(Timer)
    }

    public private(set) var phase = Phase.connecting
    private var builder = TranscriptBuilder()
    private var last = Transcript()

    public init() {}

    public mutating func handle(_ input: Input) -> [Effect] {
        guard phase != .ended else { return [] }
        switch input {
        case .provider(let e): return handle(e)
        case .stop, .windowClosed: return stop()
        case .cancel: return end("canceled")
        case .hostGone: return end("host_gone")
        case .timer(.idle):
            guard phase == .signing else { return [] }
            return [.emit(.error(code: "idle", message: "The camera turned off because no signing was seen for a while.", fatal: false))] + stop()
        case .timer(.finish):
            guard phase == .finishing else { return [] }
            return keepAndEnd("stopped", note: .error(code: "finish_timeout", message: "Sign-Speak didn't confirm the last words in time.", fatal: false))
        case let .failed(code, message):
            return keepAndEnd("error", note: .error(code: code, message: message, fatal: true))
        }
    }

    private mutating func handle(_ e: SignSpeakEvent) -> [Effect] {
        switch e {
        case .waiting(let position):
            return [.emit(.state(.waiting, detail: position.map { "number \($0) in line" }))]
        case .admitted:
            guard phase == .connecting else { return [] }
            phase = .signing
            return [.startRecognition, .emit(.state(.signing)), .schedule(.idle)]
        case let .delta(item, segments):
            builder.delta(itemID: item, segments: segments)
            return changed()
        case let .done(item, text, segments, confidence):
            builder.done(itemID: item, text: text, segments: segments, confidence: confidence)
            if phase == .finishing { return end("stopped", with: finalTranscript()) }
            // Sign-Speak closed the utterance by itself: keep listening.
            return changed() + (phase == .signing ? [.startRecognition] : [])
        case let .error(code, message, fatal):
            return fatal ? handle(.failed(code: code, message: message))
                         : [.emit(.error(code: code, message: message, fatal: false))]
        case .ended(let reason):
            return keepAndEnd("error", note: .error(code: "session_ended", message: "Sign-Speak ended the session (\(reason)).", fatal: true))
        case .other: return []
        }
    }

    private mutating func stop() -> [Effect] {
        switch phase {
        case .connecting: return end("stopped")       // nothing was recorded yet
        case .signing:
            phase = .finishing
            return [.cancel(.idle), .stopRecognition, .cameraOff, .emit(.state(.finishing)), .schedule(.finish)]
        case .finishing, .ended: return []
        }
    }

    private mutating func changed() -> [Effect] {
        let now = builder.current
        guard now != last else { return [] }
        last = now
        return [.emit(.transcript(now))] + (phase == .signing ? [.schedule(.idle)] : [])
    }

    private func finalTranscript(unconfirmed: Bool = false) -> Transcript {
        var t = builder.current
        t.final = true; t.unconfirmed = unconfirmed
        return t
    }

    private mutating func keepAndEnd(_ reason: String, note: EngineEvent) -> [Effect] {
        let kept = builder.keepTentative()
        let t = finalTranscript(unconfirmed: kept)
        return [.emit(note)] + end(reason, with: t.locked.isEmpty ? nil : t)
    }

    private mutating func end(_ reason: String, with t: Transcript? = nil) -> [Effect] {
        phase = .ended
        return (t.map { [.emit(.transcript($0))] } ?? []) + [.cancel(.idle), .cancel(.finish), .cameraOff, .hangUp(reason: reason)]
    }
}
