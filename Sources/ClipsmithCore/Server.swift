import Foundation

public struct ServerError: LocalizedError {
  public let errorDescription: String?
  /// A Terminal command that fixes it.
  public let command: String?
  init(_ message: String, command: String? = nil) { (errorDescription, self.command) = (message, command) }
}

/// Runs the model through llama-server on 127.0.0.1. Starts on first use.
public actor Server {
  public static let modelURL = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: ".cache/clipsmith/MIDI-LLM_Llama-3.2-1B.Q8_0.gguf")
  static let modelSize = 1_841_405_120
  /// Homebrew's folders. An app opened from Finder doesn't get the shell's PATH.
  private static var installed: URL? {
    ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
      .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
  }
  /// How many takes can be written at once.
  static let slots = 3

  // The wording, the trailing space and the sampling values match upstream's generate_transformers.py.
  static let systemPrompt = "You are a world-class composer. Please compose some music according to the following description: "
  static let maxTokens = 1200

  private let executable: URL?, model: URL
  private let session = URLSession(configuration: .ephemeral)  // keeps prompts out of the on-disk cache
  private var process: Process?, keepAlive: Pipe?, log: URL?, base = URL(string: "http://127.0.0.1")!
  private var isStarting = false
  /// Without it, any web page or program on this Mac could use the server.
  private let key = (0..<4).map { _ in String(UInt64.random(in: .min ... .max), radix: 16) }.joined()

  public init(executable: URL? = nil, model: URL = Server.modelURL) {
    (self.executable, self.model) = (executable, model)
  }

  public func stop() {
    try? keepAlive?.fileHandleForWriting.close()
    process?.waitUntilExit()
    (process, keepAlive) = (nil, nil)
    if let log { try? FileManager.default.removeItem(at: log) }
  }

  /// One take, as raw notes. Stops as soon as there's enough music.
  func notes(for request: Request, seed: Int, onNote: @Sendable (RawNote, [Option]) -> Void = { _, _ in }) async throws -> [RawNote] {
    try await start()
    let text = try await tokenize(Self.systemPrompt + request.prompt + " ")
    let body: [String: Any] = [
      "prompt": text + [Tokens.midiStart], "n_predict": Self.maxTokens, "seed": seed, "temperature": 1.0, "top_p": 0.98,
      "top_k": 0, "min_p": 0.0, "cache_prompt": false, "return_tokens": true, "stream": true,
      "logit_bias": request.bannedTokens.map { [$0, false] as [Any] },
      "n_probs": 8, "post_sampling_probs": true,  // only reports what was considered. The notes come out the same
    ]
    do {
      return try await stream(post("completion", body), request, onNote)
    } catch let error as URLError where error.code != .cancelled {
      stop()  // so the next try starts afresh
      throw ServerError("The model stopped unexpectedly. Try again.")
    }
  }

  private func stream(_ call: URLRequest, _ request: Request, _ onNote: @Sendable (RawNote, [Option]) -> Void) async throws -> [RawNote] {
    let (bytes, response) = try await session.bytes(for: call)
    defer { bytes.task.cancel() }  // tells llama-server to stop as well
    try check(response)
    let enough = Tokens.textVocab + Int(request.seconds * 100)
    var tokens: [Int] = [], malformed = 0, shares: [Int: [(token: Int, share: Double)]] = [:]  // by place in `tokens`
    for try await line in bytes.lines where line.hasPrefix("data: {") || line.hasPrefix("error: {") {
      guard let event = try JSONSerialization.jsonObject(with: Data(line.drop { $0 != "{" }.utf8)) as? [String: Any] else { continue }
      if event["error"] != nil { throw Rejection.malformed }  // llama-server gives up when a take turns into odd text
      let new = event["tokens"] as? [Int] ?? []
      if let choices = event["completion_probabilities"] as? [[String: Any]], choices.count == new.count {
        for (i, choice) in choices.enumerated() {
          shares[tokens.count + i] = (choice["top_probs"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? Int, let share = $0["prob"] as? Double else { return nil }
            return (id, share)
          }
        }
      }
      for token in new {
        if tokens.count % 3 == 0, token > enough, token < Tokens.durationBase { return try decoded(tokens) }
        tokens.append(token)
        guard tokens.count % 3 == 0 else { continue }
        let latest = Array(tokens.suffix(3)), places = (tokens.count - 3)..<tokens.count
        if let note = Tokens.decode(latest).notes.first {
          onNote(note, Tokens.options(latest, places.compactMap { shares[$0] }))
        } else { malformed += 1 }
        for place in places { shares[place] = nil }
        // Already too many for the longest take, so don't wait for the rest.
        if Double(malformed) > 0.05 * Double(Self.maxTokens / 3) { throw Rejection.malformed }
      }
      if event["stop"] as? Bool == true { return try decoded(tokens) }
    }
    throw URLError(.networkConnectionLost)  // ended without saying it was done
  }

  private func decoded(_ tokens: [Int]) throws -> [RawNote] {
    let (notes, malformed) = Tokens.decode(tokens)
    guard Double(malformed) <= 0.05 * Double(notes.count + malformed) else { throw Rejection.malformed }
    return notes
  }

  func start() async throws {
    while isStarting { try await Task.sleep(for: .milliseconds(50)) }
    if process?.isRunning == true { return }
    isStarting = true
    defer { isStarting = false }
    guard let executable = executable ?? Self.installed, FileManager.default.isExecutableFile(atPath: executable.path) else {
      throw ServerError("llama.cpp isn't installed. Run this in Terminal:", command: "brew install llama.cpp")
    }
    let fetch = "uv run python -m clipsmith fetch"
    guard let size = try? FileManager.default.attributesOfItem(atPath: model.path)[.size] as? Int else {
      throw ServerError("The model isn't downloaded. Run this in Terminal, in the clipsmith folder:", command: fetch)
    }
    if model == Self.modelURL, size != Self.modelSize {
      throw ServerError("The model file is damaged. To download it again, run this in Terminal, in the clipsmith folder:", command: fetch)
    }
    removeOldLogs()
    let port = try Self.freePort()
    let log = FileManager.default.temporaryDirectory.appending(path: "clipsmith-server-\(port).log")
    FileManager.default.createFile(atPath: log.path, contents: nil)
    let output = try FileHandle(forWritingTo: log)
    // The shell waits on a pipe that closes when this app ends, even by a crash, and then stops the server.
    let script = """
      exec 3<&0
      "$@" </dev/null 3<&- & server=$!
      (read -r _ <&3; kill $server 2>/dev/null) &
      wait $server; code=$?; kill $! 2>/dev/null; exit $code
      """
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "sh", executable.path, "-m", model.path, "--host", "127.0.0.1", "--port", "\(port)",
                         "-c", "\(4096 * Self.slots)", "-np", "\(Self.slots)", "--offline", "--alias", "clipsmith", "--sleep-idle-seconds", "300"]
    // In the environment, because arguments show in the process list.
    process.environment = ProcessInfo.processInfo.environment.merging([
      "LLAMA_API_KEY": key, "LLAMA_ARG_CORS_ORIGINS": "localhost", "LLAMA_ARG_UI": "0", "LLAMA_ARG_ENDPOINT_SLOTS": "0",
    ]) { $1 }
    (process.standardInput, process.standardOutput, process.standardError) = (pipe, output, output)
    try process.run()
    (self.process, self.keepAlive, self.log) = (process, pipe, log)
    base = URL(string: "http://127.0.0.1:\(port)")!

    let deadline = Date.now.addingTimeInterval(120)
    while Date.now < deadline {
      if !process.isRunning {
        let tail = (try? String(contentsOf: log, encoding: .utf8))?.suffix(400) ?? ""
        stop()
        throw ServerError("llama-server stopped while starting. \(tail)")
      }
      if let (_, response) = try? await session.data(from: base.appending(path: "health")),
        (response as? HTTPURLResponse)?.statusCode == 200 {
        try? FileManager.default.removeItem(at: log)  // only needed to explain a failed start
        // Another program could have taken the port first. Ours refuses calls without the key.
        let open = try? await session.data(from: base.appending(path: "props")).1 as? HTTPURLResponse
        guard process.isRunning, open?.statusCode == 401 else {
          stop()
          throw ServerError("The model server didn't start safely. Try again.")
        }
        return
      }
      do { try await Task.sleep(for: .milliseconds(100)) } catch { stop(); throw error }
    }
    stop()
    throw ServerError("llama-server took too long to start.")
  }

  /// Left behind if the app was killed while starting.
  private func removeOldLogs() {
    let folder = FileManager.default.temporaryDirectory
    for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    where name.hasPrefix("clipsmith-server-") && name.hasSuffix(".log") {
      try? FileManager.default.removeItem(at: folder.appending(path: name))
    }
  }

  private func tokenize(_ text: String) async throws -> [Int] {
    let body: [String: Any] = ["content": text, "add_special": true, "parse_special": false]
    let (data, response) = try await session.data(for: post("tokenize", body))
    try check(response)
    guard let tokens = (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["tokens"] as? [Int] else {
      throw ServerError("llama-server gave an answer Clipsmith doesn't understand.")
    }
    return tokens
  }

  private func post(_ path: String, _ body: [String: Any]) throws -> URLRequest {
    var request = URLRequest(url: base.appending(path: path), timeoutInterval: 120)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    return request
  }

  private func check(_ response: URLResponse) throws {
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw ServerError("llama-server answered with error \(status).") }
  }

  private static func freePort() throws -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    let ok = withUnsafeMutablePointer(to: &address) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) == 0 && getsockname(fd, $0, &size) == 0 }
    }
    guard fd >= 0, ok else { throw ServerError("No free network port.") }
    return Int(UInt16(bigEndian: address.sin_port))
  }
}
