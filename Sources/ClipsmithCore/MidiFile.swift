import Foundation

extension Clip {
  static let ticksPerStep = 120  // 480 to a beat

  /// Start of a sixteenth in ticks, with the take's own swing.
  func tick(_ step: Int) -> Int {
    step * Self.ticksPerStep + (step % 2 == 1 ? Int(((swing - 0.5) * 2 * Double(Self.ticksPerStep)).rounded()) : 0)
  }

  /// The notes that sound, in ticks, cut at the loop's end.
  var timed: [(start: Int, end: Int, pitch: Int, velocity: Int)] {
    audible.map { (tick($0.step), min(tick($0.step + $0.length), length * Self.ticksPerStep), $0.pitch, $0.velocity) }
  }

  /// A Standard MIDI File with one track. It ends exactly at the loop's end. The name is for the clip in Live.
  public func midiFile(named name: String = "") -> Data {
    var events: [(tick: Int, order: Int, bytes: [UInt8])] = []
    for note in timed {
      events.append((note.start, 1, [0x90, UInt8(note.pitch), UInt8(note.velocity)]))
      events.append((note.end, 0, [0x80, UInt8(note.pitch), 0]))
    }
    events.sort { ($0.tick, $0.order, $0.bytes[1]) < ($1.tick, $1.order, $1.bytes[1]) }

    let tempo = Int((60_000_000 / bpm).rounded())
    let unit = UInt8(meter.parts.unit.trailingZeroBitCount)
    var track: [UInt8] = [0, 0xFF, 0x51, 3] + [16, 8, 0].map { UInt8(tempo >> $0 & 0xFF) }
    let text = Array(name.utf8)
    if !text.isEmpty { track += [0, 0xFF, 0x03] + Self.variableLength(text.count) + text }
    // 4/4 is assumed anyway, and saying so makes Live add markers to the Arrangement.
    if meter != .fourFour { track += [0, 0xFF, 0x58, 4, UInt8(meter.parts.count), unit, 24, 8] }
    var now = 0
    for event in events {
      track += Self.variableLength(event.tick - now) + event.bytes
      now = event.tick
    }
    track += Self.variableLength(length * Self.ticksPerStep - now) + [0xFF, 0x2F, 0]

    let size = [24, 16, 8, 0].map { UInt8(track.count >> $0 & 0xFF) }
    let header: [UInt8] = Array("MThd".utf8) + [0, 0, 0, 6, 0, 0, 0, 1, 0x01, 0xE0]
    return Data(header + Array("MTrk".utf8) + size + track)
  }

  private static func variableLength(_ value: Int) -> [UInt8] {
    var bytes = [UInt8(value & 0x7F)], rest = value >> 7
    while rest > 0 {
      bytes.insert(UInt8(rest & 0x7F) | 0x80, at: 0)
      rest >>= 7
    }
    return bytes
  }
}
