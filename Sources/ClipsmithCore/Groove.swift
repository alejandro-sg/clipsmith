/// The steady sixteenth-note grid that fits a take best.
struct Groove {
  var score = 0.0  // share of onsets within `tolerance` of the grid
  var tempo = 0.0
  var swing = 0.5  // where the second sixteenth of each eighth falls
  var phase = 0.0  // ms

  static let tolerance = 15.0

  /// Random onsets score about 0.4 near one tempo and 0.55 across the wide range, so the wide search has to clear a higher bar.
  static func find(_ onsets: [Double], near bpm: Double) -> Groove? {
    let close = search(onsets, tempos: stride(from: 0.98, through: 1.02, by: 0.001).map { bpm * $0 })
    if close.score >= 0.8 { return close }
    guard onsets.count >= 16 else { return nil }
    let wide = search(onsets, tempos: stride(from: 0.75, through: 1.25, by: 0.0015).map { bpm * $0 })
    return wide.score >= 0.9 ? wide : nil
  }

  private static func search(_ onsets: [Double], tempos: [Double]) -> Groove {
    var best = Groove(), bestError = Double.infinity
    for tempo in tempos {
      let eighth = 30000 / tempo
      for swing in [0.5, 0.54, 0.58, 0.62, 0.667] {
        for phase in stride(from: 0, to: eighth, by: 5) {
          var hits = 0, error = 0.0
          for x in onsets {
            let r = (x - phase).truncatingRemainder(dividingBy: eighth)
            let p = r < 0 ? r + eighth : r
            let d = min(p, eighth - p, abs(p - swing * eighth))
            error += min(d, tolerance)
            if d <= tolerance { hits += 1 }
          }
          let score = Double(hits) / Double(onsets.count)
          // On a tie the closer fit wins, then the straighter one, which is tried first.
          if score > best.score || (score == best.score && error < bestError - 0.01) {
            best = Groove(score: score, tempo: tempo, swing: swing, phase: phase)
            bestError = error
          }
        }
      }
    }
    return best
  }

  /// The nearest sixteenth, counted from the phase.
  func step(at ms: Double) -> Int {
    let eighth = 30000 / tempo
    let position = (ms - phase) / eighth
    let base = position.rounded(.down), rest = position - base
    let candidates = [(0.0, 0), (swing, 1), (1.0, 2)]
    return Int(base) * 2 + candidates.min { abs(rest - $0.0) < abs(rest - $1.0) }!.1
  }
}
