#if DEV
import AppKit
import AVFoundation
import ClipsmithCore

/// Built only by scripts/shots.sh, never into the app. Makes real takes for each instrument, saves pictures, then quits.
@MainActor func runDevHooks(_ window: StudioWindow) {
  guard let out = ProcessInfo.processInfo.environment["CLIPSMITH_SHOTS"] else { return }
  window.library = Library(folder: URL(fileURLWithPath: out).appending(path: "clips"))
  // A stand-in for Live, so the checks never touch a real Set.
  let socket = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "clipsmith-shots/live.sock")
  window.live = Live(socket: socket)
  let fakeLive = Process()
  fakeLive.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
  fakeLive.arguments = ["tests/fake_live.py", socket.path]
  try? FileManager.default.removeItem(at: window.library.folder)  // from an earlier run
  window.ignoresMouseEvents = true  // so a real click can't disturb the checks
  window.record.onHover = { _ in }  // nor a pointer resting on the record, which changes the status line
  func shot(_ name: String) {
    window.displayIfNeeded()
    guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/\(name).png"))
  }
  func wait(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }
  func check(_ name: String, _ ok: Bool) { print("\(ok ? "ok    " : "FAILED") \(name)") }

  /// Sends real mouse events. Points are in the view, from its middle. In a flipped view, up is negative.
  func mouse(_ view: NSView, _ points: [NSPoint]) {
    for (i, p) in points.enumerated() {
      let types: [NSEvent.EventType] = (i == 0 ? [.leftMouseDown] : [.leftMouseDragged]) + (i == points.count - 1 ? [.leftMouseUp] : [])
      let at = view.convert(NSPoint(x: view.bounds.midX + p.x, y: view.bounds.midY + p.y), to: nil)
      for type in types {
        window.sendEvent(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                            context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
      }
    }
  }

  func checkControls() async {
    let record = window.record
    for pitch in record.take!.clip.muted { window.toggleMute(pitch) }  // left over from the picture before
    let before = record.take!.clip
    if window.player.isPlaying { window.stopPlaying() }
    var peak: Float = 0
    window.player.engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, _ in
      let data = UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength))
      peak = max(peak, data.map(abs).max() ?? 0)
    }
    mouse(record, [.zero])
    await wait(1.5)
    check("clicking the middle plays", window.player.isPlaying && window.player.position > 0)
    check("sound comes out (peak \(peak))", peak > 0.01)
    let was = window.player.position
    // Walks outward until a ring answers.
    for r in stride(from: 45.0, to: 175, by: 6) where record.take!.clip.muted.isEmpty { mouse(record, [NSPoint(x: r, y: 3)]) }
    check("clicking a ring mutes it", record.take!.clip.muted.count == 1)
    check("playing carries on from the same place", window.player.isPlaying && window.player.position >= was)
    window.toggleMute(record.take!.clip.muted.first ?? 0)
    check("unmuting restores the clip", record.take!.clip == before)
    mouse(record, [NSPoint(x: 0, y: 188), NSPoint(x: 133, y: 133), NSPoint(x: 188, y: 0)])  // a quarter turn to the right
    check("turning the rim moves the loop", record.take!.clip == before.nudged(by: before.length / 4))
    window.turn(-before.length / 4)
    mouse(record, [.zero])
    check("clicking again stops", !window.player.isPlaying)
    // Beside the title, between the text and the record, the record's corner, and the bottom edge.
    var stops: [NSView] = [], view: NSView? = window.sleeve.nextValidKeyView
    while let v = view, !stops.contains(v) { stops.append(v); view = v.nextValidKeyView }
    let words = stops.compactMap { $0 as? Word }
    check("Tab reaches every word (\(words.map(\.text).joined(separator: ", ")))", words.count == 4 && stops.contains(record))
    let pitches = Set(record.take!.clip.notes.map(\.pitch))
    window.togglePlay()
    pitches.forEach(window.toggleMute)
    await wait(0.3)
    check("muting everything is silent, without an alert", !window.player.isPlaying && window.attachedSheet == nil)
    pitches.forEach(window.toggleMute)
    await wait(0.3)
    check("sound returns after muting everything", window.player.isPlaying && record.isPlaying)
    window.player.engine.stop()
    NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: window.player.engine)
    await wait(0.5)
    check("playing survives a change of sound device", window.player.isPlaying && window.player.engine.isRunning)
    window.stopPlaying()
    let grips = [NSPoint(x: 380, y: 690), NSPoint(x: 12, y: 400), NSPoint(x: 26, y: 150), NSPoint(x: 220, y: 8)]
    check("empty parts of the sleeve move the window", grips.allSatisfy { p in
      let hit = window.sleeve.hitTest(p)
      return hit === window.sleeve || hit === record || hit is NSStackView || hit is Sentence
    })
    let url = record.file()
    check("the dragged file is the clip", url.flatMap { try? Data(contentsOf: $0) } == before.midiFile(named: Library.title(record.take!.request)))
    if let url {
      record.onDragEnded(url, false)
      _ = record.file()  // picked up again straight away
      await wait(5.5)
      check("dragging again keeps the file", FileManager.default.fileExists(atPath: url.path))
      record.onDragEnded(url, false)
      await wait(5.5)
      check("a cancelled drag leaves nothing", !FileManager.default.fileExists(atPath: window.library.folder.appending(path: "Drums").path))
    }
    try? fakeLive.run()
    await wait(2.5)
    check("follows Live's tempo (\(window.bpmWord.text))", window.request.bpm == 97)
    shot("drums-5-live")
    window.sendToLive()
    await wait(1)
    check("sends to Live (\(window.statusText))", window.statusText == "Added to 707 Core Kit, bar 1")
    window.sendToLive()
    await wait(1)
    check("a second send goes after the first", window.statusText == "Added to 707 Core Kit, bar 5")
    shot("drums-6-sent")
    fakeLive.terminate()
    check("no alert is open", window.attachedSheet == nil)
    let tempo = window.bpmWord.number
    mouse(window.bpmWord, [.zero, NSPoint(x: 0, y: -30)])
    check("dragging the tempo raises it (\(tempo) to \(window.bpmWord.number))", window.bpmWord.number == tempo + 10)
    for _ in 0..<4 { mouse(window.bpmWord, [.zero]); await wait(0.6) }
    check("tapping sets the tempo (\(window.bpmWord.text))", abs(window.bpmWord.number - 98) < 5)
  }

  Task {
    for focus in (ProcessInfo.processInfo.environment["CLIPSMITH_FOCUS"] ?? "drums").split(separator: ",").compactMap({ Focus(rawValue: String($0)) }) {
      window.choose(focus)
      await wait(0.6)
      shot("\(focus.rawValue)-1-empty")
      window.makeOrStop()
      await wait(4)
      shot("\(focus.rawValue)-2-writing")
      while window.isWorking { await wait(0.2) }
      window.togglePlay()
      await wait(2)
      shot("\(focus.rawValue)-3-playing")
      if focus == .drums { window.toggleMute(42); window.turn(4); await wait(0.5); shot("drums-4-muted-turned") }
      window.stopPlaying()
      if focus == .drums { await checkControls() }
      // Making more shows the writing on the record again, until the old take is played.
      let had = window.takeCount
      window.makeOrStop()
      for _ in 0..<150 where (window.record.sketch?.notes.count ?? 0) < 40 { await wait(0.05) }
      check("the record shows what the model writes and considers", window.record.sketch.map { !$0.notes.isEmpty && $0.consideredCount > 0 } ?? false)
      shot("\(focus.rawValue)-7-thinking")
      window.togglePlay()
      check("playing brings the old take back", window.record.sketch == nil && window.record.isPlaying && window.takeCount >= had)
      window.stopPlaying()
      while window.isWorking { await wait(0.2) }
      window.makeOrStop()
      for i in 0..<9 { await wait(0.45); shot("\(focus.rawValue)-8-frame\(i)") }
      while window.isWorking { await wait(0.2) }
      await wait(0.8)
      check("the record holds a take when the writing ends", window.record.sketch == nil && window.record.take != nil)
      print("\(focus.rawValue): \(window.takeCount) takes")
    }
    exit(0)
  }
}
#endif
