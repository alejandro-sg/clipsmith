import AVFoundation
import ClipsmithCore

/// Loops a clip with the sounds in `Sounds`, or the General MIDI ones in macOS where this Mac lacks them.
@MainActor final class Player {
  private(set) var engine = AVAudioEngine()
  private var sampler = AVAudioUnitSampler()
  private var room = AVAudioUnitReverb()
  private var sequencer: AVAudioSequencer?
  private var loaded: Focus?
  private var beats = 0.0

  init() { connect() }

  private func connect() {
    engine.attach(sampler)
    engine.attach(room)
    engine.connect(sampler, to: room, format: nil)
    engine.connect(room, to: engine.mainMixerNode, format: nil)
  }

  var isPlaying: Bool { sequencer?.isPlaying ?? false }

  /// How far round the loop, from 0 to 1.
  var position: Double {
    guard let sequencer, isPlaying, beats > 0 else { return 0 }
    return sequencer.currentPositionInBeats.truncatingRemainder(dividingBy: beats) / beats
  }

  func play(_ clip: Clip, from position: Double = 0) throws {
    stop()
    if clip.audible.isEmpty { return }  // every ring is muted, and an empty sequence won't start
    do { try start(clip, from: position) } catch {
      // The Mac's sound setup changed, for example by Live or new headphones. An engine made before that may refuse to start.
      (engine, sampler, room, sequencer, loaded) = (AVAudioEngine(), AVAudioUnitSampler(), AVAudioUnitReverb(), nil, nil)
      connect()
      try start(clip, from: position)
    }
  }

  private func start(_ clip: Clip, from position: Double) throws {
    if loaded != clip.focus {
      try load(clip.focus)
      loaded = clip.focus
    }
    let next = AVAudioSequencer(audioEngine: engine)
    try next.load(from: clip.midiFile())
    beats = Double(clip.length) / 4
    for track in next.tracks {
      track.destinationAudioUnit = sampler
      track.loopRange = AVBeatRange(start: 0, length: beats)
      track.isLoopingEnabled = true
      track.numberOfLoops = AVMusicTrackLoopCount.forever.rawValue
    }
    if !engine.isRunning { try engine.start() }
    next.currentPositionInBeats = position * beats
    next.prepareToPlay()
    try next.start()
    sequencer = next
  }

  private func load(_ focus: Focus) throws {
    let (space, amount): (AVAudioUnitReverbPreset, Float) =
      switch focus {
      case .drums: (.mediumRoom, 10)
      case .piano: (.mediumHall, 16)
      case .pad: (.largeHall2, 30)
      case .synth: (.mediumHall, 14)
      }
    room.loadFactoryPreset(space)
    room.wetDryMix = amount
    sampler.overallGain = 0
    do {
      if let preset = try Sounds.preset(for: focus) {
        try sampler.loadInstrument(at: preset)
        if focus == .drums { sampler.overallGain = -4 }  // room for a kick, a snare and a crash at once
        return
      }
    } catch { NSLog("Clipsmith: can't load its own %@ sound: %@", focus.rawValue, "\(error)") }
    let bank = URL(fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls")
    let drums = focus == .drums
    try sampler.loadSoundBankInstrument(
      at: bank, program: drums ? 0 : UInt8(focus.instrument),
      bankMSB: UInt8(drums ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB), bankLSB: 0)
  }

  func stop() {
    sequencer?.stop()
    sequencer = nil
    for note in 0..<128 { sampler.stopNote(UInt8(note), onChannel: 0) }
    engine.pause()
  }
}
