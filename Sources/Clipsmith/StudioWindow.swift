import AppKit
import AVFoundation
import ClipsmithCore

/// The one window. Pick an instrument, finish the sentence, and get records to play, turn, mute and drag into Live.
@MainActor final class StudioWindow: NSWindow, NSTextFieldDelegate, NSMenuDelegate {
  private struct Crate { var takes: [Take] = [], picked = 0 }

  private let studio = Studio()
  let player = Player()
  var library = Library.standard
  private var unused: Set<URL> = [], discards: [URL: Task<Void, Never>] = [:]
  private(set) var request = Request()
  var live = Live.standard
  private var liveState: Live.State?, isSending = false
  private var words: [String: String] = [:]  // what was typed, per instrument
  private var crates: [Focus: Crate] = [:]
  private var work: Task<Void, Never>?, workFocus: Focus?
  private var drafts: [Int: Thinking] = [:], blank = Thinking()  // takes being written, by seed
  private var sketch: Thinking { drafts.min { $0.key < $1.key }?.value ?? blank }
  private var watching = false  // the big record shows the writing, until there's a new take or you play an old one
  private var clock: Timer?
  private var message = ""

  let sleeve = Sleeve()
  private var tabs: [NSButton] = []
  private let field = NSTextField(), sentence = Sentence(), status = NSTextField(labelWithString: "")
  let record = Record(large: true)
  private let strip = NSStackView(), scroll = NSScrollView()
  private let sketchDisc = Record(large: false)
  private let makeButton = InkButton(title: "Make Takes", target: nil, action: nil)
  let sendButton = InkButton(title: "Send", target: nil, action: nil)
  private var styleWord: Word!, keyWord: Word!, barsWord: Word!, meterWord: Word!, keyLead: NSTextField!
  private(set) var bpmWord: Word!
  let muteItem = NSMenuItem(title: "Mute", action: nil, keyEquivalent: "")

  private var crate: Crate {
    get { crates[request.focus] ?? Crate() }
    set { crates[request.focus] = newValue }
  }
  private var take: Take? { crate.takes.indices.contains(crate.picked) ? crate.takes[crate.picked] : nil }
  var statusText: String { status.stringValue }
  var isWorking: Bool { work != nil }
  var takeCount: Int { crate.takes.count }

  init() {
    super.init(contentRect: NSRect(x: 0, y: 0, width: 440, height: 716), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
               backing: .buffered, defer: false)
    title = "Clipsmith"
    (titleVisibility, titlebarAppearsTransparent, isReleasedWhenClosed) = (.hidden, true, false)
    appearance = NSAppearance(named: .aqua)  // the sleeve sets the colors, in light and dark mode
    load()
    build()
    refresh()
    center()
    setFrameAutosaveName("Studio")
  }

  // MARK: layout

