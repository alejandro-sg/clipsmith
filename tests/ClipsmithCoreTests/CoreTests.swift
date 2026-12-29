import Foundation
import Testing
@testable import ClipsmithCore

/// A steady rock beat: kick on 1 and 3, snare on 2 and 4, eighth-note hats. Times are in the model's 10 ms steps.
private func beat(bpm: Double, bars: Int, lead: Double = 0, swing: Double = 0.5) -> [RawNote] {
  let step = 6000 / bpm / 4
  var notes: [RawNote] = []
  for s in 0..<(bars * 16) {
    let pair = Double(s / 2) * 2 * step + (s % 2 == 1 ? swing * 2 * step : 0)
    let onset = Int((lead + pair).rounded())
    func hit(_ pitch: Int) { notes.append(RawNote(onset: onset, duration: 5, instrument: 128, pitch: pitch)) }
    if s % 8 == 0 { hit(36) }
    if s % 8 == 4 { hit(38) }
    if s % 2 == 0 || swing != 0.5 { hit(42) }
  }
  return notes
}

private func request(_ focus: Focus = .drums, bpm: Double = 120, bars: Int = 2, meter: Meter = .fourFour) -> Request {
  var r = Request()
  (r.focus, r.bpm, r.bars, r.meter) = (focus, bpm, bars, meter)
  return r
}

private func hits(_ clip: Clip, _ pitch: Int) -> [Int] { clip.notes.filter { $0.pitch == pitch }.map(\.step) }

// MARK: decoding

@Test func decodesUpstreamLayout() throws {
  let t = 128256
  let tokens = [t, t + 10057, t + 11000 + 27 * 128 + 55, t + 9999, t + 10999, t + 11000 + 128 * 128 + 127, 128001, t, t, t]
  let (notes, bad) = Tokens.decode(tokens)
  #expect(notes == [RawNote(onset: 0, duration: 57, instrument: 27, pitch: 55), RawNote(onset: 9999, duration: 999, instrument: 128, pitch: 127)])
  #expect(bad == 0)
  #expect(Tokens.decode([t, t, t, 5, 6]).malformed == 1)
}

@Test func bansEveryNoteOutsideFocusAndKey() {
  var r = request(.pad)
  r.key = Key(root: 2, scale: .major)
  let banned = Set(r.bannedTokens)
  let allowed = (Tokens.noteBase..<Tokens.noteEnd).filter { !banned.contains($0) }.map { $0 - Tokens.noteBase }
  #expect(!allowed.isEmpty)
  #expect(allowed.allSatisfy { $0 / 128 == 89 && [2, 4, 6, 7, 9, 11, 1].contains($0 % 128 % 12) })
  r.focus = .drums
  let drums = Set(Tokens.noteBase..<Tokens.noteEnd).subtracting(r.bannedTokens)
  #expect(drums.allSatisfy { ($0 - Tokens.noteBase) / 128 == 128 })
  #expect(drums.contains(Tokens.noteBase + 128 * 128 + 37))
  r.bpm = 95  // a sixteenth is 15.79 steps of 10 ms
  let onsets = Set(Tokens.textVocab..<Tokens.durationBase).subtracting(r.bannedTokens).map { $0 - Tokens.textVocab }.sorted()
  #expect(onsets.prefix(5) == [0, 16, 32, 47, 63] && onsets.last! > 9980)
}

@Test func promptNamesStyleKeyMeterAndTempo() {
  var r = request(.pad, bpm: 95)
  (r.style, r.key, r.text) = (.dreamPop, Key(root: 2, scale: .major), "slow and hazy")
  #expect(r.prompt == "Dream pop synth pad chords, slow and hazy, in D major, 4/4 time, 95 BPM")
}

// MARK: timing

@Test(arguments: [88.0, 120, 131.5]) func findsTempoAndBeat(bpm: Double) throws {
  let clip = try Clip(beat(bpm: bpm, bars: 4, lead: 37), request(bpm: bpm))
  #expect(abs(clip.sourceTempo - bpm) / bpm < 0.01)
  #expect(hits(clip, 36) == [0, 8, 16, 24])
  #expect(hits(clip, 38) == [4, 12, 20, 28])
  #expect(hits(clip, 42).count == 16)
}

@Test func usesTheTakesOwnTempo() throws {
  let clip = try Clip(beat(bpm: 108, bars: 5), request(bpm: 125))
  #expect(abs(clip.sourceTempo - 108) < 1)
  #expect(hits(clip, 38) == [4, 12, 20, 28])
}

