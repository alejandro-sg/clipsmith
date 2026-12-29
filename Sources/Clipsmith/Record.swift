import AppKit
import ClipsmithCore

/// A take drawn as the loop it is. One turn is the whole clip, starting at the top, with low notes near the middle.
///
/// The middle plays. A ring is one drum or one pitch: click it to mute. The rim turns, to move where the loop starts.
/// Dragging from anywhere else takes the MIDI file out of the window.
final class Record: NSView, NSDraggingSource {
  enum Part: Equatable { case hub, rim, ring(Int), blank }

  var take: Take? { didSet { if take != oldValue { image = nil; needsDisplay = true } } }
  /// A take the model is writing right now.
  var sketch: Thinking? {
    didSet {
      if oldValue == nil || (pose.isEnding && sketch != nil) { pose = Thinking.Pose() }
      animate()
      needsDisplay = true
    }
  }
  private var pose = Thinking.Pose()
  private var motion: Timer?
  var isPicked = false { didSet { needsDisplay = true } }
  var isPlaying = false { didSet { needsDisplay = true } }
  var playhead = 0.0 { didSet { if playhead != oldValue { needsDisplay = true } } }

  var onPlay: () -> Void = {}
  var onMute: (Int) -> Void = { _ in }
  var onTurn: (Int) -> Void = { _ in }
  var onHover: (Part?) -> Void = { _ in }
  var onDragEnded: (URL, _ dropped: Bool) -> Void = { _, _ in }
  var file: () -> URL? = { nil }

  private let isLarge: Bool
  private var image: NSImage?
  private var press: (point: NSPoint, part: Part)?
  private var dragged: URL?
  private var turned = 0  // sixteenths, while the rim is held
  private var hovered: Part? { didSet { if hovered != oldValue { onHover(hovered); needsDisplay = true; cursor() } } }

