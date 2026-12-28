/// A note as the model writes it. Times are in 10 ms steps.
public struct RawNote: Equatable, Sendable {
  public let onset, duration, instrument, pitch: Int
}

/// MIDI-LLM's token IDs. The layout is from anticipation/vocab.py by John Thickstun (Apache-2.0), commit af37397:
/// https://github.com/jthickstun/anticipation
enum Tokens {
  static let textVocab = 128256  // MIDI tokens follow Llama 3.2's own vocabulary
  static let midiStart = textVocab + 55026
  static let endOfText = 128001
  static let pitches = 128
  static let durationBase = textVocab + 10000
  static let noteBase = durationBase + 1000
  static let noteEnd = noteBase + pitches * 129

  /// Each note is three tokens: onset, duration, then instrument and pitch together.
  static func decode(_ tokens: [Int]) -> (notes: [RawNote], malformed: Int) {
    let tokens = tokens.prefix { $0 != endOfText }
    var notes: [RawNote] = [], malformed = 0
    for i in stride(from: 0, to: tokens.count - 2, by: 3) {
      let (onset, duration, note) = (tokens[i], tokens[i + 1], tokens[i + 2])
      if textVocab..<durationBase ~= onset, durationBase..<noteBase ~= duration, noteBase..<noteEnd ~= note {
        let (instrument, pitch) = (note - noteBase).quotientAndRemainder(dividingBy: pitches)
        notes.append(RawNote(onset: onset - textVocab, duration: max(1, duration - durationBase), instrument: instrument, pitch: pitch))
      } else {
        malformed += 1
      }
    }
    return (notes, malformed)
  }
}