@Test func findsBarStartAfterPickup() throws {
  // Starts on beat 2, so the first kick isn't the first note.
  let notes = beat(bpm: 120, bars: 5).filter { $0.onset >= 50 }
  #expect(hits(try Clip(notes, request()), 36).first == 0)
  #expect(hits(try Clip(notes, request()), 38) == [4, 12, 20, 28])
}

@Test func keepsSwing() throws {
  let clip = try Clip(beat(bpm: 90, bars: 4, swing: 0.62), request(bpm: 90))
  #expect(abs(clip.swing - 0.62) < 0.05)
}

@Test func rejectsLooseTiming() {
  var random = SeededRandom(seed: 5)
  let loose = (0..<80).map { _ in RawNote(onset: Int.random(in: 0..<1000, using: &random), duration: 5, instrument: 128, pitch: 42) }
  #expect(throws: Rejection.self) { try Clip(loose, request()) }
  #expect(throws: Rejection.self) { try Clip([], request()) }
  #expect(throws: Rejection.self) { try Clip(Array(beat(bpm: 120, bars: 4).prefix(6)), request()) }
}

@Test func shortTakeLoopsToFill() throws {
  let clip = try Clip(beat(bpm: 120, bars: 2), request(bars: 4))
  #expect(hits(clip, 36) == [0, 8, 16, 24, 32, 40, 48, 56])
}

@Test(arguments: Meter.allCases) func oddMetersKeepTheBarLength(meter: Meter) throws {
  let clip = try Clip(beat(bpm: 120, bars: 4), request(meter: meter))
  #expect(clip.length == 2 * meter.steps)
  #expect(clip.notes.allSatisfy { $0.step >= 0 && $0.step + $0.length <= clip.length })
  #expect(hits(clip, 36).contains(meter.steps))  // bar two still starts with the kick
}

@Test func nudgeWrapsAround() throws {
  let clip = try Clip(beat(bpm: 120, bars: 4), request())
  #expect(Set(hits(clip.nudged(by: -4), 38)) == [0, 8, 16, 24])
  #expect(clip.nudged(by: 4).nudged(by: -4).notes == clip.notes)
}

@Test func velocityFollowsTheBeat() throws {
  let clip = try Clip(beat(bpm: 120, bars: 4), request())
  let hats = clip.notes.filter { $0.pitch == 42 }
  func mean(_ n: [ClipNote]) -> Double { Double(n.map(\.velocity).reduce(0, +)) / Double(n.count) }
  #expect(mean(hats.filter { $0.step % 4 == 0 }) > mean(hats.filter { $0.step % 4 == 2 }) + 5)
  #expect(clip.notes.allSatisfy { (1...127).contains($0.velocity) })
  #expect(try Clip(beat(bpm: 120, bars: 4), request()).notes == clip.notes)
}