  private func build() {
    sleeve.wantsLayer = true
    contentView = sleeve

    for focus in Focus.allCases {
      let tab = NSButton(title: focus.name, target: self, action: #selector(chooseFocus))
      tab.isBordered = false
      tab.setAccessibilityRole(.radioButton)
      tabs.append(tab)
    }
    let row = NSStackView(views: tabs)
    row.spacing = 18

    field.delegate = self
    (field.isBordered, field.drawsBackground, field.font, field.textColor) = (false, false, Look.font(20), Look.ink)
    field.setAccessibilityLabel("Description")
    field.cell?.isScrollable = true

    func menu(_ titles: [String], _ chosen: String, _ choose: @escaping (Int) -> Void) -> NSMenu {
      let menu = NSMenu()
      for (i, title) in titles.enumerated() { menu.addItem(ChoiceItem(title, isOn: title == chosen) { choose(i) }) }
      return menu
    }
    styleWord = Word("Style", size: 20, help: "Style", kind: .menu { [unowned self] in
      menu(Style.allCases.map(\.title), request.style.title) { self.request.style = Style.allCases[$0]; self.changed() }
    })
    keyWord = Word("Key", size: 20, help: "Notes stay in this key", kind: .menu { [unowned self] in keyMenu() })
    barsWord = Word("Length", size: 20, help: "Length", kind: .menu { [unowned self] in
      let bars = [1, 2, 4, 8]
      return menu(bars.map(barsTitle), barsTitle(request.bars)) { self.request.bars = bars[$0]; self.changed() }
    })
    meterWord = Word("Meter", size: 20, help: "Meter", kind: .menu { [unowned self] in
      menu(Meter.allCases.map(\.rawValue), request.meter.rawValue) { self.request.meter = Meter.allCases[$0]; self.changed() }
    })
    bpmWord = Word("Tempo", size: 20, help: "Drag up or down, type a number, or click in time to tap the tempo",
                   kind: .number(40...240, unit: "BPM") { [unowned self] in request.bpm = $0; save() })
    keyLead = Sentence.plain("in", size: 20)
    sentence.subviews = [styleWord, keyLead, keyWord, Sentence.plain("for", size: 20), barsWord, Sentence.plain("of", size: 20), meterWord,
                         Sentence.plain("at", size: 20), bpmWord]

    record.onPlay = { [unowned self] in togglePlay() }
    record.onMute = { [unowned self] in toggleMute($0) }
    record.onTurn = { [unowned self] in turn($0) }
    record.onHover = { [unowned self] part in hover(part) }
    record.onDragEnded = { [unowned self] in dragEnded($0, dropped: $1) }
    record.file = { [unowned self] in export() }
    let menuForRecord = NSMenu()
    menuForRecord.delegate = self
    record.menu = menuForRecord
    let mutes = NSMenu()
    mutes.delegate = self
    muteItem.submenu = mutes

    (status.font, status.textColor, status.alignment, status.lineBreakMode) = (Look.font(14, .medium), Look.ink, .center, .byTruncatingTail)
    makeButton.keyEquivalent = "\r"
    (makeButton.target, makeButton.action) = (self, #selector(makeOrStop))
    (sendButton.isOutlined, sendButton.target, sendButton.action) = (true, self, #selector(sendToLive))
    sendButton.setAccessibilityLabel("Send to Live")

    strip.spacing = 8
    sketchDisc.setAccessibilityLabel("Take being written")
    scroll.documentView = strip
    (scroll.drawsBackground, scroll.hasHorizontalScroller, scroll.horizontalScrollElasticity) = (false, false, .allowed)

    let rule = NSView()  // shows that the description can be typed in
    rule.wantsLayer = true
    rule.layer?.backgroundColor = Look.ink.withAlphaComponent(0.6).cgColor
    for view in [row, field, rule, sentence, record, status, makeButton, scroll, sendButton] as [NSView] {
      view.translatesAutoresizingMaskIntoConstraints = false
      sleeve.addSubview(view)
    }
    strip.translatesAutoresizingMaskIntoConstraints = false
    let left = sleeve.leadingAnchor, right = sleeve.trailingAnchor
    NSLayoutConstraint.activate([
      sleeve.widthAnchor.constraint(equalToConstant: 440), sleeve.heightAnchor.constraint(equalToConstant: 716),
      row.topAnchor.constraint(equalTo: sleeve.topAnchor, constant: 36), row.leadingAnchor.constraint(equalTo: left, constant: 22),
      field.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 12),
      field.leadingAnchor.constraint(equalTo: left, constant: 24), field.trailingAnchor.constraint(equalTo: right, constant: -24),
      rule.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 2), rule.heightAnchor.constraint(equalToConstant: 1),
      rule.leadingAnchor.constraint(equalTo: left, constant: 24), rule.trailingAnchor.constraint(equalTo: right, constant: -24),
      sentence.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 8), sentence.heightAnchor.constraint(equalToConstant: 56),
      sentence.leadingAnchor.constraint(equalTo: left, constant: 24), sentence.trailingAnchor.constraint(equalTo: right, constant: -24),
      record.topAnchor.constraint(equalTo: sentence.bottomAnchor, constant: 4), record.centerXAnchor.constraint(equalTo: sleeve.centerXAnchor),
      record.widthAnchor.constraint(equalToConstant: 408), record.heightAnchor.constraint(equalToConstant: 408),
      status.topAnchor.constraint(equalTo: record.bottomAnchor, constant: 6), status.heightAnchor.constraint(equalToConstant: 20),
      status.leadingAnchor.constraint(equalTo: left, constant: 24), status.trailingAnchor.constraint(equalTo: right, constant: -24),
      makeButton.leadingAnchor.constraint(equalTo: left, constant: 24), makeButton.bottomAnchor.constraint(equalTo: sleeve.bottomAnchor, constant: -26),
      sendButton.trailingAnchor.constraint(equalTo: right, constant: -24), sendButton.centerYAnchor.constraint(equalTo: makeButton.centerYAnchor),
      scroll.leadingAnchor.constraint(equalTo: makeButton.trailingAnchor, constant: 11), scroll.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -4),
      scroll.centerYAnchor.constraint(equalTo: makeButton.centerYAnchor), scroll.heightAnchor.constraint(equalToConstant: 60),
      strip.topAnchor.constraint(equalTo: scroll.contentView.topAnchor), strip.heightAnchor.constraint(equalToConstant: 60),
      strip.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
    ])
    sketchDisc.widthAnchor.constraint(equalToConstant: 60).isActive = true
    sketchDisc.heightAnchor.constraint(equalToConstant: 60).isActive = true
    initialFirstResponder = record
    autorecalculatesKeyViewLoop = true
    sleeve.layoutSubtreeIfNeeded()
    recalculateKeyViewLoop()

