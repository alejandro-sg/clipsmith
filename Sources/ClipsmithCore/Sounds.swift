import Accelerate
import Foundation

/// The sounds takes are played with: the drums and grand piano that come with Ableton Live, and a pad made here.
/// Live's samples are read where Live keeps them, and never copied. The licence for them is with Live.
public enum Sounds {
  /// One recording, and the notes and velocities that play it.
  struct Zone {
    var file: URL
    var keys: ClosedRange<Int>
    var velocities = 1...127
    var root: Int
    var cents = 0.0, gain = 0.0, pan = 0.0
    var loops = false
    /// Plays to its end, however short the note.
    var rings = false
    /// Notes in the same group cut each other off. 0 is no group.
    var group = 0
  }

  /// Zones that start and fade the same way, in seconds.
  struct Layer {
    var zones: [Zone]
    var attack = 0.0, release: Double
    /// How much quieter the softest note is, in decibels. Low where soft notes have their own recordings.
    var range: Double
  }

  /// A preset for the sampler in macOS, or nil if this Mac doesn't have the sounds for it.
  public static func preset(for focus: Focus, samples: URL? = liveSamples(), folder: URL = folder) throws -> URL? {
    let layers: [Layer]?
    switch focus {
    case .drums: layers = samples.map(kit)
    case .piano: layers = samples.map(piano)
    case .pad: layers = [try pad(in: folder)]
    case .synth: layers = nil
    }
    guard let layers, !layers.isEmpty else { return nil }
    let zones = layers.flatMap(\.zones)
    guard zones.allSatisfy({ FileManager.default.isReadableFile(atPath: $0.file.path) }) else { return nil }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "\(focus.rawValue).aupreset")
    try PropertyListSerialization.data(fromPropertyList: dictionary(layers), format: .xml, options: 0).write(to: url, options: .atomic)
    return url
  }

  public static let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".cache/clipsmith/sounds")

  /// The samples inside the newest Live on this Mac. Intro and Lite may not have them all.
  public static func liveSamples(in applications: URL = URL(fileURLWithPath: "/Applications")) -> URL? {
    let apps = (try? FileManager.default.contentsOfDirectory(at: applications, includingPropertiesForKeys: nil)) ?? []
    return apps.filter { $0.lastPathComponent.hasPrefix("Ableton Live") && $0.pathExtension == "app" }
      .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedDescending }
      .map { $0.appending(path: "Contents/App-Resources/Core Library/Samples") }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  // MARK: Drums

  /// Live's Dry Session Kit, on General MIDI notes. Levels and panning are close to the kit's own.
  static func kit(_ samples: URL) -> [Layer] {
    let drums = samples.appending(path: "One Shots/Drums")
    /// Files from soft to hard, each with the highest velocity that plays it.
    func hit(_ note: Int, _ files: [(String, Int)], boost: [Double] = [], gain: Double = 0, pan: Double = 0, up: Int = 0, group: Int = 0) -> [Zone] {
      var from = 1
      return files.enumerated().map { i, hit in
        defer { from = hit.1 + 1 }
        let gain = gain + (i < boost.count ? boost[i] : 0)
        return Zone(file: drums.appending(path: hit.0), keys: note...note, velocities: from...hit.1, root: note - up, gain: gain, pan: pan, rings: true, group: group)
      }
    }
    func tom(_ note: Int, _ inches: Int, pan: Double, up: Int = 0) -> [Zone] {
      hit(note, [("Tom/Tom Stick Hit Soft Dry Session \(inches).aif", 80), ("Tom/Tom Stick Hit Hard Dry Session \(inches).aif", 127)], pan: pan, up: up)
    }
    func ride(_ note: Int) -> [Zone] {
      hit(note, [
        ("Ride/Ride Stick Mid Soft Dry Session.aif", 40), ("Ride/Ride Stick Mid Medium Dry Session.aif", 100),
        ("Ride/Ride Stick Mid Hard Dry Session.aif", 127),
      ], gain: 0, pan: 0.34)
    }
    let snare = [("Soft", 30), ("Medium", 84), ("Hard", 127)].map { ("Snare/Snare Stick Hit \($0) Dry Session.aif", $1) }
    let zones: [[Zone]] = [
      hit(36, [("Kick/Kick Felt Soft Dry Session.aif", 72), ("Kick/Kick Felt Hard Dry Session.aif", 127)]),
      hit(37, [("Rim/Rim Sidestick Soft Dry Session.aif", 72), ("Rim/Rim Sidestick Hard Dry Session.aif", 127)]),
      hit(38, snare, boost: [16, 11]),
      hit(39, [("Snare/Snare Stick Hit Rim 2 Dry Session.aif", 127)]),  // the kit has no clap
      tom(41, 16, pan: -0.3), tom(43, 14, pan: -0.2), tom(45, 12, pan: 0), tom(47, 12, pan: 0.05, up: 2),
      tom(48, 10, pan: 0.14), tom(50, 10, pan: 0.2, up: 2),
      hit(49, [("Cymbal/Crash Dry Session Soft 1.aif", 84), ("Cymbal/Crash Dry Session Hard 1.aif", 127)], gain: -1, pan: 0.36),
      hit(52, [("Cymbal/Crash Dry Session Hard 2.aif", 127)], gain: -2, pan: -0.3, up: -3),
      hit(55, [("Cymbal/Crash Dry Session Hard 1.aif", 127)], gain: -7, pan: 0.2, up: 5),
      hit(57, [("Cymbal/Crash Dry Session Doft 2.aif", 84), ("Cymbal/Crash Dry Session Hard 2.aif", 127)], gain: -1, pan: -0.3),
      ride(51), ride(59),
      hit(53, [("Ride/Ride Bell Stick Alternative Rock.aif", 127)], gain: -4, pan: 0.34),
      hit(56, [("Bell/Cowbell Mid Stick Dry Session.aif", 127)], gain: -6),
      hit(54, [("Tambourine/Tamb Hit Soft.aif", 84), ("Tambourine/Tamb Hit Hard.aif", 127)], gain: -4, pan: 0.2),
      hit(58, [("Shaker/Cabasa LD.aif", 127)], gain: -4, pan: -0.2),  // in place of a vibraslap
      hit(42, [("Hihat/Hihat Closed Stick Tip Soft 1.aif", 72), ("Hihat/Hihat Closed Stick Tip Medium.aif", 127)], gain: -1, pan: -0.14, group: 1),
      hit(44, [("Hihat/Hihat Foot Soft.aif", 72), ("Hihat/Hihat Foot Hard.aif", 127)], gain: -1, pan: -0.14, group: 1),
      hit(46, [("Hihat/Hihat Open Stick Tip Soft 1.aif", 63), ("Hihat/Hihat Open Stick Tip Hard 1.aif", 127)], gain: 5, pan: -0.14, group: 1),
    ]
    return [Layer(zones: zones.flatMap { $0 }, release: 0.05, range: 14)]
  }

  // MARK: Piano

  /// Live's Grand Piano. The loudest of its four strengths is left out: takes don't play that hard.
  static func piano(_ samples: URL) -> [Layer] {
    // Each recording's name, its note, and how far it is out of tune, from Live's own rack.
    let notes: [(String, Int, Double)] = [
      ("E0", 28, 2), ("G0", 31, -2), ("A0", 33, -4), ("C1", 36, -7), ("D#1", 39, -5), ("F#1", 42, -5), ("A1", 45, -5),
      ("C2", 48, -7), ("D#2", 51, -8), ("F#2", 54, -6), ("A2", 57, -7), ("C3", 60, -7), ("D#3", 63, -8), ("F#3", 66, -8),
      ("A3", 69, -11), ("C4", 72, -10), ("D#4", 75, -10), ("F#4", 78, -11), ("A4", 81, -12), ("C5", 84, -12), ("D#5", 87, -9),
      ("F#5", 90, -18), ("G#5", 92, -12), ("B5", 95, -23), ("D6", 98, -21),
    ]
    var zones: [Zone] = [], from = 0
    for (i, note) in notes.enumerated() {
      let to = i + 1 < notes.count ? (note.1 + notes[i + 1].1) / 2 : 127
      for (strength, velocities, gain) in [("p", 1...58, -10.0), ("mf", 59...86, -6), ("f", 87...127, -3)] {
        zones.append(Zone(
          file: samples.appending(path: "Multisamples/Grand Piano/GrandPiano \(note.0) \(strength).aif"),
          keys: from...to, velocities: velocities, root: note.1, cents: note.2, gain: gain, loops: note.1 < 84))
      }
      from = to + 1
    }
    return [Layer(zones: zones, release: 0.35, range: 14)]
  }

  // MARK: Pad

  static let rate = 44100
  private static let padRoots = Array(stride(from: 36, through: 84, by: 6))

  /// A warm pad made of many slightly detuned partials, written once and then reused.
  static func pad(in folder: URL) throws -> Layer {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let zones = try padRoots.map { root in
      let file = folder.appending(path: "pad-1-\(root).wav")  // change the number when the sound changes
      if !FileManager.default.fileExists(atPath: file.path) { try wav(padLoop(root)).write(to: file, options: .atomic) }
      return Zone(file: file, keys: (root == 36 ? 0 : root - 3)...(root == 84 ? 127 : root + 2), root: root, loops: true)
    }
    return Layer(zones: zones, attack: 0.18, release: 0.9, range: 20)
  }

  /// Three seconds of one note, left and right. It is built from whole cycles, so its end runs into its start without a click.
  /// The method is Nasca Octavian Paul's PADsynth: spread each partial into a small band with random phases.
  static func padLoop(_ root: Int) -> [[Float]] {
    let log = 17, size = 1 << log, half = size / 2
    let pitch = 440 * pow(2, Double(root - 69) / 12), bin = Double(rate) / Double(size)
    var level = [Double](repeating: 0, count: half)
    for partial in 1...64 {
      let centre = pitch * Double(partial)
      if centre > 9000 { break }
      // Even partials are softer, for a rounder tone, and the top falls away like a low-pass filter.
      let amount = (partial % 2 == 0 ? 0.6 : 1) / pow(Double(partial), 1.1) * exp(-centre / 1500)
      let width = max(centre * (pow(2, 16.0 / 1200) - 1), 0.5) / bin
      for i in max(1, Int(centre / bin - 4 * width))...min(half - 1, Int(centre / bin + 4 * width) + 1) {
        level[i] += amount / width.squareRoot() * exp(-pow((Double(i) - centre / bin) / width, 2))
      }
    }
    var random = SeededRandom(seed: UInt64(root))
    let setup = vDSP_create_fftsetup(vDSP_Length(log), FFTRadix(kFFTRadix2))!
    defer { vDSP_destroy_fftsetup(setup) }
    let sides = (0..<2).map { _ -> [Float] in
      var real = [Float](repeating: 0, count: half), imaginary = real, out = [Float](repeating: 0, count: size)
      for i in 1..<half {
        let phase = Double.random(in: 0..<(2 * .pi), using: &random)
        real[i] = Float(level[i] * cos(phase))
        imaginary[i] = Float(level[i] * sin(phase))
      }
      real.withUnsafeMutableBufferPointer { r in
        imaginary.withUnsafeMutableBufferPointer { i in
          var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
          vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log), FFTDirection(kFFTDirection_Inverse))
          out.withUnsafeMutableBytes { vDSP_ztoc(&split, 1, $0.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half)) }
        }
      }
      return out
    }
    // Even loudness across notes, with room above for several at once.
    let power = sides.joined().reduce(0) { $0 + Double($1 * $1) } / Double(2 * size)
    let scale = Float(0.12 / power.squareRoot())
    return sides.map { $0.map { max(-1, min(1, $0 * scale)) } }
  }

  /// A 16-bit WAV file.
  static func wav(_ channels: [[Float]]) -> Data {
    func bytes(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(value >> (8 * $0) & 0xFF) } }
    let frame = channels.count * 2, size = channels[0].count * frame
    var data = Data(Array("RIFF".utf8) + bytes(36 + size, 4) + Array("WAVEfmt ".utf8) + bytes(16, 4) + bytes(1, 2))
    data += bytes(channels.count, 2) + bytes(rate, 4) + bytes(rate * frame, 4) + bytes(frame, 2) + bytes(16, 2) + Array("data".utf8) + bytes(size, 4)
    var samples: [Int16] = []
    samples.reserveCapacity(size / 2)
    for i in channels[0].indices { for channel in channels { samples.append(Int16(channel[i] * 32767).littleEndian) } }
    samples.withUnsafeBytes { data.append(contentsOf: $0) }
    return data
  }

  /// The gain written in an AIFF file's instrument chunk, in decibels. Live ignores it and the sampler adds it, up to 24 dB
  /// for the piano, so the preset takes it off again.
  static func headerGain(_ file: URL) -> Double {
    guard let handle = try? FileHandle(forReadingFrom: file), let data = try? handle.read(upToCount: 4096) else { return 0 }
    let bytes = [UInt8](data)
    guard bytes.starts(with: Array("FORM".utf8)) else { return 0 }
    var at = 12
    while at + 16 <= bytes.count {
      let size = bytes[(at + 4)..<(at + 8)].reduce(0) { $0 << 8 | Int($1) }
      if bytes[at..<(at + 4)].elementsEqual("INST".utf8) { return Double(Int16(bitPattern: UInt16(bytes[at + 14]) << 8 | UInt16(bytes[at + 15]))) }
      at += 8 + size + size % 2
    }
    return 0
  }

  // MARK: Preset

  /// The sampler's own preset format, with only the parts used here.
  static func dictionary(_ layers: [Layer]) -> [String: Any] {
    var files: [String: String] = [:], ids: [String: Int] = [:], id = 0
    let parts = layers.enumerated().map { index, layer -> [String: Any] in
      let zones = layer.zones.map { zone -> [String: Any] in
        let path = zone.file.path, waveform = ids[path] ?? 0x1000_0001 + ids.count
        ids[path] = waveform
        files["Sample:\(waveform)"] = path
        id += 1
        return [
          "ID": id, "enabled": true, "waveform": waveform, "root key": zone.root,
          "min key": zone.keys.lowerBound, "max key": zone.keys.upperBound,
          "min vel": zone.velocities.lowerBound, "max vel": zone.velocities.upperBound,
          "fine tune": zone.cents, "gain": zone.gain - headerGain(zone.file), "pan": zone.pan, "loop enabled": zone.loops,
          "trigger mode": zone.rings ? 1 : 0, "key group": zone.group,
        ]
      }
      func link(_ id: Int, _ source: Int, _ destination: Int, _ scale: Double, _ transform: Int, inverse: Bool = false) -> [String: Any] {
        ["ID": id, "control": 0, "enabled": true, "inverse": inverse, "source": source, "destination": destination, "scale": scale, "transform": transform]
      }
      let (pitch, gain) = (0x30B0_0000, 0x5010_0000)
      let stages: [[String: Any]] = [0, layer.attack, 0, 0, nil, 0, layer.release].enumerated().map { stage, time in
        guard let time else { return ["stage": stage, "level": 1.0] }
        return ["stage": stage, "curve": stage == 1 ? 22 : 20, "time": time]
      }
      return [
        "ID": index, "Zones": zones,
        "Amplifier": ["ID": 0, "enabled": true], "Oscillator": ["ID": 0, "enabled": true],
        "Filters": ["ID": 0, "enabled": false, "cutoff": 20000.0, "resonance": -3.0],
        "LFOs": [["ID": 0, "enabled": false]],
        "Envelopes": [["ID": 0, "enabled": true, "Stages": stages]],
        // The key sets the pitch. The velocity and the envelope set the level.
        "Connections": [
          link(0, 300, pitch, 12800, 1), link(1, 301, gain, -layer.range, 2, inverse: true),
          link(2, 0x2000_0000, gain, -96, 1, inverse: true),
        ],
      ]
    }
    return [
      "AU version": 1.0, "manufacturer": 0x6170_706C, "type": 0x6175_6D75, "subtype": 0x7361_6D70, "version": 0,
      "name": "Clipsmith", "voice count": 64, "coarse tune": 0, "fine tune": 0.0, "gain": 0.0, "pan": 0.0, "output": 0,
      "file-references": files, "Instrument": ["name": "Clipsmith", "Layers": parts] as [String: Any],
    ]
  }
}
