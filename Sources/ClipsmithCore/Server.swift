import Foundation

public struct ServerError: LocalizedError {
  public let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

/// Runs the model through llama-server on 127.0.0.1. Starts on first use.
public actor Server {
  public static let modelURL = FileManager.default.homeDirectoryForCurrentUser
    .appending(path: ".cache/clipsmith/MIDI-LLM_Llama-3.2-1B.Q8_0.gguf")
  /// Homebrew's folders. An app opened from Finder doesn't get the shell's PATH.
  public static let executableURL = ["/opt/homebrew/bin/llama-server", "/usr/local/bin/llama-server"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }

  // The wording, the trailing space and the sampling values match upstream's generate_transformers.py.
  static let systemPrompt = "You are a world-class composer. Please compose some music according to the following description: "
  static let maxTokens = 1200

  private let executable: URL?, model: URL
  private let session = URLSession(configuration: .ephemeral)  // keeps prompts out of the on-disk cache
  private var process: Process?, keepAlive: Pipe?, log: URL?, base = URL(string: "http://127.0.0.1")!

  public init(executable: URL? = Server.executableURL, model: URL = Server.modelURL) {
    (self.executable, self.model) = (executable, model)
  }

  public func stop() {
    try? keepAlive?.fileHandleForWriting.close()
    process?.waitUntilExit()
    (process, keepAlive) = (nil, nil)
    if let log { try? FileManager.default.removeItem(at: log) }
  }

  /// One take, as raw notes. Stops as soon as there's enough music.
  func notes(for request: Request, seed: Int, onNote: @Sendable (RawNote) -> Void = { _ in }) async throws -> [RawNote] {
    try await start()
    let text = try await tokenize(Self.systemPrompt + request.prompt + " ")
    let body: [String: Any] = [
      "prompt": text + [Tokens.midiStart], "n_predict": Self.maxTokens, "seed": seed, "temperature": 1.0, "top_p": 0.98,
      "top_k": 0, "min_p": 0.0, "cache_prompt": false, "return_tokens": true, "stream": true,
      "logit_bias": request.bannedTokens.map { [$0, false] as [Any] },
    ]
    let (bytes, response) = try await session.bytes(for: post("completion", body))
    defer { bytes.task.cancel() }  // tells llama-server to stop as well
    try check(response)
    let enough = Tokens.textVocab + Int(request.seconds * 100)
    var tokens: [Int] = []
    for try await line in bytes.lines where line.hasPrefix("data: {") {
      guard let event = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any] else { continue }
      for token in event["tokens"] as? [Int] ?? [] {
        if tokens.count % 3 == 0, token > enough, token < Tokens.durationBase { return try decoded(tokens) }
        tokens.append(token)
        if tokens.count % 3 == 0, let note = Tokens.decode(Array(tokens.suffix(3))).notes.first { onNote(note) }
      }
      if event["stop"] as? Bool == true { break }
    }
    return try decoded(tokens)
  }

  private func decoded(_ tokens: [Int]) throws -> [RawNote] {
    let (notes, malformed) = Tokens.decode(tokens)
    guard Double(malformed) <= 0.05 * Double(notes.count + malformed) else { throw Rejection.malformed }
    return notes
  }

  private func start() async throws {
    if process?.isRunning == true { return }
    guard let executable, FileManager.default.isExecutableFile(atPath: executable.path) else {
      throw ServerError("llama.cpp isn't installed. In Terminal, run: brew install llama.cpp")
    }
    guard FileManager.default.fileExists(atPath: model.path) else {
      throw ServerError("The model isn't downloaded. In the clipsmith folder, run: uv run python -m clipsmith fetch")
    }
    let port = try Self.freePort()
    let log = FileManager.default.temporaryDirectory.appending(path: "clipsmith-server-\(port).log")
    FileManager.default.createFile(atPath: log.path, contents: nil)
    let output = try FileHandle(forWritingTo: log)
    // The shell waits on a pipe that closes when this app ends, even by a crash, and then stops the server.
    let script = """
      "$@" </dev/null & server=$!
      (while kill -0 $server 2>/dev/null; do sleep 0.3; done; kill $$ 2>/dev/null) &
      read -r _; kill $server 2>/dev/null; wait $server
      """
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = ["-c", script, "sh", executable.path, "-m", model.path, "--host", "127.0.0.1", "--port", "\(port)",
                         "-c", "4096", "-np", "1", "--offline"]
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
        return
      }
      do { try await Task.sleep(for: .milliseconds(100)) } catch { stop(); throw error }
    }
    stop()
    throw ServerError("llama-server took too long to start.")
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
