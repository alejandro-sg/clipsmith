import Foundation

/// Where clips are kept: a folder per instrument, then per style, with everything worth searching for in the name.
///
///     Pad/Dream pop/Dream pop pad, 95 BPM, D major, 4 bars, slow and lush.mid
public struct Library: Sendable {
  public static let standard = Library(folder: FileManager.default.homeDirectoryForCurrentUser.appending(path: "Music/Clipsmith"))
  public let folder: URL
  public init(folder: URL) { self.folder = folder }

  /// Saves a take. The same clip gives the same file, and a changed one gets a new number, so nothing is ever overwritten.
  public func save(_ take: Take) throws -> (url: URL, isNew: Bool) {
    let data = take.clip.midiFile(named: Self.title(take.request)), request = take.request
    let place = folder.appending(path: request.focus.name).appending(path: request.style.title)
    try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
    let name = Self.name(request)
    for number in 1... {
      let url = place.appending(path: number == 1 ? "\(name).mid" : "\(name) \(number).mid")
      if let existing = try? Data(contentsOf: url) {
        if existing == data { return (url, false) }
      } else if !FileManager.default.fileExists(atPath: url.path) {
        try data.write(to: url, options: .withoutOverwriting)
        return (url, true)
      }
    }
    fatalError("unreachable")
  }

  /// Removes a file that wasn't used after all, and its folders if that leaves them empty.
  public func discard(_ url: URL) {
    try? FileManager.default.removeItem(at: url)
    let style = url.deletingLastPathComponent()
    for directory in [style, style.deletingLastPathComponent()] { rmdir(directory.path) }  // only removes empty folders
  }

  /// Short, for the clip in Live, where tempo and length already show.
  public static func title(_ request: Request) -> String {
    let words = shortened(request.text)
    return "\(request.style.title) \(request.focus.rawValue)" + (words.isEmpty ? "" : ", \(words)")
  }

  static func name(_ request: Request) -> String {
    var parts = ["\(request.style.title) \(request.focus.rawValue)", "\(Int(request.bpm.rounded())) BPM"]
    if let key = request.key, request.focus != .drums { parts.append(key.name) }
    if request.meter != .fourFour { parts.append(request.meter.rawValue.replacingOccurrences(of: "/", with: "-")) }
    parts.append(request.bars == 1 ? "1 bar" : "\(request.bars) bars")
    let words = shortened(request.text)
    if !words.isEmpty { parts.append(words) }
    return parts.joined(separator: ", ")
  }

  /// What the user typed, safe for a file name and cut at a word.
  private static func shortened(_ text: String) -> String {
    let safe = text.map { $0.isLetter || $0.isNumber || " -'&".contains($0) ? $0 : " " }
    var out = ""
    for word in String(safe).split(separator: " ") {
      if out.count + 1 + word.count > 48 || out.utf8.count + 1 + word.utf8.count > 150 { break }
      out += (out.isEmpty ? "" : " ") + word
    }
    return out
  }
}
