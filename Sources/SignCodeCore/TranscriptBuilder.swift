import Foundation

public struct Segment: Equatable {
    public enum Status: String { case tentative, finalizing, final }
    public var id: String
    public var text: String
    /// nil when the provider doesn't lock phrases while signing.
    public var status: Status?
    public init(id: String, text: String, status: Status?) { self.id = id; self.text = text; self.status = status }
}

/// Builds the running transcript from Sign-Speak's per-utterance snapshots.
/// Words are never rewritten here: they are Sign-Speak's, joined by spaces.
public struct TranscriptBuilder {
    private var finished: [String] = []          // text of utterances that are done
    private var finishedIDs = Set<String>()
    private var lockedNow: [Segment] = []        // locked phrases of the current one
    private var tentative = ""
    private var uncertain: [String] = []
    private var readings: [String] = []          // tentative readings since the last lock
    private var confidence: Double?

    public init() {}

    public var current: Transcript {
        Transcript(locked: Self.join(finished + lockedNow.map(\.text)), tentative: tentative,
                   uncertain: uncertain, confidence: confidence)
    }

    public mutating func delta(itemID: String, segments: [Segment]) {
        guard !finishedIDs.contains(itemID) else { return }
        for s in segments where s.status == .final && !lockedNow.contains(where: { $0.id == s.id }) {
            flagUncertain(in: s.text)
            lockedNow.append(s)
        }
        tentative = Self.join(segments.filter { $0.status != .final }.map(\.text))
        if !tentative.isEmpty && readings.last != tentative { readings.append(tentative) }
    }

    /// The utterance is over. Sign-Speak's final text is the authority, even
    /// where it differs from phrases locked earlier.
    public mutating func done(itemID: String, text: String, segments: [Segment], confidence: Double?) {
        guard finishedIDs.insert(itemID).inserted else { return }
        for s in segments where !lockedNow.contains(where: { $0.id == s.id }) { flagUncertain(in: s.text) }
        let whole = text.trimmingCharacters(in: .whitespacesAndNewlines)
        finished.append(whole.isEmpty ? Self.join(segments.map(\.text)) : whole)
        lockedNow = []; tentative = ""; readings = []
        self.confidence = confidence
    }

    /// The final text isn't coming: keep the last tentative reading instead of
    /// losing it. Returns whether there was anything to keep.
    public mutating func keepTentative() -> Bool {
        let kept = !tentative.isEmpty
        finished += lockedNow.map(\.text) + (kept ? [tentative] : [])
        lockedNow = []; tentative = ""; readings = []
        return kept
    }

    private mutating func flagUncertain(in text: String) {
        uncertain += Self.uncertainWords(in: text, readings: readings)
        readings = []
    }

    /// Words the recognizer was unsure of, judged from the readings that led to
    /// a phrase. Counting starts where a word first appeared, so words signed
    /// later aren't penalised. A word is uncertain if it never appeared before
    /// locking (2+ readings), or then vanished from over 40% of them (3+).
    static func uncertainWords(in text: String, readings: [String]) -> [String] {
        let sets = readings.map { Set($0.split(whereSeparator: \.isWhitespace).map { key(String($0)) }) }
        return text.split(whereSeparator: \.isWhitespace).map(String.init).compactMap { raw in
            let w = key(raw)
            guard w.count > 1 else { return nil }
            guard let first = sets.firstIndex(where: { $0.contains(w) }) else { return sets.count >= 2 ? w : nil }
            let later = sets[first...]
            let kept = Double(later.filter { $0.contains(w) }.count) / Double(later.count)
            return later.count >= 3 && kept < 0.6 ? w : nil
        }
    }

    static func key(_ w: String) -> String { w.lowercased().trimmingCharacters(in: .punctuationCharacters) }
    static func join(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " ")
    }
}
