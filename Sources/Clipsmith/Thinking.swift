import AppKit
import ClipsmithCore

/// A take while the model writes it. The record tips back and turns under a fixed point, where the writing happens.
///
/// Everything drawn is what the model reported. Towers are the notes it weighed up, as tall as they were likely, with threads from
/// the last note it wrote. The one it picked drops into the groove, in color. The wall around the edge is how unsure it was.
struct Thinking {
  private struct Written { let note: RawNote, share: Double, at: Date }
  private struct Considered { let option: Option, from: RawNote?, at: Date }

  let seconds: Double, focus: Focus
  private var written: [Written] = [], considered: [Considered] = []
  private(set) var consideredCount = 0

  init(seconds: Double = 1, focus: Focus = .drums) { (self.seconds, self.focus) = (seconds, focus) }

  var notes: [RawNote] { written.map(\.note) }
  private static let fade = 0.7
  /// How far through the loop the writing is, from 0 to 1.
  var head: Double { written.last.map { min(1, Double($0.note.onset) / 100 / seconds) } ?? 0 }

  mutating func add(_ note: RawNote, _ options: [Option]) {
    let last = written.last?.note, now = Date.now
    considered.removeAll { now.timeIntervalSince($0.at) > Self.fade }
    considered += options.map { Considered(option: $0, from: last, at: now) }
    consideredCount += options.count
    written.append(Written(note: note, share: max(0, 1 - options.reduce(0) { $0 + $1.share }), at: now))
  }

  /// How the record lies: how far it leans, and how far it has turned. It follows the writing, a little behind.
  struct Pose {
    fileprivate var lean = 0.0, turn = 0.0
    private var moved = Date.now
    /// The writing is over, so the record lies back down with its start at the top.
    var isEnding = false
    var isFlat: Bool { lean == 0 }

    mutating func follow(_ head: Double, isWriting: Bool) {
      let passed = min(0.1, -moved.timeIntervalSinceNow)
      moved = .now
      let up = isWriting && !isEnding
      lean = up ? min(1, lean + passed / 0.6) : max(0, lean - passed / 0.55)
      turn += ((isEnding ? 1 : head) - turn) * (1 - exp(-passed * (isEnding ? 9 : 5)))
    }
  }

  // MARK: drawing

  private static let inner = 0.25, outer = 0.88

  private func radius(_ pitch: Int) -> Double {
    let range: (Double, Double) =
      switch focus {
      case .drums: (35, 59)
      case .synth: (52, 90)
      case .pad: (40, 78)
      case .piano: (34, 88)
      }
    return Self.inner + (Self.outer - Self.inner) * min(1, max(0, (Double(pitch) - range.0) / (range.1 - range.0)))
  }

  private static func ease(_ x: Double) -> Double { let x = min(1, max(0, x)); return x * x * (3 - 2 * x) }

  /// The record seen from above and in front. Heights are shares of its radius.
  private struct View {
    let center: NSPoint, scale: Double, tilt: Double, spin: Double

    func point(_ place: Double, _ radius: Double, _ height: Double = 0) -> NSPoint {
      let angle = .pi / 2 - (place + spin) * 2 * .pi
      let x = cos(angle) * radius, y = sin(angle) * radius
      let depth = y * sin(tilt) - height * cos(tilt)  // away from the eye
      let near = 1 / (1 + 0.22 * depth)
      return NSPoint(x: center.x + x * near * scale, y: center.y + (y * cos(tilt) + height * sin(tilt)) * near * scale)
    }

    /// How far back a place is, to draw from back to front.
    func depth(_ place: Double, _ radius: Double) -> Double { sin(.pi / 2 - (place + spin) * 2 * .pi) * radius }

    func arc(_ from: Double, _ to: Double, _ radius: Double, _ height: Double = 0) -> NSBezierPath {
      let path = NSBezierPath(), count = max(1, Int(((to - from) * 120).rounded(.up)))
      path.move(to: point(from, radius, height))
      for i in 1...count { path.line(to: point(from + (to - from) * Double(i) / Double(count), radius, height)) }
      return path
    }
  }

