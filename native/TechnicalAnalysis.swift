import Foundation

enum TechnicalAnalysis {
    static func calculate(_ input: [Candle]) -> TechnicalSnapshot? {
        let today = chinaDate(Date(), "yyyy-MM-dd")
        var seen = Set<String>()
        let bars = input.filter { $0.date <= today && parseChina($0.date, "yyyy-MM-dd") != nil && [$0.open, $0.close, $0.high, $0.low, $0.volume].allSatisfy({ $0.isFinite }) && $0.close > 0 && $0.volume >= 0 }.sorted { $0.date > $1.date }.filter { seen.insert($0.date).inserted }.reversed()
        let candles = Array(bars)
        guard let last = candles.last else { return nil }
        let closes = candles.map(\.close)
        func mean(_ count: Int) -> Double? { closes.count >= count ? closes.suffix(count).reduce(0, +) / Double(count) : nil }
        var rsi: Double?
        if closes.count >= 15 {
            var gain = 0.0, loss = 0.0
            for i in 1...14 { let delta = closes[i] - closes[i - 1]; gain += max(0, delta) / 14; loss += max(0, -delta) / 14 }
            if closes.count > 15 {
                for i in 15..<closes.count { let delta = closes[i] - closes[i - 1]; gain = (gain * 13 + max(0, delta)) / 14; loss = (loss * 13 + max(0, -delta)) / 14 }
            }
            rsi = loss == 0 ? (gain == 0 ? 50 : 100) : 100 - 100 / (1 + gain / loss)
        }
        // EMA uses an SMA seed; MACD is published only after both EMAs and 9 signal observations exist.
        func ema(_ length: Int) -> [Double?] {
            var result = [Double?](repeating: nil, count: closes.count)
            guard closes.count >= length else { return result }
            var value = closes.prefix(length).reduce(0, +) / Double(length)
            result[length - 1] = value
            for i in length..<closes.count { value += (closes[i] - value) * 2 / Double(length + 1); result[i] = value }
            return result
        }
        let fast = ema(12), slow = ema(26)
        let diffs = closes.indices.compactMap { i -> Double? in guard let a = fast[i], let b = slow[i] else { return nil }; return a - b }
        var signal: Double?, dif: Double?, histogram: Double?
        if diffs.count >= 9 {
            var dea = diffs.prefix(9).reduce(0, +) / 9
            for value in diffs.dropFirst(9) { dea += (value - dea) * 0.2 }
            signal = dea; dif = diffs.last; histogram = dif.map { ($0 - dea) * 2 }
        }
        let prior = Array(candles.dropLast().suffix(20))
        return TechnicalSnapshot(asOf: last.date, bars: candles.count, ma5: mean(5), ma10: mean(10), ma20: mean(20), ma60: mean(60), rsi14: rsi, macd: dif, signal: signal, histogram: histogram, support20: prior.count == 20 ? prior.map(\.low).min() : nil, resistance20: prior.count == 20 ? prior.map(\.high).max() : nil, priorAverageVolume20: prior.count == 20 ? prior.map(\.volume).reduce(0, +) / 20 : nil, latestVolume: last.volume)
    }
}
