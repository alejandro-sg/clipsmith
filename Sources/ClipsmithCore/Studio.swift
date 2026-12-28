import Foundation

public struct Take: Equatable, Sendable {
  public var clip: Clip
  public var request: Request
  public var seed: Int
}

public enum Progress: Sendable {
  /// The model just wrote this note. A take starts empty after each `.take` or `.rejected`.
  case note(RawNote)
  case take(Take)
  case rejected(Rejection)
}

/// Makes takes and keeps only those that hold a steady beat.
public struct Studio: Sendable {
  public let server: Server
  public init(server: Server = Server()) { self.server = server }

  /// Tries seeds in order until there are enough takes. Ends early, with fewer, after `attempts`.
  public func takes(_ request: Request, count: Int, firstSeed: Int, attempts: Int = 12) -> AsyncThrowingStream<Progress, Error> {
    AsyncThrowingStream { stream in
      let task = Task {
        do {
          var found = 0
          for seed in firstSeed..<(firstSeed + attempts) where found < count {
            try Task.checkCancellation()
            do {
              let raw = try await server.notes(for: request, seed: seed) { stream.yield(.note($0)) }
              let clip = try Clip(raw, request, seed: seed)
              found += 1
              stream.yield(.take(Take(clip: clip, request: request, seed: seed)))
            } catch let rejection as Rejection {
              stream.yield(.rejected(rejection))
            }
          }
          stream.finish()
        } catch {
          stream.finish(throwing: error)
        }
      }
      stream.onTermination = { _ in task.cancel() }
    }
  }
}