@Test func samePitchNeverOverlaps() throws {
  let notes = (0..<32).map { RawNote(onset: Int((Double($0) * 25).rounded()), duration: 90, instrument: 0, pitch: 60) }
  let clip = try Clip(notes, request(.piano))
  for (a, b) in zip(clip.notes, clip.notes.dropFirst()) { #expect(a.step + a.length <= b.step) }
}

@Test func mutedPitchesStayOutOfTheFile() throws {
  var clip = try Clip(beat(bpm: 120, bars: 4), request())
  let full = clip.midiFile()
  clip.muted = [42]
  #expect(clip.audible.allSatisfy { $0.pitch != 42 } && !clip.audible.isEmpty)
  var without = clip
  (without.muted, without.notes) = ([], clip.audible)
  #expect(clip.midiFile() == without.midiFile() && clip.midiFile() != full)
  clip.muted = []
  #expect(clip.midiFile() == full)
}

// MARK: MIDI file

@Test func midiFileIsExact() throws {
  var clip = try Clip(beat(bpm: 120, bars: 4), request(bpm: 120, meter: .sevenEight))
  clip.bpm = 125
  let data = [UInt8](clip.midiFile())
  #expect(Array(data.prefix(14)) == [0x4D, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 0, 0, 1, 1, 0xE0])
  #expect(data.count == 22 + Int(data[18]) << 24 + Int(data[19]) << 16 + Int(data[20]) << 8 + Int(data[21]))
  #expect(data.suffix(3) == [0xFF, 0x2F, 0])
  let tempo: [UInt8] = [0xFF, 0x51, 3, 0x07, 0x53, 0x00]  // 480000 microseconds
  #expect(data.indices.contains { data[$0...].starts(with: tempo) })
  #expect(data.indices.contains { data[$0...].starts(with: [0xFF, 0x58, 4, 7, 3]) })
  let named = [UInt8](clip.midiFile(named: "Pad"))
  #expect(named.count == data.count + 7 && named.indices.contains { named[$0...].starts(with: [0, 0xFF, 3, 3] + Array("Pad".utf8)) })
  clip.meter = .fourFour
  let plain = [UInt8](clip.midiFile())
  #expect(!plain.indices.contains { plain[$0...].starts(with: [0xFF, 0x58]) })
}

// MARK: files

@Test func filesAreNamedForSearching() {
  var r = request(.pad, bpm: 95, bars: 4)
  (r.style, r.key, r.text) = (.dreamPop, Key(root: 2, scale: .major), "slow, lush/ethereal: ../ like fog")
  #expect(Library.name(r) == "Dream pop pad, 95 BPM, D major, 4 bars, slow lush ethereal like fog")
  r.focus = .drums
  (r.meter, r.bars, r.text) = (.sevenEight, 1, String(repeating: "long ", count: 40))
  r.text = "a" + String(repeating: "\u{301}", count: 400)
  #expect(Library.name(r).utf8.count < 200)
  r.text = String(repeating: "long ", count: 40)
  #expect(Library.name(r) == "Dream pop drums, 95 BPM, 7-8, 1 bar, " + Array(repeating: "long", count: 9).joined(separator: " "))
}

@Test func filesAreSortedAndNeverOverwritten() throws {
  let library = Library(folder: FileManager.default.temporaryDirectory.appending(path: "clipsmith-\(UUID().uuidString)"))
  defer { try? FileManager.default.removeItem(at: library.folder) }
  var take = Take(clip: try Clip(beat(bpm: 120, bars: 4), request()), request: request(), seed: 1)
  let first = try library.save(take)
  #expect(first.url.path.hasSuffix("/Drums/Indie rock/Indie rock drums, 120 BPM, 2 bars.mid") && first.isNew)
  #expect(try library.save(take) == (first.url, false))
  take.clip.muted = [42]
  let second = try library.save(take)
  #expect(second.url.lastPathComponent == "Indie rock drums, 120 BPM, 2 bars 2.mid" && second.isNew)
  #expect(try Data(contentsOf: first.url) != Data(contentsOf: second.url))
  library.discard(second.url)
  #expect(FileManager.default.fileExists(atPath: first.url.path))
  library.discard(first.url)
  #expect(try FileManager.default.contentsOfDirectory(atPath: library.folder.path).isEmpty)
}

// MARK: Live

@Test func takesGoIntoLive() async throws {
  let folder = FileManager.default.temporaryDirectory.appending(path: "cs-\(UUID().uuidString.prefix(8))")
  defer { try? FileManager.default.removeItem(at: folder) }
  let live = Live(socket: folder.appending(path: "live.sock"))
  #expect(await live.state() == nil)
  let process = Process()
  process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
  process.arguments = ["python3", URL(fileURLWithPath: fake).deletingLastPathComponent().appending(path: "fake_live.py").path, folder.appending(path: "live.sock").path]
  try process.run()
  defer { process.terminate() }
  var state: Live.State?
  for _ in 0..<50 where state == nil { try await Task.sleep(for: .milliseconds(100)); state = await live.state() }
  #expect(state == Live.State(tempo: 97, meter: .fourFour, track: "707 Core Kit"))
  let take = Take(clip: try Clip(beat(bpm: 120, bars: 4), request()), request: request(), seed: 1)
  #expect(try await live.send(take) == Live.Placed(track: "707 Core Kit", place: "bar 1", isNewTrack: false))
  #expect(try await live.send(take).place == "bar 3")  // two bars long, so the next one follows it
}

@Test func helperGoesToTheUserLibraryAndLeavesOthersAlone() throws {
  let home = FileManager.default.temporaryDirectory.appending(path: "clipsmith-\(UUID().uuidString)"), files = FileManager.default
  defer { try? files.removeItem(at: home) }
  #expect(LiveHelper.userLibrary(home: home).path == home.path + "/Music/Ableton/User Library")
  let library = home.appending(path: "Elsewhere/My & Library")
  try files.createDirectory(at: library, withIntermediateDirectories: true)
  for (version, path) in [("9.7", "/old"), ("11.3.43", home.path + "/Elsewhere")] {
    let folder = home.appending(path: "Library/Preferences/Ableton/Live \(version)")
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try "<UserLibrary><ProjectName Value=\"My &amp; Library\" /><ProjectPath Value=\"\(path)\" /></UserLibrary>"
      .write(to: folder.appending(path: "Library.cfg"), atomically: true, encoding: .utf8)
  }
  #expect(LiveHelper.userLibrary(home: home).path == library.path)
  let source = URL(fileURLWithPath: fake).deletingLastPathComponent().appending(path: "../live/Clipsmith").standardized
  let helper = LiveHelper(source: source, userLibrary: library), scripts = library.appending(path: "Remote Scripts/Clipsmith")
  try helper.install()
  try helper.install()
  #expect(helper.isInstalled)
  #expect(try files.contentsOfDirectory(atPath: scripts.path).sorted() == ["__init__.py", "bridge.py"])
  try files.removeItem(at: scripts.appending(path: "bridge.py"))  // now it could be someone else's
  #expect(throws: ServerError.self) { try helper.install() }
}

// MARK: server

private let fake = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appending(path: "../../tests/fake_server.py").standardized.path

private func fakeServer(_ mode: String) throws -> (Server, URL) {
  let dir = FileManager.default.temporaryDirectory.appending(path: "clipsmith-\(UUID().uuidString)")
  try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  let model = dir.appending(path: "m.gguf"), record = dir.appending(path: "record")
  try Data("x".utf8).write(to: model)
  let script = dir.appending(path: "llama-server")
  try "#!/bin/sh\nFAKE_MODE=\(mode) FAKE_RECORD='\(record.path)' exec python3 '\(fake)' \"$@\"\n".write(to: script, atomically: true, encoding: .utf8)
  try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
  return (Server(executable: script, model: model), record)
}

private final class Seen: @unchecked Sendable {
  private(set) var notes: [RawNote] = [], options: [Option] = []
  func add(_ note: RawNote, _ options: [Option]) { notes.append(note); self.options += options }
}

private func records(_ url: URL) throws -> [[String: Any]] {
  try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map { try JSONSerialization.jsonObject(with: Data($0.utf8)) as! [String: Any] }
}

private func waitUntilGone(_ pid: Int32) async throws -> Bool {
  for _ in 0..<50 {
    if kill(pid, 0) != 0 { return true }
    try await Task.sleep(for: .milliseconds(100))
  }
  return false
}

@Test func serverRequestMatchesUpstreamAndStops() async throws {
  let (server, record) = try fakeServer("ok")
  let live = Seen()
  let notes = try await server.notes(for: request(), seed: 7) { live.add($0, $1) }
  #expect(live.notes == notes)
  #expect(live.options == [
    Option(note: RawNote(onset: 1, duration: 50, instrument: 0, pitch: 60), share: 0.25),
    Option(note: RawNote(onset: 0, duration: 50, instrument: 0, pitch: 61), share: 0.25),
    Option(note: RawNote(onset: 51, duration: 50, instrument: 128, pitch: 36), share: 0.25),
    Option(note: RawNote(onset: 50, duration: 50, instrument: 128, pitch: 37), share: 0.25),
  ])
  #expect(notes == [RawNote(onset: 0, duration: 50, instrument: 0, pitch: 60), RawNote(onset: 50, duration: 50, instrument: 128, pitch: 36)])
  let seen = try records(record)
  let argv = try #require(seen[0]["argv"] as? [String])
  #expect(argv[argv.firstIndex(of: "--host")! + 1] == "127.0.0.1")
  let text = try #require((seen[1]["body"] as? [String: Any])?["content"] as? String)
  #expect(text.hasPrefix("You are a world-class composer. Please compose some music according to the following description: "))
  #expect(text.hasSuffix(" BPM "))
  let body = try #require(seen[2]["body"] as? [String: Any])
  #expect(body["prompt"] as? [Int] == [128000, 1, 2, 183282])
  #expect(body["temperature"] as? Double == 1 && body["top_p"] as? Double == 0.98)
  #expect(body["top_k"] as? Int == 0 && body["min_p"] as? Double == 0 && body["seed"] as? Int == 7)
  await server.stop()
  #expect(try await waitUntilGone(Int32(seen[0]["pid"] as! Int)))
}