  init(large: Bool) {
    isLarge = large
    super.init(frame: .zero)
    setAccessibilityElement(true)
    setAccessibilityRole(.button)
    if large {
      addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
  }
  required init?(coder: NSCoder) { fatalError() }

  // Reached with Tab, not by clicking, so a click doesn't leave a focus ring behind.
  override var acceptsFirstResponder: Bool { take != nil && NSApp.currentEvent?.type != .leftMouseDown }
  override var mouseDownCanMoveWindow: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func drawFocusRingMask() { NSBezierPath(ovalIn: circle).fill() }
  override var focusRingMaskBounds: NSRect { bounds }

  private var circle: NSRect {
    let side = min(bounds.width, bounds.height) - 8
    return NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
  }

  // MARK: geometry, as shares of the radius

  private static let hub = 0.19, inner = 0.25, outer = 0.88

  /// Only pitches in use get a ring, so a simple beat stays easy to read.
  private static func rings(_ pitches: Set<Int>) -> (slot: Double, radius: [Int: Double]) {
    let sorted = pitches.sorted(), slot = min((outer - inner) / Double(max(1, sorted.count)), 0.12)
    let start = inner + (outer - inner - slot * Double(sorted.count)) / 2
    return (slot, Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1, start + slot * (Double($0) + 0.5)) }))
  }

  private func part(at p: NSPoint) -> Part? {
    guard let take, sketch == nil else { return nil }
    let r = hypot(p.x - circle.midX, p.y - circle.midY) / (circle.width / 2)
    if r > 1 { return nil }
    if r < Self.hub { return .hub }
    if r > Self.outer { return .rim }
    let rings = Self.rings(Set(take.clip.notes.map(\.pitch)))
    return rings.radius.first { abs($0.value - r) <= rings.slot / 2 }.map { .ring($0.key) } ?? .blank
  }

  private static func point(_ r: NSRect, _ turn: Double, _ radius: Double) -> NSPoint {
    let angle = .pi / 2 - turn * 2 * .pi
    return NSPoint(x: r.midX + cos(angle) * radius * r.width / 2, y: r.midY + sin(angle) * radius * r.width / 2)
  }

  private static func line(_ r: NSRect, _ turn: Double, _ from: Double, _ to: Double, _ width: CGFloat, _ color: NSColor) {
    let path = NSBezierPath()
    path.move(to: point(r, turn, from))
    path.line(to: point(r, turn, to))
    path.lineWidth = width
    color.setStroke()
    path.stroke()
  }

  private static func arc(_ r: NSRect, _ radius: Double, _ from: Double, _ to: Double, _ width: CGFloat, _ color: NSColor) {
    let path = NSBezierPath()
    path.appendArc(withCenter: NSPoint(x: r.midX, y: r.midY), radius: radius * r.width / 2, startAngle: 90 - from * 360, endAngle: 90 - to * 360, clockwise: true)
    path.lineWidth = width
    color.setStroke()
    path.stroke()
  }

  // MARK: drawing

  private static func vinyl(_ r: NSRect) {
    Look.ink.setFill()
    NSBezierPath(ovalIn: r).fill()
  }

  static func draw(_ clip: Clip, in r: NSRect, detailed: Bool, hovered: Int? = nil) {
    vinyl(r)
    let beat = clip.meter == .sevenEight ? 2 : 4, bar = clip.meter.steps, length = Double(clip.length)
    for step in 0..<clip.length where step % bar == 0 || (detailed && step % bar % beat == 0) {
      let isBar = step % bar == 0
      line(r, Double(step) / length, inner, step == 0 ? 0.985 : outer, isBar && detailed ? 1.5 : 1,
           .white.withAlphaComponent(step == 0 ? 0.75 : isBar ? 0.28 : 0.09))
      if detailed { line(r, Double(step) / length, 0.93, 0.965, 2, .white.withAlphaComponent(isBar ? 0.75 : 0.35)) }
    }
    let rings = rings(Set(clip.notes.map(\.pitch)))
    if let hovered, let radius = rings.radius[hovered] { arc(r, radius, 0, 1, rings.slot * r.width / 2, .white.withAlphaComponent(0.10)) }
    for note in clip.notes { draw(note, clip, rings, in: r, lit: false) }
  }

  private static func draw(_ note: ClipNote, _ clip: Clip, _ rings: (slot: Double, radius: [Int: Double]), in r: NSRect, lit: Bool) {
    let muted = clip.muted.contains(note.pitch)
    let start = Double(note.step) / Double(clip.length)
    let length = (clip.focus == .drums ? 0.72 : Double(note.length) - 0.2) / Double(clip.length)
    let width = max(1.5, rings.slot * r.width / 2 * 0.76)
    let color = lit ? NSColor.white : clip.focus.color.withAlphaComponent(0.4 + 0.6 * Double(note.velocity) / 127)
    // A muted ring keeps a thin line, so what's missing is still visible without relying on color.
    arc(r, rings.radius[note.pitch]!, start, start + length, muted ? 1 : width, muted ? .white.withAlphaComponent(0.4) : color)
  }

  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(size)
    image = nil
  }

  override func draw(_ dirty: NSRect) {
    if let sketch { return sketch.draw(in: circle, pose: isLarge && !isStill ? pose : nil) }
    guard let take else {
      guard isLarge else { return }
      Self.vinyl(circle)
      let style = NSMutableParagraphStyle()
      style.alignment = .center
      let text = NSAttributedString(string: "Make takes to play here,\nthen drag one into Live", attributes: [
        .font: Look.font(20), .foregroundColor: NSColor.white.withAlphaComponent(0.8), .paragraphStyle: style])
      let size = text.size()
      text.draw(in: NSRect(x: 0, y: bounds.midY - size.height / 2, width: bounds.width, height: size.height))
      return
    }
    let clip = take.clip
    var ring: Int?
    if case .ring(let pitch) = hovered { ring = pitch }
    NSGraphicsContext.saveGraphicsState()
    if turned != 0 {
      let t = NSAffineTransform()
      t.translateX(by: circle.midX, yBy: circle.midY)
      t.rotate(byDegrees: -360 * CGFloat(turned) / CGFloat(clip.length))
      t.translateX(by: -circle.midX, yBy: -circle.midY)
      t.concat()
    }
    if let ring {
      Self.draw(clip, in: circle, detailed: isLarge, hovered: ring)
    } else {
      if image == nil {
        image = NSImage(size: bounds.size, flipped: false) { [circle, isLarge] _ in
          Self.draw(clip, in: circle, detailed: isLarge)
          return true
        }
      }
      image?.draw(in: bounds)
    }
    NSGraphicsContext.restoreGraphicsState()

    if isPicked, !isLarge {
      let ring = NSBezierPath(ovalIn: circle.insetBy(dx: -2.75, dy: -2.75))
      ring.lineWidth = 2
      Look.ink.setStroke()
      ring.stroke()
    }
    guard isLarge else { return }
    if isPlaying, turned == 0 {
      let now = playhead * Double(clip.length), rings = Self.rings(Set(clip.notes.map(\.pitch)))
      for note in clip.audible where Double(note.step) <= now && now < Double(note.step + note.length) {
        Self.draw(note, clip, rings, in: circle, lit: true)
      }
      Self.line(circle, playhead, Self.inner, 0.985, 2, .white)
    }
    // The label in the middle, in the sleeve's color.
    let label = circle.insetBy(dx: circle.width / 2 * (1 - Self.hub), dy: circle.width / 2 * (1 - Self.hub))
    clip.focus.color.setFill()
    NSBezierPath(ovalIn: hovered == .hub ? label.insetBy(dx: -2, dy: -2) : label).fill()
    let style = NSImage.SymbolConfiguration(pointSize: 24, weight: .bold).applying(.init(paletteColors: [Look.ink]))
    if let symbol = NSImage(systemSymbolName: isPlaying ? "stop.fill" : "play.fill", accessibilityDescription: nil)?.withSymbolConfiguration(style) {
      symbol.draw(at: NSPoint(x: bounds.midX - symbol.size.width / 2 + (isPlaying ? 0 : 1.5), y: bounds.midY - symbol.size.height / 2),
                  from: .zero, operation: .sourceOver, fraction: 1)
    }
  }

  /// Lays the record flat again, then shows the take.
  func finishSketch() {
    if isStill || pose.isFlat { sketch = nil } else { pose.isEnding = true }
  }

  private var isStill: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  private func animate() {
    guard isLarge, !isStill, sketch != nil else { motion?.invalidate(); motion = nil; return }
    guard motion == nil else { return }
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self else { return }
        guard let sketch = self.sketch else { return }
        self.pose.follow(sketch.head, isWriting: !sketch.notes.isEmpty)
        if self.pose.isEnding, self.pose.isFlat { self.sketch = nil } else { self.needsDisplay = true }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    motion = timer
  }

  // MARK: mouse and keys

  private func cursor() {
    switch press?.part ?? hovered {
    case .rim: (press == nil ? NSCursor.openHand : .closedHand).set()
    case .hub, .ring: NSCursor.pointingHand.set()
    default: NSCursor.arrow.set()
    }
  }

  override func mouseMoved(with event: NSEvent) { hovered = part(at: convert(event.locationInWindow, from: nil)) }
  override func mouseExited(with event: NSEvent) { hovered = nil }

  override func mouseDown(with event: NSEvent) {
    let p = convert(event.locationInWindow, from: nil)
    // With nothing to play or drag, and in the corners around the record, a drag moves the window.
    guard take != nil, sketch == nil, let part = isLarge ? part(at: p) : .hub else { return super.mouseDown(with: event) }
    press = (p, part)
    cursor()
  }

  override func mouseDragged(with event: NSEvent) {
    guard let press, let take else { return }
    let p = convert(event.locationInWindow, from: nil)
    if press.part == .rim {
      func angle(_ p: NSPoint) -> Double { atan2(p.y - circle.midY, p.x - circle.midX) }
      var turn = (angle(press.point) - angle(p)) / (2 * .pi)
      turn -= turn.rounded()
      let steps = Int((turn * Double(take.clip.length) / 2).rounded()) * 2  // eighth notes
      if steps != turned {
        turned = steps
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        needsDisplay = true
      }
      return
    }
    guard hypot(p.x - press.point.x, p.y - press.point.y) > 4 else { return }
    self.press = nil
    guard let url = file() else { return }
    dragged = url
    let size = 104.0
    let picture = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
      Self.draw(take.clip, in: rect.insetBy(dx: 2, dy: 2), detailed: false)
      return true
    }
    let item = NSDraggingItem(pasteboardWriter: url as NSURL)
    item.setDraggingFrame(NSRect(x: p.x - size / 2, y: p.y - size / 2, width: size, height: size), contents: picture)
    beginDraggingSession(with: [item], event: event, source: self)
  }

  override func mouseUp(with event: NSEvent) {
    defer { press = nil; turned = 0; cursor(); needsDisplay = true }
    switch press?.part {
    case .hub: onPlay()
    case .ring(let pitch): onMute(pitch)
    case .rim: if turned != 0 { onTurn(turned) }
    default: break
    }
  }

  override func keyDown(with event: NSEvent) {
    if event.keyCode == 49 { onPlay() } else { super.keyDown(with: event) }
  }

  override func accessibilityPerformPress() -> Bool { onPlay(); return true }

  func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }
  func draggingSession(_ session: NSDraggingSession, endedAt point: NSPoint, operation: NSDragOperation) {
    if let dragged { onDragEnded(dragged, operation != []) }
    dragged = nil
  }
}
