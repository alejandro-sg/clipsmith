import ClipsmithCore
import Foundation

/// `Clipsmith make`: takes from the command line, for tests and listening sets.
enum Make {
  static let usage = """
    usage: Clipsmith make --out FOLDER [--focus drums|synth|pad|piano] [--style indie|prog|dreamPop] [--text WORDS]
           [--bpm 40-240] [--bars 1|2|4|8] [--meter 4/4|3/4|5/4|7/8] [--key "D major"] [--takes 1-8] [--seed N]
           [--at-once 1-3]  (faster, but the same seed may then give other takes)
    """

  static func run(_ arguments: [String]) async -> Int32 {
    guard let (request, out, takes, seed, atOnce) = parse(arguments) else {
      FileHandle.standardError.write(Data((usage + "\n").utf8))
      return 2
    }
    let studio = Studio()
    var made = 0
    var status: Int32 = 0
    do {
      print("\"\(request.prompt)\"")
      for try await progress in studio.takes(request, count: takes, firstSeed: seed, atOnce: atOnce) {
        switch progress {
        case .note: break
        case .rejected(let why, _): print("  skipped: \(why)")
        case .take(let take):
          made += 1
          let url = try Library(folder: out).save(take).url
          let c = take.clip
          print("  \(url.lastPathComponent): \(c.notes.count) notes, \(Int(c.score * 100))% on the beat, played at \(Int(c.sourceTempo.rounded())) BPM")
        }
      }
      if made < takes { status = 1; print("  only \(made) of \(takes) takes held a steady beat") }
    } catch {
      FileHandle.standardError.write(Data("clipsmith: \(error.localizedDescription)\n".utf8))
      status = 1
    }
    await studio.server.stop()
    return status
  }

  private static func parse(_ arguments: [String]) -> (Request, URL, Int, Int, Int)? {
    var request = Request(), out: URL?, takes = 3, seed = 1, atOnce = 1
    guard arguments.count % 2 == 0 else { return nil }
    for i in stride(from: 0, to: arguments.count, by: 2) {
      let value = arguments[i + 1]
      switch arguments[i] {
      case "--out": out = URL(fileURLWithPath: value)
      case "--text": request.text = value
      case "--focus": guard let f = Focus(rawValue: value) else { return nil }; request.focus = f
      case "--style": guard let s = Style.allCases.first(where: { "\($0)" == value }) else { return nil }; request.style = s
      case "--meter": guard let m = Meter(rawValue: value) else { return nil }; request.meter = m
      case "--bpm": guard let b = Double(value), 40...240 ~= b else { return nil }; request.bpm = b
      case "--bars": guard let b = Int(value), [1, 2, 4, 8].contains(b) else { return nil }; request.bars = b
      case "--takes": guard let t = Int(value), 1...8 ~= t else { return nil }; takes = t
      case "--seed": guard let s = Int(value), 0...1_000_000_000 ~= s else { return nil }; seed = s
      case "--at-once": guard let n = Int(value), 1...3 ~= n else { return nil }; atOnce = n
      case "--key":
        let parts = value.split(separator: " ")
        guard parts.count == 2, let root = Key.names.firstIndex(of: String(parts[0])),
          let scale = Key.Scale(rawValue: String(parts[1])) else { return nil }
        request.key = Key(root: root, scale: scale)
      default: return nil
      }
    }
    return out.map { (request, $0, takes, seed, atOnce) }
  }
}