  /// Without a pose it's drawn flat, with nothing that moves.
  func draw(in circle: NSRect, pose: Pose?) {
    let now = Date.now, flat = pose == nil, lean = Self.ease(pose?.lean ?? 0)
    // The place being written is at the front left, so its towers stand apart, against the dark record. Flat, the start is back at the top.
    let view = View(center: NSPoint(x: circle.midX, y: circle.midY - lean * circle.height * 0.09), scale: circle.width / 2 * (1 - 0.03 * lean),
                    tilt: lean * 0.95, spin: pose.map { -$0.turn + lean * 0.6 } ?? 0)
    let color = focus.color

    // The disc, with an edge once it leans.
    if lean > 0 {
      let edge = view.arc(0, 1, 1, -0.05 * lean)
      edge.close()
      Look.ink.blended(withFraction: 0.35, of: color)?.setFill()
      edge.fill()
    }
    let disc = view.arc(0, 1, 1)
    disc.close()
    Look.ink.setFill()
    disc.fill()
    func stroke(_ path: NSBezierPath, _ width: CGFloat, _ color: NSColor) {
      path.lineWidth = width
      path.lineJoinStyle = .round
      color.setStroke()
      path.stroke()
    }
    for i in 0..<4 { stroke(view.arc(0, 1, Self.inner + (Self.outer - Self.inner) * Double(i) / 3), 1, .white.withAlphaComponent(0.09)) }
    for i in 0..<16 {
      let line = NSBezierPath()
      line.move(to: view.point(Double(i) / 16, Self.inner))
      line.line(to: view.point(Double(i) / 16, i == 0 ? 0.985 : Self.outer))
      stroke(line, 1, .white.withAlphaComponent(i == 0 ? 0.6 : 0.09))
    }

    func place(_ note: RawNote) -> Double { Double(note.onset) / 100 / seconds }
    func end(_ note: RawNote) -> Double { min(1, place(note) + max(0.006, focus == .drums ? 0.008 : Double(note.duration) / 100 / seconds)) }

    // Written notes. A new one falls from as high as it was likely, white until it lands.
    for item in written where place(item.note) < 1 {
      let age = flat ? 1 : min(1, now.timeIntervalSince(item.at) / 0.28)
      let height = (1 - age * age) * tower(item.share) * lean
      stroke(view.arc(place(item.note), end(item.note), radius(item.note.pitch), height), 5,
             color.blended(withFraction: 0.9 * (1 - age), of: .white) ?? color)
    }

    // The wall around the edge.
    if !flat, lean > 0 {
      var before: NSPoint?
      for item in written where place(item.note) < 1 {
        let at = place(item.note), top = view.point(at, 0.94, (0.02 + 0.2 * (1 - item.share)) * lean)
        let post = NSBezierPath()
        post.move(to: view.point(at, 0.94))
        post.line(to: top)
        stroke(post, 1, color.withAlphaComponent(0.45))
        if let before {
          let rail = NSBezierPath()
          rail.move(to: before)
          rail.line(to: top)
          stroke(rail, 1.5, color)
        }
        before = top
      }
    }

    guard !flat, lean > 0 else { return }
    // What it considered, back to front.
    let standing = considered.filter { place($0.option.note) < 1 }
      .sorted { view.depth(place($0.option.note), radius($0.option.note.pitch)) > view.depth(place($1.option.note), radius($1.option.note.pitch)) }
    for item in standing {
      let age = now.timeIntervalSince(item.at) / Self.fade, note = item.option.note
      guard age < 1 else { continue }
      let grown = age < 0.12 ? Self.ease(age / 0.12) : 1 - Self.ease((age - 0.3) / 0.7)
      let height = tower(item.option.share) * grown * lean, at = place(note), r = radius(note.pitch)
      let tip = view.point(at, r, height)
      if let from = item.from, place(from) < 1 {
        let start = view.point(place(from), radius(from.pitch)), thread = NSBezierPath()
        let high = view.point((place(from) + at) / 2, (radius(from.pitch) + r) / 2, height + 0.22 * lean)
        thread.move(to: start)
        thread.curve(to: tip, controlPoint1: high, controlPoint2: high)
        stroke(thread, 0.75, .white.withAlphaComponent(0.4 * grown))
      }
      let column = NSBezierPath()
      column.move(to: view.point(at, r))
      column.line(to: tip)
      stroke(column, 1.5, .white.withAlphaComponent(0.7 * grown))
      let cap = NSBezierPath()
      cap.move(to: view.point(at, r - 0.014, height))
      cap.line(to: view.point(at, r + 0.014, height))
      stroke(cap, 4, .white.withAlphaComponent(grown))
    }
  }

  private func tower(_ share: Double) -> Double { 0.05 + 0.6 * pow(share, 0.7) }
}