@Test func serverNeedsItsKey() async throws {
  let (server, record) = try fakeServer("ok")
  _ = try await server.notes(for: request(), seed: 1)
  let argv = try #require(try records(record)[0]["argv"] as? [String])
  #expect(!argv.contains { $0.contains("key") })  // arguments show in the process list
  let url = URL(string: "http://127.0.0.1:\(argv[argv.firstIndex(of: "--port")! + 1])/completion")!
  var call = URLRequest(url: url)
  (call.httpMethod, call.httpBody) = ("POST", Data("{}".utf8))
  let (_, response) = try await URLSession.shared.data(for: call)
  #expect((response as? HTTPURLResponse)?.statusCode == 401)
  await server.stop()
}

@Test func severalTakesAtOnceStopAfterTheAttempts() async throws {
  let (server, record) = try fakeServer("ok")  // two notes, so every take is rejected
  var seeds: Set<Int> = []
  for try await event in Studio(server: server).takes(request(), count: 3, firstSeed: 10, attempts: 5, atOnce: 3) {
    if case .rejected(_, let seed) = event { seeds.insert(seed) }
  }
  #expect(seeds == Set(10..<15))
  #expect(try records(record).filter { $0["pid"] != nil }.count == 1)
  await server.stop()
}

@Test func oddTextOnlySkipsTheTake() async throws {
  let (server, record) = try fakeServer("odd")
  for seed in 1...2 { await #expect(throws: Rejection.malformed) { try await server.notes(for: request(), seed: seed) } }
  #expect(try records(record).filter { $0["pid"] != nil }.count == 1)  // the same server carries on
  await server.stop()
}

@Test func serverFailuresAreReported() async throws {
  for mode in ["die", "error", "crash", "open"] {
    let (server, _) = try fakeServer(mode)
    await #expect(throws: ServerError.self) { try await server.notes(for: request(), seed: 1) }
    await server.stop()
  }
  let missing = Server(executable: URL(fileURLWithPath: "/nonexistent"), model: URL(fileURLWithPath: "/nonexistent"))
  await #expect(throws: ServerError.self) { try await missing.notes(for: request(), seed: 1) }
}

/// Every note a take can use has exactly one recording at every velocity.
@Test func soundsCoverEveryNote() throws {
  let samples = URL(fileURLWithPath: "/samples"), folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: folder) }
  let sounds: [(Focus, [Sounds.Layer])] = [(.drums, Sounds.kit(samples)), (.piano, Sounds.piano(samples)), (.pad, [try Sounds.pad(in: folder)])]
  for (focus, layers) in sounds {
    let zones = layers.flatMap(\.zones)
    for note in focus.pitches where focus != .drums || (note != 35 && note != 40) {  // folded into 36 and 38
      for velocity in 1...127 {
        #expect(zones.filter { $0.keys.contains(note) && $0.velocities.contains(velocity) }.count == 1, "\(focus) \(note) at \(velocity)")
      }
    }
  }
}

