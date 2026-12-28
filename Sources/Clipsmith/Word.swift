import AppKit

/// A word in the sentence that can be changed. It opens a menu, or, for a number, is dragged, typed, stepped or tapped.
final class Word: NSView {
  enum Kind {
    case menu(() -> NSMenu)
    case number(ClosedRange<Double>, unit: String, change: (Double) -> Void)
  }

  var text = "" { didSet { if text != oldValue { invalidateIntrinsicContentSize(); needsDisplay = true; superview?.needsLayout = true; setAccessibilityValue(text) } } }
  var number = 0.0
  private let kind: Kind, size: CGFloat
  private var isHovered = false { didSet { needsDisplay = true } }
  private var typed = "", lastTyped = Date.distantPast, taps: [Date] = []
  private var dragStart: (y: CGFloat, value: Double)?, didDrag = false

  init(_ name: String, size: CGFloat, help: String, kind: Kind) {
    (self.kind, self.size) = (kind, size)
    super.init(frame: .zero)
    toolTip = help
    setAccessibilityElement(true)
    setAccessibilityLabel(name)
    setAccessibilityHelp(help)
    if case .menu = kind { setAccessibilityRole(.popUpButton) } else { setAccessibilityRole(.incrementor) }
    addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
  }
  required init?(coder: NSCoder) { fatalError() }

  private var attributes: [NSAttributedString.Key: Any] {
    [.font: Look.font(size), .foregroundColor: Look.ink, .underlineStyle: (isHovered ? NSUnderlineStyle.thick : .single).rawValue]
  }
  override var intrinsicContentSize: NSSize {
    let s = (text as NSString).size(withAttributes: attributes)
    return NSSize(width: ceil(s.width), height: ceil(s.height))
  }
  override func draw(_ dirty: NSRect) { (text as NSString).draw(at: .zero, withAttributes: attributes) }
  override var isFlipped: Bool { true }
  override var mouseDownCanMoveWindow: Bool { false }
  override var acceptsFirstResponder: Bool { true }
  override var canBecomeKeyView: Bool { !isHiddenOrHasHiddenAncestor }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func drawFocusRingMask() { bounds.insetBy(dx: -2, dy: 0).fill() }
  override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: -2, dy: 0) }
  override func mouseEntered(with event: NSEvent) { isHovered = true }
  override func mouseExited(with event: NSEvent) { isHovered = false }
  override func resetCursorRects() {
    if case .number = kind { addCursorRect(bounds, cursor: .resizeUpDown) } else { addCursorRect(bounds, cursor: .pointingHand) }
  }

  private func set(_ value: Double) {
    guard case .number(let range, let unit, let change) = kind else { return }
    number = min(range.upperBound, max(range.lowerBound, value.rounded()))
    text = "\(Int(number)) \(unit)"
    change(number)
  }

  private func openMenu() {
    guard case .menu(let make) = kind else { return }
    let menu = make()
    menu.popUp(positioning: menu.items.first { $0.state == .on }, at: NSPoint(x: -14, y: 0), in: self)
    isHovered = false
  }

  override func mouseDown(with event: NSEvent) {
    if case .menu = kind { return openMenu() }
    window?.makeFirstResponder(self)
    (dragStart, didDrag) = ((event.locationInWindow.y, number), false)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let dragStart else { return }
    let moved = event.locationInWindow.y - dragStart.y
    if abs(moved) > 3 { didDrag = true }
    if didDrag { set(dragStart.value + Double(moved / 3)) }
  }

  /// Clicking in time sets the number from the gaps between clicks.
  override func mouseUp(with event: NSEvent) {
    defer { dragStart = nil }
    guard dragStart != nil, !didDrag else { return taps = [] }
    let now = Date.now
    if let last = taps.last, now.timeIntervalSince(last) > 2 { taps = [] }
    taps = (taps + [now]).suffix(8)
    if taps.count >= 3 { set(60 * Double(taps.count - 1) / now.timeIntervalSince(taps[0])) }
  }

  override func keyDown(with event: NSEvent) {
    guard case .number = kind else {
      if [36, 49, 125].contains(event.keyCode) { openMenu() } else { super.keyDown(with: event) }
      return
    }
    switch event.keyCode {
    case 126: set(number + (event.modifierFlags.contains(.shift) ? 10 : 1))
    case 125: set(number - (event.modifierFlags.contains(.shift) ? 10 : 1))
    default:
      guard let c = event.characters, c.count == 1, "0123456789".contains(c) else { return super.keyDown(with: event) }
      typed = Date.now.timeIntervalSince(lastTyped) < 1.5 ? String((typed + c).suffix(3)) : c
      lastTyped = .now
      // Waits for a believable number, so typing 120 doesn't jump to the minimum at the first digit.
      if case .number(let range, _, _) = kind, let value = Double(typed), range.contains(value) { set(value) }
    }
  }

  override func accessibilityPerformPress() -> Bool { openMenu(); return true }
  override func accessibilityPerformIncrement() -> Bool { set(number + 1); return true }
  override func accessibilityPerformDecrement() -> Bool { set(number - 1); return true }
}

/// Lays words and plain text out like a sentence.
final class Sentence: NSView {
  private let gap: CGFloat = 5, lineHeight: CGFloat = 28
  override var isFlipped: Bool { true }

  static func plain(_ text: String, size: CGFloat) -> NSTextField {
    let label = NSTextField(labelWithString: text)
    (label.font, label.textColor) = (Look.font(size), Look.quiet)
    return label
  }

  override func layout() {
    super.layout()
    var x: CGFloat = 0, y: CGFloat = 0
    for view in subviews where !view.isHidden {
      let size = view.intrinsicContentSize
      if x + size.width > bounds.width, x > 0 { (x, y) = (0, y + lineHeight) }
      // Labels pad their text by two points.
      let inset: CGFloat = view is NSTextField ? 2 : 0
      view.frame = NSRect(x: x - inset, y: y, width: size.width + inset * 2, height: size.height)
      x += size.width - (view is NSTextField ? 2 : 0) + gap
    }
  }
}

/// The round-ended button. Only one in the window is filled.
final class InkButton: NSButton {
  var isOutlined = false
  override var intrinsicContentSize: NSSize { NSSize(width: isOutlined ? 66 : 112, height: 40) }
  override var mouseDownCanMoveWindow: Bool { false }
  override func drawFocusRingMask() { shape.fill() }
  private var shape: NSBezierPath { NSBezierPath(roundedRect: bounds, xRadius: 20, yRadius: 20) }
  override func draw(_ dirty: NSRect) {
    let color = isHighlighted ? Look.ink.withAlphaComponent(0.8) : Look.ink
    if isOutlined {
      let line = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 19, yRadius: 19)
      line.lineWidth = 2
      color.setStroke()
      line.stroke()
    } else {
      color.setFill()
      shape.fill()
    }
    let text = NSAttributedString(string: title, attributes: [.font: Look.font(16), .foregroundColor: isOutlined ? color : NSColor.white])
    text.draw(at: NSPoint(x: (bounds.width - text.size().width) / 2, y: (bounds.height - text.size().height) / 2))
  }
}