    // Headphones came or went, which stops the sound.
    NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
      MainActor.assumeIsolated {
        if let self, self.record.isPlaying, !self.player.engine.isRunning { self.play(from: self.player.position) }
      }
    }
  }

  private func barsTitle(_ bars: Int) -> String { bars == 1 ? "1 bar" : "\(bars) bars" }

  private func keyMenu() -> NSMenu {
    let menu = NSMenu()
    menu.addItem(ChoiceItem("Any key", isOn: request.key == nil) { [unowned self] in request.key = nil; changed() })
    menu.addItem(.separator())
    for scale in Key.Scale.allCases {
      let item = NSMenuItem(title: scale.rawValue.capitalized, action: nil, keyEquivalent: ""), roots = NSMenu()
      for root in Key.names.indices {
        let key = Key(root: root, scale: scale)
        roots.addItem(ChoiceItem(key.name, isOn: key == request.key) { [unowned self] in request.key = key; changed() })
      }
      item.submenu = roots
      item.state = request.key?.scale == scale ? .on : .off
      menu.addItem(item)
    }
    return menu
  }

  // MARK: state

  private func load() {
    let defaults = UserDefaults.standard
    if let data = defaults.data(forKey: "request"), let saved = try? JSONDecoder().decode(Request.self, from: data) { request = saved }
    words = defaults.dictionary(forKey: "words") as? [String: String] ?? [:]
  }

  private func save() {
    words[request.focus.rawValue] = request.text
    UserDefaults.standard.set(try? JSONEncoder().encode(request), forKey: "request")
    UserDefaults.standard.set(words, forKey: "words")
  }

  private func changed() { save(); refresh() }

  private func refresh() {
    let example = switch request.focus {
    case .drums: "tight kick and snare, open hi-hats"
    case .synth: "shimmering, nostalgic melody"
    case .pad: "slow, lush and ethereal"
    case .piano: "simple, emotional chords"
    }
    CATransaction.begin()
    CATransaction.setAnimationDuration(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35)
    sleeve.layer?.backgroundColor = request.focus.color.cgColor
    CATransaction.commit()
    for (tab, focus) in zip(tabs, Focus.allCases) {
      let isOn = focus == request.focus
      tab.attributedTitle = NSAttributedString(string: focus.name, attributes: [
        .font: Look.font(30, .bold), .foregroundColor: isOn ? Look.ink : Look.ink.withAlphaComponent(0.55)])
      tab.setAccessibilityValue(isOn ? 1 : 0)
    }
    field.stringValue = request.text
    field.placeholderAttributedString = NSAttributedString(string: "Describe it: \(example)", attributes: [.font: Look.font(20), .foregroundColor: Look.quiet])
    styleWord.text = request.style.title
    keyWord.text = request.key?.name ?? "any key"
    (keyWord.isHidden, keyLead.isHidden) = (request.focus == .drums, request.focus == .drums)
    barsWord.text = barsTitle(request.bars)
    meterWord.text = request.meter.rawValue
    (bpmWord.number, bpmWord.text) = (request.bpm, "\(request.bpm.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))) BPM")
    sentence.needsLayout = true
    refreshTakes()
  }

  private func refreshTakes() {
    let isWriting = isWorking && workFocus == request.focus
    record.take = take
    let isWatching = isWriting && (watching || take == nil)
    if isWatching { record.sketch = sketch } else { record.finishSketch() }
    record.toolTip = isWatching ? "Color is what the model wrote. White is what it considered, taller where it was likelier." : nil
    record.setAccessibilityLabel(take.map { "\($0.clip.focus.name) take, \($0.clip.audible.count) notes" } ?? "No takes yet")
    sendButton.isHidden = take == nil

    let takes = crate.takes
    var small = strip.arrangedSubviews.compactMap { $0 as? Record }.filter { $0 !== sketchDisc }
    while small.count > takes.count { small.removeLast().removeFromSuperview() }
    while small.count < takes.count {
      let disc = Record(large: false)
      disc.widthAnchor.constraint(equalToConstant: 60).isActive = true
      disc.heightAnchor.constraint(equalToConstant: 60).isActive = true
      strip.addArrangedSubview(disc)
      small.append(disc)
    }
    for (i, disc) in small.enumerated() {
      disc.take = takes[i]
      disc.isPicked = i == crate.picked
      disc.setAccessibilityLabel("Take \(i + 1) of \(takes.count)")
      disc.onPlay = { [unowned self] in pick(i) }
      disc.file = { [unowned self] in export(i) }
      disc.onDragEnded = record.onDragEnded
    }
    if isWriting, !isWatching {
      sketchDisc.sketch = sketch
      if sketchDisc.superview == nil { strip.insertArrangedSubview(sketchDisc, at: 0) }
    } else {
      sketchDisc.removeFromSuperview()
    }
    showStatus()
  }

  /// One line under the record: what's under the pointer, then what's going on, then what to do next.
  private func showStatus(_ hint: String? = nil) {
    let idle = take == nil ? "" : liveState.map { "Send goes to \($0.track ?? "a new track in Live")" }
      ?? (UserDefaults.standard.bool(forKey: "hasDropped") ? "" : "Drag the record into Live")
    status.stringValue = hint ?? (message.isEmpty ? idle : message)
  }

  private func say(_ text: String) {
    message = text
    showStatus()
  }

  private func announce(_ text: String) {
    NSAccessibility.post(element: self, notification: .announcementRequested, userInfo: [.announcement: text])
  }

  private func show(_ title: String, _ error: Error) {
    say("")
    let alert = NSAlert(), command = (error as? ServerError)?.command
    alert.messageText = title
    alert.informativeText = error.localizedDescription + (command.map { "\n\n\($0)" } ?? "")
    if command != nil { alert.addButton(withTitle: "Copy Command") }
    alert.addButton(withTitle: "Close").keyEquivalent = "\u{1b}"
    alert.beginSheetModal(for: self) { answer in
      guard let command, answer == .alertFirstButtonReturn else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(command, forType: .string)
    }
  }

  private func hover(_ part: Record.Part?) {
    guard let clip = take?.clip else { return showStatus() }
    switch part {
    case .hub: showStatus(record.isPlaying ? "Stop" : "Play")
    case .rim: showStatus("Turn to move where the loop starts")
    case .ring(let pitch): showStatus("\(ringName(pitch, clip.focus)): click to \(clip.muted.contains(pitch) ? "unmute" : "mute")")
    case .blank: showStatus("Drag into Live")
    case nil: showStatus()
    }
  }

  func controlTextDidChange(_ notification: Notification) {
    if field.stringValue.count > Request.maxText { field.stringValue = String(field.stringValue.prefix(Request.maxText)) }
    request.text = field.stringValue
    save()
  }

  @objc func chooseFocus(_ sender: NSObject) {
    let title = (sender as? NSButton)?.title ?? (sender as? NSMenuItem)?.title
    guard let focus = Focus.allCases.first(where: { $0.name == title }), focus != request.focus else { return }
    choose(focus)
  }

  func choose(_ focus: Focus) {
    stopPlaying()
    save()
    record.sketch = nil
    request.focus = focus
    request.text = words[focus.rawValue] ?? ""
    if !isWorking { message = "" }
    makeFirstResponder(nil)
    changed()
  }

  // MARK: making takes

  @objc func makeOrStop() {
    if let work { work.cancel(); return }
    let request = request, wanted = 3
    (workFocus, drafts, watching) = (request.focus, [:], !record.isPlaying)
    blank = Thinking(seconds: request.seconds, focus: request.focus)
    makeButton.title = "Stop"
    say("Starting the model")
    work = Task {
      var found = 0, skipped = 0
      @MainActor func progress() { say("Writing take \(found + 1) of \(wanted)" + (skipped > 0 ? ", \(skipped) skipped for loose timing" : "")) }
      do {
        for try await event in studio.takes(request, count: wanted, firstSeed: Int.random(in: 0..<1_000_000_000), attempts: 18, atOnce: 3) {
          switch event {
          case .note(let note, let options, let seed):
            if drafts.isEmpty { progress() }
            drafts[seed, default: blank].add(note, options)
            if request.focus == self.request.focus, seed == drafts.keys.min() { sketchChanged() }
            continue
          case .take(let take):
            // New takes go first. The picked one stays picked, unless this is the batch's first and nothing is playing.
            var crate = crates[request.focus] ?? Crate()
            crate.takes.insert(take, at: 0)
            crate.picked = found == 0 && !player.isPlaying ? 0 : crate.picked + 1
            crates[request.focus] = crate
            found += 1
            watching = false
            drafts[take.seed] = nil
          case .rejected(_, let seed):
            skipped += 1
            drafts[seed] = nil
          }
          if found < wanted { progress() }
          refreshTakes()
        }
        if Task.isCancelled { say("") }
        else if found == wanted { say(""); announce("\(found) takes ready") }
        else { say(found == 0 ? "No take held a steady beat. Try simpler words." : "Only \(found) held a steady beat. Make more?"); announce(message) }
      } catch {
        if Task.isCancelled { say("") } else { show("Can't make takes", error) }
      }
      (work, workFocus, drafts) = (nil, nil, [:])
      makeButton.title = "Make Takes"
      refreshTakes()
    }
    refreshTakes()
  }

  private func sketchChanged() {
    if watching || take == nil { record.sketch = sketch } else { sketchDisc.sketch = sketch }
  }

  // MARK: takes

  private func pick(_ index: Int) {
    crate.picked = index
    refreshTakes()
    play()
  }

  @objc func pickNext() { if crate.picked + 1 < crate.takes.count { pick(crate.picked + 1) } }
  @objc func pickPrevious() { if crate.picked > 0 { pick(crate.picked - 1) } }
  @objc func togglePlay() { record.isPlaying ? stopPlaying() : play() }

  private func play(from position: Double = 0) {
    guard let take else { return }
    record.sketch = nil
    if watching { watching = false; refreshTakes() }
    do { try player.play(take.clip, from: position) } catch { return show("Can't play sound", error) }
    record.isPlaying = true
    clock?.invalidate()
    let clock = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { if let self { self.record.playhead = self.player.position } }
    }
    RunLoop.main.add(clock, forMode: .common)  // keeps going while a menu is open
    self.clock = clock
  }

  func stopPlaying() {
    player.stop()
    clock?.invalidate()
    record.isPlaying = false
  }

  /// Changes the picked clip. If it's playing, it carries on from the same place.
  private func edit(_ change: (inout Clip) -> Void) {
    guard take != nil else { return }
    change(&crate.takes[crate.picked].clip)
    refreshTakes()
    if record.isPlaying { play(from: player.position) }  // the player itself stops when every ring is muted
  }

  func toggleMute(_ pitch: Int) {
    edit { $0.muted.formSymmetricDifference([pitch]) }
    if let clip = take?.clip { showStatus("\(ringName(pitch, clip.focus)) \(clip.muted.contains(pitch) ? "muted" : "on")") }
  }

  func turn(_ steps: Int) { edit { $0 = $0.nudged(by: steps) } }
  @objc func turnBack() { turn(-4) }
  @objc func turnForward() { turn(4) }

  // MARK: files

  /// A file is written only when a take is used. Live copies the notes, so files can be moved or deleted later.
  private func export(_ index: Int? = nil) -> URL? {
    do {
      let (url, isNew) = try library.save(crate.takes[index ?? crate.picked])
      discards.removeValue(forKey: url)?.cancel()
      if isNew { unused.insert(url) }
      return url
    } catch {
      show("Can't save the clip", error)
      return nil
    }
  }

  /// A drag that ends nowhere leaves no file. It waits first, in case the other app is still reading.
  private func dragEnded(_ url: URL, dropped: Bool) {
    if dropped {
      unused.remove(url)
      UserDefaults.standard.set(true, forKey: "hasDropped")
      showStatus()
    } else if unused.contains(url) {
      discards[url] = Task {
        try? await Task.sleep(for: .seconds(5))
        if Task.isCancelled { return }
        library.discard(url)
        unused.remove(url)
        discards[url] = nil
      }
    }
  }

  /// On quit, for drags cancelled in the last few seconds.
  func discardUnused() {
    for url in discards.keys { library.discard(url) }
  }

  @objc func showInFinder() {
    guard take != nil, let url = export() else { return }
    unused.remove(url)
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  @objc func openClips() {
    try? FileManager.default.createDirectory(at: library.folder, withIntermediateDirectories: true)
    NSWorkspace.shared.open(library.folder)
  }

  // MARK: Live

  /// Watches Live once a second, and takes over its tempo and meter when they change there.
  func followLive() {
    Task { [weak self] in
      while let self {
        let now = await live.state(), before = liveState
        if now != before {
          liveState = now
          if let now, !isWorking {
            let tempo = min(240, max(40, now.tempo))
            if now.tempo != before?.tempo { request.bpm = tempo }
            if now.meter != before?.meter, let meter = now.meter { request.meter = meter }
            changed()
          } else {
            showStatus()
          }
        }
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  @objc func sendToLive() {
    guard let take, !isSending else { return }
    isSending = true
    Task {
      defer { isSending = false }
      guard await live.state() != nil else { return setUpLive() }
      do {
        let placed = try await live.send(take)
        if let url = export() { unused.remove(url) }  // keeps a copy with the other clips that were used
        say("Added to \(placed.track), \(placed.place)" + (placed.isNewTrack ? ". Give it an instrument" : ""))
        announce(message)
      } catch {
        show("Can't send to Live", error)
      }
    }
  }

  private var helper: LiveHelper? { Bundle.main.url(forResource: "Clipsmith", withExtension: nil, subdirectory: "Live").map { LiveHelper(source: $0) } }

  /// Someone who added the helper gets its newer versions too. Live reads them when it next starts.
  func updateHelper() { if let helper, helper.isInstalled { try? helper.install() } }

  @objc func setUpLive() {
    guard let helper else { return }
    let alert = NSAlert()
    guard helper.isInstalled else {
      alert.messageText = "Connect Clipsmith to Live?"
      alert.informativeText = "This adds a small helper to your Ableton User Library. Send then puts takes straight into your Set, and Clipsmith follows its tempo. You can also just drag takes into Live."
      alert.addButton(withTitle: "Add Helper")
      alert.addButton(withTitle: "Cancel")
      return alert.beginSheetModal(for: self) { [self] answer in
        guard answer == .alertFirstButtonReturn else { return }
        do { try helper.install() } catch { return DispatchQueue.main.async { self.show("Can't add the helper", error) } }
        DispatchQueue.main.async { self.setUpLive() }
      }
    }
    alert.messageText = liveState == nil ? "Turn on Clipsmith in Live" : "Clipsmith is connected to Live"
    alert.informativeText = liveState == nil ? "1. Quit Live and open it again.\n2. Open Live's Preferences and choose Link Tempo MIDI.\n3. Under Control Surface, pick Clipsmith in an empty row. Leave Input and Output on None." : "Send puts a take on the selected track."
    alert.addButton(withTitle: "Done")
    alert.beginSheetModal(for: self)
  }

  // MARK: menus and keys

  /// Fills the Mute menu, in the menu bar and on the record.
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    guard let clip = take?.clip else { return }
    if menu === record.menu {
      menu.addItem(ChoiceItem("Show in Finder", isOn: false) { [unowned self] in showInFinder() })
      menu.addItem(.separator())
    }
    for pitch in Set(clip.notes.map(\.pitch)).sorted(by: >) {
      menu.addItem(ChoiceItem("Mute \(ringName(pitch, clip.focus))", isOn: clip.muted.contains(pitch)) { [unowned self] in toggleMute(pitch) })
    }
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 49 { togglePlay() } else { super.keyDown(with: event) }
  }

  override func validateMenuItem(_ item: NSMenuItem) -> Bool {
    switch item.action {
    case #selector(chooseFocus):
      item.state = item.title == request.focus.name ? .on : .off
      return true
    case #selector(togglePlay), #selector(turnBack), #selector(turnForward), #selector(showInFinder), #selector(sendToLive): return take != nil
    case #selector(pickNext): return crate.picked + 1 < crate.takes.count
    case #selector(pickPrevious): return crate.picked > 0
    default: return super.validateMenuItem(item)
    }
  }
}

/// The colored background. Dragging any part of it that isn't a control moves the window.
final class Sleeve: NSView {
  override var mouseDownCanMoveWindow: Bool { false }  // handled here instead, so it works everywhere on the sleeve
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(nil)  // finishes typing
    window?.performDrag(with: event)
  }
}

/// A menu item that runs a closure.
final class ChoiceItem: NSMenuItem {
  private let run: () -> Void
  init(_ title: String, isOn: Bool, run: @escaping () -> Void) {
    self.run = run
    super.init(title: title, action: #selector(fire), keyEquivalent: "")
    (target, state) = (self, isOn ? .on : .off)
  }
  required init(coder: NSCoder) { fatalError() }
  @objc private func fire() { run() }
}
