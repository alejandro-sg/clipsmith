import Foundation

/// Talks to Clipsmith's helper inside Ableton Live, over a socket file that only this user can open.
public struct Live: Sendable {
  public struct State: Equatable, Sendable {
    public var tempo: Double
    public var meter: Meter?  // nil when Clipsmith doesn't have it
    /// The selected track, if it can take a MIDI clip. Otherwise a send makes a new track.
    public var track: String?
  }
  public struct Placed: Equatable, Sendable {
    public var track: String, place: String
    public var isNewTrack: Bool
  }

  public static let standard = Live(socket: FileManager.default.homeDirectoryForCurrentUser
    .appending(path: "Library/Application Support/Clipsmith/live.sock"))
  private let socket: URL
  public init(socket: URL) { self.socket = socket }

  /// nil when Live isn't running or the helper isn't turned on.
  public func state() async -> State? {
    guard let answer = try? await ask(["do": "state"]), let tempo = answer["tempo"] as? Double else { return nil }
    let meter = (answer["meter"] as? [Int]).flatMap { $0.count == 2 ? Meter(rawValue: "\($0[0])/\($0[1])") : nil }
    return State(tempo: tempo, meter: meter, track: answer["track"] as? String)
  }

  public func send(_ take: Take) async throws -> Placed {
    let clip = take.clip
    let answer = try await ask([
      "do": "send", "until": Date.now.timeIntervalSince1970 + Self.patience, "name": Library.title(take.request), "color": take.request.focus.liveColor,
      "beats": Double(clip.length) / 4, "meter": [clip.meter.parts.count, clip.meter.parts.unit],
      "notes": clip.timed.map { [Double($0.pitch), Double($0.start) / 480, Double($0.end - $0.start) / 480, Double($0.velocity)] },
    ])
    guard let track = answer["track"] as? String, let place = answer["place"] as? String else {
      throw ServerError("Live couldn't add the clip: \(answer["error"] as? String ?? "no reason given")")
    }
    return Placed(track: track, place: place, isNewTrack: answer["new"] as? Bool ?? false)
  }

  private static let patience = 2.0

  private func ask(_ request: [String: Any]) async throws -> [String: Any] {
    let line = try JSONSerialization.data(withJSONObject: request) + Data("\n".utf8), path = socket.path
    let answer = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
      DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try Self.exchange(line, path) }) }
    }
    guard let object = try JSONSerialization.jsonObject(with: answer) as? [String: Any] else { throw ServerError("Live gave an answer Clipsmith doesn't understand.") }
    return object
  }

  private static func exchange(_ line: Data, _ path: String) throws -> Data {
    let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(fd) }
    var wait = timeval(tv_sec: Int(patience) + 1, tv_usec: 0), on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { throw ServerError("The path to Live's helper is too long.") }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
    let size = socklen_t(MemoryLayout<sockaddr_un>.size)
    let ok = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, size) == 0 } }
    guard ok else { throw ServerError("Live isn't connected.") }
    var sent = 0
    while sent < line.count {
      let n = line.withUnsafeBytes { write(fd, $0.baseAddress! + sent, line.count - sent) }
      guard n > 0 else { throw ServerError("Live didn't answer. Close any open dialog in Live and try again.") }
      sent += n
    }
    var answer = Data(), buffer = [UInt8](repeating: 0, count: 4096)
    while !answer.contains(10) {
      let n = read(fd, &buffer, buffer.count)
      guard n > 0, answer.count < 1_000_000 else { throw ServerError("Live didn't answer. Close any open dialog in Live and try again.") }
      answer.append(contentsOf: buffer[0..<n])
    }
    return answer
  }
}

/// Puts the helper where Live looks for it.
public struct LiveHelper: Sendable {
  let source: URL, destination: URL
  public init(source: URL, userLibrary: URL = LiveHelper.userLibrary()) {
    (self.source, destination) = (source, userLibrary.appending(path: "Remote Scripts/Clipsmith"))
  }

  public var isInstalled: Bool { FileManager.default.fileExists(atPath: destination.appending(path: "bridge.py").path) }

  /// Adds or updates the helper's two files and touches nothing else.
  public func install() throws {
    let files = FileManager.default
    if files.fileExists(atPath: destination.path), !isInstalled {
      throw ServerError("There's already another \"Clipsmith\" folder in \(destination.deletingLastPathComponent().path).")
    }
    try files.createDirectory(at: destination, withIntermediateDirectories: true)
    for name in ["bridge.py", "__init__.py"] {
      let data = try Data(contentsOf: source.appending(path: name)), url = destination.appending(path: name)
      if (try? Data(contentsOf: url)) != data { try data.write(to: url, options: .atomic) }
    }
  }

  /// The folder set in the newest Live's preferences, or else the usual one.
  public static func userLibrary(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
    let settings = home.appending(path: "Library/Preferences/Ableton")
    let versions = ((try? FileManager.default.contentsOfDirectory(atPath: settings.path)) ?? []).filter { $0.hasPrefix("Live ") }
      .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
    for version in versions {
      guard let text = try? String(contentsOf: settings.appending(path: "\(version)/Library.cfg"), encoding: .utf8),
        let section = text.firstMatch(of: #/<UserLibrary>[\s\S]*?</UserLibrary>/#)?.output,
        let name = section.firstMatch(of: #/<ProjectName Value="([^"]+)"/#)?.output.1,
        let path = section.firstMatch(of: #/<ProjectPath Value="([^"]+)"/#)?.output.1 else { continue }
      let plain = (String(path) + "/" + name).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&apos;", with: "'")
      if FileManager.default.fileExists(atPath: plain) { return URL(fileURLWithPath: plain) }
    }
    return home.appending(path: "Music/Ableton/User Library")
  }
}

extension Focus {
  /// The instrument's sleeve color, for the clip.
  var liveColor: Int {
    switch self {
    case .drums: 0xF28C69
    case .synth: 0xEDC761
    case .pad: 0xABBAF5
    case .piano: 0xE8E0CF
    }
  }
}
