import Foundation

public struct Take: Equatable, Sendable {
  public var clip: Clip
  public var request: Request
  public var seed: Int
}

public enum Progress: Sendable {
  /// The model just wrote this note, in the take with this seed. It chose it over the options.
  case note(RawNote, options: [Option], seed: Int)
  case take(Take)
  case rejected(Rejection, seed: Int)
}

/// Makes takes and keeps only those that hold a steady beat.
public struct Studio: Sendable {
  public let server: Server
  public init(server: Server = Server()) { self.server = server }

  /// Tries seeds in order until there are enough takes. Ends early, with fewer, after `attempts`.
  /// Writing several at once is faster, but then which seeds make it depends on which finish first.
  public func takes(_ request: Request, count: Int, firstSeed: Int, attempts: Int = 12, atOnce: Int = 1) -> AsyncThrowingStream<Progress, Error> {
    AsyncThrowingStream { stream in
      let task = Task {
        do {
          try await server.start()
          try await withThrowingTaskGroup(of: Progress.self) { group in
            var seeds = (firstSeed..<(firstSeed + attempts)).makeIterator()
            func startNext() {
              guard let seed = seeds.next() else { return }
              group.addTask {
                do {
                  let raw = try await server.notes(for: request, seed: seed) { stream.yield(.note($0, options: $1, seed: seed)) }
                  return .take(Take(clip: try Clip(raw, request, seed: seed), request: request, seed: seed))
                } catch let rejection as Rejection {
                  return .rejected(rejection, seed: seed)
                }
              }
            }
            for _ in 0..<min(atOnce, Server.slots) { startNext() }
            var found = 0
            while let result = try await group.next() {
              try Task.checkCancellation()
              if case .take = result { found += 1 }
              stream.yield(result)
              if found == count { break }
              startNext()
            }
            group.cancelAll()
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
