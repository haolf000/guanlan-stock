import Foundation

let appID = "local.guanlan.stock"
let appName = "观澜"
let chinaZone = TimeZone(identifier: "Asia/Shanghai")!

func chinaDate(_ date: Date = Date(), _ format: String = "yyyy-MM-dd HH:mm:ss") -> String {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = chinaZone; f.dateFormat = format
    return f.string(from: date)
}
func parseChina(_ value: String, _ format: String = "yyyy-MM-dd HH:mm:ss") -> Date? {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = chinaZone; f.dateFormat = format; f.isLenient = false
    return f.date(from: value)
}
func jsonObject<T: Encodable>(_ value: T) -> Any {
    guard let data = try? JSONEncoder().encode(value), let object = try? JSONSerialization.jsonObject(with: data) else { return NSNull() }
    return object
}
struct AppError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
func normalizeSymbol(_ input: String) throws -> String {
    let code = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    let digits: String
    if code.count == 8 && ["sh", "sz", "bj"].contains(String(code.prefix(2))) { digits = String(code.suffix(6)) }
    else { digits = code }
    guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { throw AppError("请输入 6 位 A 股代码，例如 600519") }
    let prefix: String
    if digits.hasPrefix("6") { prefix = "sh" }
    else if digits.hasPrefix("0") || digits.hasPrefix("3") { prefix = "sz" }
    else if digits.hasPrefix("4") || digits.hasPrefix("8") || digits.hasPrefix("92") { prefix = "bj" }
    else { throw AppError("暂不支持该代码，请输入沪深北 A 股股票代码") }
    if code.count == 8 && !code.hasPrefix(prefix) { throw AppError("股票代码与市场前缀不一致") }
    return prefix + digits
}
struct Stock: Codable, Identifiable {
    var id: String { symbol }
    var symbol: String
    var name: String
    var cost: Double = 0
    var shares: Int = 0
    var horizon: String = "波段"
    var stopLoss: Double? = nil
    var target: Double? = nil
    var positionConfirmedAt: String? = nil

