/// What the user asked for.
public enum Focus: String, CaseIterable, Codable, Sendable {
  case drums, synth, pad, piano

  /// The model's instrument number: 128 is drums, the rest are General MIDI programs counted from 0.
  public var instrument: Int {
    switch self {
    case .drums: 128
    case .synth: 81  // saw lead
    case .pad: 89  // warm pad
    case .piano: 0
    }
  }

  var pitches: ClosedRange<Int> {
    switch self {
    case .drums: 35...59
    case .synth: 48...96
    case .pad: 36...84
    case .piano: 28...96
    }
  }

  public var name: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

  var words: String {
    switch self {
    case .drums: "drums"
    case .synth: "synth lead"
    case .pad: "synth pad chords"
    case .piano: "piano"
    }
  }
}

public enum Style: String, CaseIterable, Codable, Sendable {
  case indie = "Indie alternative rock"
  case prog = "Progressive rock"
  case dreamPop = "Dream pop"

  /// Short name for people. The raw value is worded for the model.
  public var title: String {
    switch self {
    case .indie: "Indie rock"
    case .prog: "Prog rock"
    case .dreamPop: "Dream pop"
    }
  }
}

public enum Meter: String, CaseIterable, Codable, Sendable {
  case fourFour = "4/4", threeFour = "3/4", fiveFour = "5/4", sevenEight = "7/8"

  /// Sixteenth notes in a bar.
  public var steps: Int {
    switch self {
    case .fourFour: 16
    case .threeFour: 12
    case .fiveFour: 20
    case .sevenEight: 14
    }
  }

  var parts: (count: Int, unit: Int) {
    let p = rawValue.split(separator: "/").map { Int($0)! }
    return (p[0], p[1])
  }
}

public struct Key: Equatable, Codable, Sendable {
  public enum Scale: String, CaseIterable, Codable, Sendable {
    case major, minor, dorian, mixolydian

    var intervals: Set<Int> {
      switch self {
      case .major: [0, 2, 4, 5, 7, 9, 11]
      case .minor: [0, 2, 3, 5, 7, 8, 10]
      case .dorian: [0, 2, 3, 5, 7, 9, 10]
      case .mixolydian: [0, 2, 4, 5, 7, 9, 10]
      }
    }
  }

  public static let names: [String] = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
  public var root: Int
  public var scale: Scale

  public init(root: Int, scale: Scale) { (self.root, self.scale) = (root, scale) }

  public var name: String { "\(Self.names[root]) \(scale.rawValue)" }
  func contains(_ pitch: Int) -> Bool { scale.intervals.contains((pitch - root + 12) % 12) }
}

public struct Request: Equatable, Codable, Sendable {
  public var focus = Focus.drums
  public var style = Style.indie
  public var text = ""
  public var key: Key? = nil
  public var bpm = 120.0
  public var bars = 4
  public var meter = Meter.fourFour

  /// The model stops making music when the description is very long.
  public static let maxText = 300

  public init() {}

  /// Worded like the captions the model was trained on. It ignores odd meters, so it always writes 4/4 and `Clip` cuts the bars.
  public var prompt: String {
    var parts = ["\(style.rawValue) \(focus.words)"]
    let text = text.prefix(Self.maxText).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    if !text.isEmpty { parts.append(text) }
    if let key, focus != .drums { parts.append("in \(key.name)") }
    return (parts + ["4/4 time", "\(Int(bpm.rounded())) BPM"]).joined(separator: ", ")
  }

  /// Every note the model may not use: other instruments, pitches out of range, pitches out of key, and starts off the beat.
  var bannedTokens: [Int] { bannedNotes + bannedOnsets }

  /// Starts that aren't on a sixteenth at this tempo. Left alone, most takes drift off the beat.
  private var bannedOnsets: [Int] {
    let step = 1500 / bpm, count = Tokens.durationBase - Tokens.textVocab
    let allowed = Set((0...Int(Double(count) / step)).map { Int((Double($0) * step).rounded()) })
    return (0..<count).filter { !allowed.contains($0) }.map { Tokens.textVocab + $0 }
  }

  private var bannedNotes: [Int] {
    (Tokens.noteBase..<Tokens.noteEnd).filter {
      let (instrument, pitch) = ($0 - Tokens.noteBase).quotientAndRemainder(dividingBy: Tokens.pitches)
      guard instrument == focus.instrument, focus.pitches.contains(pitch) else { return true }
      return focus != .drums && key.map { !$0.contains(pitch) } ?? false
    }
  }

  /// Enough music to find the bar line and still have the bars asked for.
  public var seconds: Double { Double(bars + 2) * 240 / bpm }
}