@Test func soundsNeedEveryRecording() throws {
  let empty = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: empty) }
  #expect(Sounds.liveSamples(in: empty) == nil)
  for focus in [Focus.drums, .piano] {
    #expect(try Sounds.preset(for: focus, samples: nil, folder: empty) == nil)
    #expect(try Sounds.preset(for: focus, samples: empty, folder: empty) == nil)
  }
  #expect(try Sounds.preset(for: .pad, samples: nil, folder: empty) != nil)  // the pad needs no Live
}

@Test func newestLiveIsUsed() throws {
  let apps = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: apps) }
  for name in ["Ableton Live 9 Suite", "Ableton Live 11 Suite"] {
    try FileManager.default.createDirectory(
      at: apps.appending(path: "\(name).app/Contents/App-Resources/Core Library/Samples"), withIntermediateDirectories: true)
  }
  try FileManager.default.createDirectory(at: apps.appending(path: "Ableton Live 12 Lite.app"), withIntermediateDirectories: true)
  #expect(Sounds.liveSamples(in: apps)?.path.contains("Live 11") == true)  // 12 has no samples here
}

@Test func padLoopsWithoutAClick() {
  for side in Sounds.padLoop(60) {
    let steps = zip(side, side.dropFirst()).map { abs($0 - $1) }
    #expect(abs(side.first! - side.last!) <= steps.max()!)
    #expect(side.map(abs).max()! < 0.9)
  }
}

@Test func headerGainIsRead() throws {
  let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: file) }
  let start = Array("FORM".utf8) + [0, 0, 0, 0] + Array("AIFFCOMM".utf8) + [0, 0, 0, 3, 1, 2, 3, 0]  // an odd size is padded
  try Data(start + Array("INST".utf8) + [0, 0, 0, 20, 60, 0, 60, 60, 0, 127, 0xFF, 0xFA] + [UInt8](repeating: 0, count: 12)).write(to: file)
  #expect(Sounds.headerGain(file) == -6)
  try Data("RIFF".utf8).write(to: file)
  #expect(Sounds.headerGain(file) == 0)
}