    var positionContext: PositionContext {
        let status = shares > 0 ? "holding" : positionConfirmedAt == nil ? "unspecified" : "flat"
        return PositionContext(status: status, researchMode: shares > 0 ? "holding_review" : "entry_review", source: "manual", shares: status == "unspecified" ? nil : shares, cost: shares > 0 ? cost : nil, confirmedAt: positionConfirmedAt)
    }
}
struct PositionContext: Codable {
    var status: String
    var researchMode: String
    var source: String
    var shares: Int?
    var cost: Double?
    var confirmedAt: String?
}
struct Quote: Codable {
    var symbol: String
    var name: String
    var price: Double
    var previousClose: Double
    var open: Double
    var high: Double
    var low: Double
    var change: Double
    var changePercent: Double
    var volume: Double
    var turnover: Double
    var turnoverRate: Double?
    var marketCap: Double?
    var timestamp: String
    var fetchedAt: String
    var source: String = "腾讯财经"
    var isValid: Bool { [price, previousClose, open, high, low, change, changePercent, volume, turnover].allSatisfy { $0.isFinite } && price > 0 && previousClose > 0 && volume >= 0 && turnover >= 0 }
    func isFresh(at now: Date = Date(), trading: Bool) -> Bool {
        guard let time = parseChina(timestamp), time <= now.addingTimeInterval(300) else { return false }
        if trading { return now.timeIntervalSince(time) <= 120 }
        // Closed-market snapshots may be used for a dated review, never described as live.
        return chinaDate(time, "yyyy-MM-dd") == chinaDate(now, "yyyy-MM-dd")
    }
}
struct ChartPoint: Codable { var time: String; var price: Double; var volume: Double }
struct Candle: Codable { var date: String; var open: Double; var close: Double; var high: Double; var low: Double; var volume: Double }
struct Flow: Codable {
    var date: String
    var main: Double
    var small: Double
    var medium: Double
    var large: Double
    var superLarge: Double
    var mainPercent: Double?
    var source: String = "东方财富 · 日资金流"
    var timestamp: String? = nil
    var frequency: String = "day"
}
struct NewsItem: Codable {
    var id: String
    var title: String
    var summary: String
    var publishedAt: String
    var source: String
    var url: String
    var kind: String
}
struct Advice: Codable {
    var stance: String
    var summary: String
    var evidence: [String]
    var triggers: [String]
    var risks: [String]
    var limitations: [String]
    var sourceIDs: [String]
    var dimensions: [ResearchDimension]? = nil
}
struct FinancialReport: Codable {
    var reportDate: String
    var publishedAt: String
    var periodName: String
    var revenue: Double?
    var revenueYoY: Double?
    var netProfit: Double?
    var netProfitYoY: Double?
    var deductedProfit: Double?
    var operatingCashFlow: Double?
    var roe: Double?
    var grossMargin: Double?
    var netMargin: Double?
    var debtRatio: Double?
    var eps: Double?
    var source: String = "东方财富 · 财务指标"
    var url: String
}
struct TechnicalSnapshot: Codable {
    var asOf: String
    var bars: Int
    var ma5: Double?
    var ma10: Double?
    var ma20: Double?
    var ma60: Double?
    var rsi14: Double?
    var macd: Double?
    var signal: Double?
    var histogram: Double?
    var support20: Double?
    var resistance20: Double?
    var priorAverageVolume20: Double?
    var latestVolume: Double?
    var note: String = "前复权日线。盘中成交量未完整，不可直接与历史全天成交量比较得出放量结论；历史支撑压力不是成交保证。"
}
struct ResearchDimension: Codable {
    var id: String
    var label: String
    var status: String
    var summary: String
    var evidence: [String]
    var limitations: [String]
    var asOf: String?
}
struct StockDetail: Codable {
    var symbol: String
    var quote: Quote?
    var series: [ChartPoint] = []
    var seriesDate: String = ""
    var candles: [Candle] = []
    var flows: [Flow] = []
    var intradayFlows: [Flow] = []
    var news: [NewsItem] = []
    var issues: [String] = []
    var updatedAt: String = chinaDate()
    var rules: Advice?
    var financials: [FinancialReport]? = nil
    var technicals: TechnicalSnapshot? = nil
}
struct AgentStep: Codable {
    var tool: String
    var label: String
    var at: String
    var status: String
}
struct AnalysisRecord: Codable {
    var id: String = UUID().uuidString
    var symbol: String
    var name: String
    var createdAt: String = chinaDate()
    var mode: String
    var model: String
    var advice: Advice
    var steps: [AgentStep]
    var sources: [NewsItem]
    var dataAsOf: String
    var snapshot: StockDetail? = nil
    var position: Stock? = nil
}
struct AlertRecord: Codable {
    var id: String = UUID().uuidString
    var symbol: String
    var title: String
    var message: String
    var createdAt: String = chinaDate()
    var kind: String
}
struct Settings: Codable {
    var refreshSeconds: Int = 15
    var moveThreshold: Double = 3
    var notifications: Bool = false
    var autoAnalyze: Bool = false
    var apiBase: String = "https://api.openai.com/v1"
    var model: String = "gpt-4.1-mini"
    var menuSymbol: String = ""
}
struct AppState: Codable {
    var stocks: [Stock]
    var quotes: [String: Quote]
    var indexes: [Quote]
    var settings: Settings
    var hasAPIKey: Bool
    var alerts: [AlertRecord]
    var analyses: [AnalysisRecord]
    var marketStatus: String
    var lastRefresh: String?
    var refreshing: Bool
    var error: String?
    var dataDirectory: String
    var loginEnabled: Bool
    var notificationStatus: String
    var version: String = "0.3.0"
    var keyStatus: String = "missing"
    var keyStorage: String? = nil
    var researchJobs: [ResearchJob] = []
}
func scheduledTrading(_ now: Date = Date()) -> Bool {
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = chinaZone
    let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
    guard let weekday = parts.weekday, weekday != 1 && weekday != 7 else { return false }
    let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    return (minute >= 9 * 60 + 30 && minute < 11 * 60 + 30) || (minute >= 13 * 60 && minute < 15 * 60)
}
func marketLabel(_ now: Date = Date(), provider: String = "") -> String {
    if !provider.isEmpty { return provider }
    if scheduledTrading(now) { return "交易时段 · 待行情确认" }
    var calendar = Calendar(identifier: .gregorian); calendar.timeZone = chinaZone
    let minute = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
    if !calendar.isDateInWeekend(now) && minute >= 690 && minute < 780 { return "午间休市" }
    return "非交易时段"
}

// Checkpoints contain input data and public conclusions, never API credentials.
struct ResearchStage: Codable {
    var id: String
    var label: String
    var status: String = "pending"
    var startedAt: String? = nil
    var elapsed: Double = 0
    var error: String? = nil
    var result: ResearchDimension? = nil
    var sourceIDs: [String] = []
}
struct ResearchJob: Codable {
    var id: String = UUID().uuidString
    var symbol: String
    var createdAt: String = chinaDate()
    var status: String = "running"
    var position: Stock
    var snapshot: StockDetail?
    var model: String
    var apiBase: String
    var elapsed: Double = 0
    var stages: [ResearchStage]
    var advice: Advice? = nil
    static func create(stock: Stock, detail: StockDetail, settings: Settings) -> ResearchJob {
        let stages = [ResearchStage(id: "verify", label: "核对数据与持仓快照")] + [("fundamentals", "基本面"), ("capital", "资金面"), ("main_force", "主力动向"), ("news", "消息面"), ("technicals", "技术面")].map { ResearchStage(id: $0.0, label: $0.1 + "分析") } + [ResearchStage(id: "synthesis", label: "结合持仓汇总操作条件")]
        return ResearchJob(symbol: stock.symbol, position: stock, snapshot: detail, model: settings.model, apiBase: settings.apiBase, stages: stages)
    }
    mutating func interrupt() {
        guard status == "running" else { return }
        status = "interrupted"
        for index in stages.indices where stages[index].status == "running" {
            let delta = min(180, max(0, parseChina(stages[index].startedAt ?? "").map { Date().timeIntervalSince($0) } ?? 0))
            elapsed += delta; stages[index].elapsed += delta
            stages[index].status = "failed"; stages[index].error = "应用已退出；已完成步骤保留，可手动继续。中断等待按不超过180秒计入预算"
        }
    }
    var summary: ResearchJob { var copy = self; copy.snapshot = nil; return copy }
}
