/// Why a take wasn't used.
public enum Rejection: Error, Equatable {
  case malformed, tooFewNotes, looseTiming, tooShort
}

/// One note on the sixteenth-note grid.
public struct ClipNote: Equatable, Sendable {
  public var step, length, pitch, velocity: Int
}

/// A take, fitted to bars and ready for Live.
public struct Clip: Equatable, Sendable {
  public var focus: Focus
  public var meter: Meter
  public var bpm: Double
  public var bars: Int
  public var swing: Double
  public var notes: [ClipNote]
  /// Pitches the user switched off. They stay in `notes` so they can come back.
  public var muted: Set<Int> = []
  /// How steady the take was, and at what tempo the model really played it.
  public var score: Double
  public var sourceTempo: Double

  public var audible: [ClipNote] { notes.filter { !muted.contains($0.pitch) } }

  /// Length in sixteenths.
  public var length: Int { bars * meter.steps }

  init(_ raw: [RawNote], _ request: Request, seed: Int = 0) throws {
    let onsets = Set(raw.map(\.onset)).sorted().map { Double($0) * 10 }
    guard onsets.count >= (request.focus == .pad ? 4 : 8) else { throw Rejection.tooFewNotes }
    guard let groove = Groove.find(onsets, near: request.bpm) else { throw Rejection.looseTiming }

    var notes = raw.map { note in
      let start = groove.step(at: Double(note.onset) * 10)
      let length = Double(note.duration) * 10 / (15000 / groove.tempo)
      return ClipNote(step: start, length: max(1, Int(length.rounded())), pitch: Self.kitPitch(note.pitch, request.focus), velocity: 0)
    }
    let barLine = Self.barLine(notes, request.focus)
    for i in notes.indices { notes[i].step -= barLine }
    notes = try Self.arrange(notes, bars: request.bars, meter: request.meter)

    (focus, meter, bpm, bars) = (request.focus, request.meter, request.bpm, request.bars)
    (swing, score, sourceTempo) = (groove.swing, groove.score, groove.tempo)
    self.notes = Self.clean(notes, length: request.bars * request.meter.steps)
    var random = SeededRandom(seed: UInt64(seed))
    for i in self.notes.indices {
      self.notes[i].velocity = Self.velocity(self.notes[i], focus, meter, &random)
    }
  }

  /// Moves everything in the loop. For when the guess at beat one was wrong.
  public func nudged(by steps: Int) -> Clip {
    var clip = self
    for i in clip.notes.indices {
      let step = (clip.notes[i].step + steps) % length
      clip.notes[i].step = step < 0 ? step + length : step
    }
    clip.notes.sort { ($0.step, $0.pitch) < ($1.step, $1.pitch) }
    return clip
  }

  /// Folds the two General MIDI kicks and snares into the pads Live's kits use.
  private static func kitPitch(_ pitch: Int, _ focus: Focus) -> Int {
    guard focus == .drums else { return pitch }
    return [35: 36, 40: 38][pitch] ?? pitch
  }

  /// Guesses which sixteenth starts the bar: kick on one and snare on two and four, or the longest notes.
  private static func barLine(_ notes: [ClipNote], _ focus: Focus) -> Int {
    let first = notes.map(\.step).min()!
    func weight(_ offset: Int) -> Double {
      notes.reduce(offset == 0 ? 1 : 0) { sum, note in
        let position = ((note.step - first - offset) % 16 + 16) % 16
        guard focus == .drums else {
          return sum + Double(min(note.length, 16)) * (position == 0 ? 1 : position == 8 ? 0.5 : 0)
        }
        switch (note.pitch, position) {
        case (36, 0), (49, 0), (57, 0): return sum + 2
        case (36, 8): return sum + 0.5
        case (38, 4), (38, 12): return sum + 1.5
        case (36, 4), (36, 12), (38, 0), (38, 8): return sum - 0.5
        default: return sum
        }
      }
    }
    let best = (0..<16).max { (weight($0), -$0) < (weight($1), -$1) }!
    return first + best
  }

  /// Picks the fullest stretch of whole bars, repeats it if it's short, and cuts or extends bars for odd meters.
  private static func arrange(_ notes: [ClipNote], bars: Int, meter: Meter) throws -> [ClipNote] {
    var byBar: [Int: [ClipNote]] = [:]
    for note in notes where note.step >= 0 { byBar[note.step / 16, default: []].append(note) }
    guard let last = notes.map(\.step).max(), last >= 0 else { throw Rejection.tooShort }
    // The final bar counts only if the take got near its end.
    let whole = last % 16 >= 11 ? last / 16 + 1 : last / 16
    guard whole >= 1 else { throw Rejection.tooShort }
    var span = bars
    while span > whole { span = max(1, span / 2) }
    let start = (0...(whole - span)).max { a, b in
      func emptiest(_ s: Int) -> Int { (s..<(s + span)).map { byBar[$0]?.count ?? 0 }.min()! }
      return (emptiest(a), -a) < (emptiest(b), -b)
    }!
    guard (start..<(start + span)).contains(where: { byBar[$0] != nil }) else { throw Rejection.tooShort }

    var out: [ClipNote] = []
    for bar in 0..<bars {
      let source = start + bar % span
      for var note in byBar[source] ?? [] {
        let position = note.step - source * 16
        for place in [position, position + 16] where place < meter.steps {
          note.step = bar * meter.steps + place
          out.append(note)
        }
      }
    }
    return out
  }

  /// Sorts, removes doubles, and ends a note before the same pitch starts again or the loop ends.
  private static func clean(_ notes: [ClipNote], length: Int) -> [ClipNote] {
    var out: [ClipNote] = []
    for (_, group) in Dictionary(grouping: notes, by: \.pitch) {
      let starts = Dictionary(grouping: group, by: \.step).mapValues { $0.max { $0.length < $1.length }! }
      let steps = starts.keys.sorted()
      for (i, step) in steps.enumerated() {
        var note = starts[step]!
        note.length = min(note.length, (i + 1 < steps.count ? steps[i + 1] : length) - step)
        out.append(note)
      }
    }
    return out.sorted { ($0.step, $0.pitch) < ($1.step, $1.pitch) }
  }

  /// The model has no velocity, so this follows the beat: strong on one, softer between beats.
  private static func velocity(_ note: ClipNote, _ focus: Focus, _ meter: Meter, _ random: inout SeededRandom) -> Int {
    let position = note.step % meter.steps
    let accent = position == 0 ? 8 : position % 4 == 0 ? 4 : position % 2 == 0 ? -6 : -16
    let base: Int
    switch (focus, note.pitch) {
    case (.drums, 36), (.drums, 38), (.drums, 39), (.drums, 49), (.drums, 57): base = 108
    case (.drums, 42), (.drums, 44), (.drums, 46): base = 84
    case (.drums, _): base = 96
    case (.pad, _): base = 72
    default: base = 86
    }
    let spread = focus == .pad ? accent / 2 : accent
    return min(127, max(1, base + spread + Int.random(in: -4...4, using: &random)))
  }
}

/// SplitMix64, so the same seed always gives the same velocities.
struct SeededRandom: RandomNumberGenerator {
  private var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
