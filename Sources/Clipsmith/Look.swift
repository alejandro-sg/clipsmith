import AppKit
import ClipsmithCore

/// The window is a record sleeve in one flat color per instrument. The take is the record.
enum Look {
  static let ink = NSColor(srgbRed: 0.10, green: 0.09, blue: 0.12, alpha: 1)
  static let quiet = ink.withAlphaComponent(0.72)

  static func font(_ size: CGFloat, _ weight: NSFont.Weight = .semibold) -> NSFont {
    .systemFont(ofSize: size, weight: weight, width: .condensed)
  }
}

extension Focus {
  var color: NSColor {
    switch self {
    case .drums: NSColor(srgbRed: 0.95, green: 0.55, blue: 0.41, alpha: 1)
    case .synth: NSColor(srgbRed: 0.93, green: 0.78, blue: 0.38, alpha: 1)
    case .pad: NSColor(srgbRed: 0.67, green: 0.73, blue: 0.96, alpha: 1)
    case .piano: NSColor(srgbRed: 0.91, green: 0.88, blue: 0.81, alpha: 1)
    }
  }
}

/// What a ring on the record is called.
func ringName(_ pitch: Int, _ focus: Focus) -> String {
  let drums = [36: "Kick", 37: "Side stick", 38: "Snare", 39: "Clap", 41: "Low floor tom", 42: "Closed hi-hat", 43: "High floor tom",
               44: "Pedal hi-hat", 45: "Low tom", 46: "Open hi-hat", 47: "Low mid tom", 48: "High mid tom", 49: "Crash", 50: "High tom",
               51: "Ride", 52: "China", 53: "Ride bell", 54: "Tambourine", 55: "Splash", 56: "Cowbell", 57: "Crash 2", 58: "Vibraslap", 59: "Ride 2"]
  // Live calls MIDI note 60 C3.
  return focus == .drums ? drums[pitch] ?? "Note \(pitch)" : "\(Key.names[pitch % 12])\(pitch / 12 - 2)"
}
