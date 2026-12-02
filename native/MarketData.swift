import Foundation
import CoreFoundation

final class MarketData {
    let session: URLSession
    private let financialCache = FinancialCache()
    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15; config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = ["User-Agent": "Guanlan/0.1 (macOS; personal research)", "Referer": "https://finance.qq.com/"]
        config.urlCache = nil; config.httpCookieStorage = nil; config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }
    func cancelAll() { session.invalidateAndCancel() }
    func fetch(_ url: String) async throws -> Data {
        guard let url = URL(string: url), url.scheme == "https" else { throw AppError("数据地址无效") }
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw AppError("数据服务暂不可用") }
        guard data.count <= 8_000_000 else { throw AppError("数据响应超出限制") }
        return data
    }
    func object(_ url: String) async throws -> [String: Any] {
        let data = try await fetch(url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AppError("数据格式异常") }
        return object
    }
    static func parseQuotes(_ data: Data, fetchedAt: String = chinaDate()) throws -> [String: Quote] {
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        guard let text = String(data: data, encoding: encoding) ?? String(data: data, encoding: .utf8) else { throw AppError("行情字符编码错误") }
        var result: [String: Quote] = [:]
        for line in text.components(separatedBy: ";") {
            guard let equals = line.firstIndex(of: "="), let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last else { continue }
            let symbol = String(line[..<equals]).trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "v_", with: "")
            let parts = String(line[line.index(after: first)..<last]).components(separatedBy: "~")
            guard parts.count > 45 else { continue }
            // An absent field is not a zero price, volume or percentage.
            guard [3, 4, 5, 6, 31, 32, 33, 34, 37].allSatisfy({ Double(parts[$0])?.isFinite == true }) else { continue }
            func number(_ i: Int) -> Double { Double(parts[i])! }
            guard let date = parseChina(parts[30], "yyyyMMddHHmmss") else { continue }
            let quote = Quote(symbol: symbol, name: parts[1], price: number(3), previousClose: number(4), open: number(5), high: number(33), low: number(34), change: number(31), changePercent: number(32), volume: number(6) * 100, turnover: number(37) * 10000, turnoverRate: Double(parts[38]), marketCap: Double(parts[45]).map { $0 * 100_000_000 }, timestamp: chinaDate(date), fetchedAt: fetchedAt)
            if quote.isValid { result[symbol] = quote }
        }
        guard !result.isEmpty else { throw AppError("未获取到有效行情，可能是代码不支持、停牌或接口暂时不可用") }
        return result
    }
    func quotes(_ symbols: [String]) async throws -> [String: Quote] {
        guard !symbols.isEmpty, symbols.count <= 100, symbols.allSatisfy({ $0.range(of: "^(sh|sz|bj)[0-9]{6}$", options: .regularExpression) != nil }) else { throw AppError("行情代码无效或数量过多") }
        return try Self.parseQuotes(await fetch("https://qt.gtimg.cn/q=" + symbols.joined(separator: ",")))
    }
    func minute(_ symbol: String) async throws -> ([ChartPoint], String, String) {
        let root = try await object("https://web.ifzq.gtimg.cn/appstock/app/minute/query?code=\(symbol)")
        guard let data = root["data"] as? [String: Any], let entry = data[symbol] as? [String: Any], let series = entry["data"] as? [String: Any], let lines = series["data"] as? [String] else { throw AppError("分时数据暂不可用") }
        let points = lines.compactMap { line -> ChartPoint? in
            let p = line.split(separator: " ").map(String.init)
            guard p.count >= 3, let price = Double(p[1]), price > 0, let volume = Double(p[2]) else { return nil }
            return ChartPoint(time: p[0], price: price, volume: volume * 100)
        }
        let qt = entry["qt"] as? [String: Any]
        let market = (qt?["market"] as? [String])?.first ?? ""
        var status = ""
        if let sh = market.components(separatedBy: "|").first(where: { $0.hasPrefix("SH_") }) {
            let parts = sh.components(separatedBy: "_"); if parts.count >= 3 { status = parts[2] }
        }
        return (points, series["date"] as? String ?? "", status)
    }
    func candles(_ symbol: String) async throws -> [Candle] {
        let root = try await object("https://web.ifzq.gtimg.cn/appstock/app/fqkline/get?param=\(symbol),day,,,60,qfq")
        guard let data = root["data"] as? [String: Any], let entry = data[symbol] as? [String: Any], let lines = (entry["qfqday"] ?? entry["day"]) as? [[String]] else { throw AppError("日线数据暂不可用") }
        return lines.compactMap { p in
            guard p.count >= 6, let open = Double(p[1]), let close = Double(p[2]), let high = Double(p[3]), let low = Double(p[4]), let volume = Double(p[5]) else { return nil }
            return Candle(date: p[0], open: open, close: close, high: high, low: low, volume: volume * 100)
        }
    }
    static func parseFlows(_ root: [String: Any]) throws -> [Flow] {
        guard let data = root["data"] as? [String: Any], let lines = data["klines"] as? [String] else { throw AppError("资金流数据暂不可用") }
        let records = lines.compactMap { line -> Flow? in
            let p = line.components(separatedBy: ",")
            guard p.count >= 7, parseChina(p[0], "yyyy-MM-dd") != nil, let main = Double(p[1]), let small = Double(p[2]), let medium = Double(p[3]), let large = Double(p[4]), let superLarge = Double(p[5]), let percent = Double(p[6]), [main, small, medium, large, superLarge, percent].allSatisfy({ $0.isFinite }) else { return nil }
            return Flow(date: p[0], main: main, small: small, medium: medium, large: large, superLarge: superLarge, mainPercent: percent)
        }
        guard !records.isEmpty else { throw AppError("暂无有效资金流记录") }
        return records
    }
    func flows(_ symbol: String) async throws -> [Flow] {
        guard !symbol.hasPrefix("bj") else { throw AppError("北交所资金流暂未接入") }
        let secid = (symbol.hasPrefix("sh") ? "1." : "0.") + symbol.suffix(6)
        let root = try await object("https://push2his.eastmoney.com/api/qt/stock/fflow/daykline/get?lmt=10&klt=101&secid=\(secid)&fields1=f1,f2,f3,f7&fields2=f51,f52,f53,f54,f55,f56,f57,f58,f59,f60,f61,f62,f63")
        return try Self.parseFlows(root)
    }
    static func parseIntradayFlows(_ root: [String: Any]) throws -> [Flow] {
        guard let data = root["data"] as? [String: Any], let lines = data["klines"] as? [String] else { throw AppError("分钟资金流暂不可用") }
        let records = lines.compactMap { line -> Flow? in
            let p = line.components(separatedBy: ",")
            guard p.count >= 6, let date = parseChina(p[0], "yyyy-MM-dd HH:mm"), let main = Double(p[1]), let small = Double(p[2]), let medium = Double(p[3]), let large = Double(p[4]), let superLarge = Double(p[5]), [main, small, medium, large, superLarge].allSatisfy({ $0.isFinite }) else { return nil }
            return Flow(date: chinaDate(date, "yyyy-MM-dd"), main: main, small: small, medium: medium, large: large, superLarge: superLarge, mainPercent: nil, source: "东方财富 · 分钟资金流", timestamp: chinaDate(date), frequency: "minute")
        }
        guard !records.isEmpty else { throw AppError("分钟资金流暂无有效记录") }
        return records
    }
    func intradayFlows(_ symbol: String) async throws -> [Flow] {
        guard !symbol.hasPrefix("bj") else { throw AppError("北交所分钟资金流暂未接入") }
        let secid = (symbol.hasPrefix("sh") ? "1." : "0.") + symbol.suffix(6)
        return try Self.parseIntradayFlows(await object("https://push2.eastmoney.com/api/qt/stock/fflow/kline/get?lmt=0&klt=1&secid=\(secid)&fields1=f1,f2,f3,f7&fields2=f51,f52,f53,f54,f55,f56"))
    }
    func announcements(_ symbol: String) async throws -> [NewsItem] {
        let root = try await object("https://np-anotice-stock.eastmoney.com/api/security/ann?sr=-1&page_size=12&page_index=1&ann_type=A&client_source=web&stock_list=\(symbol.suffix(6))")
        guard let data = root["data"] as? [String: Any], let items = data["list"] as? [[String: Any]] else { throw AppError("公司公告暂不可用") }
        return items.compactMap { row in
            guard let id = row["art_code"] as? String, id.range(of: "^AN[0-9]+$", options: .regularExpression) != nil, let title = row["title"] as? String else { return nil }
            let published = String((row["display_time"] as? String ?? row["notice_date"] as? String ?? "").prefix(19))
            let columns = row["columns"] as? [[String: Any]] ?? []
            return NewsItem(id: id, title: Self.stripHTML(title), summary: columns.compactMap { $0["column_name"] as? String }.joined(separator: " · ") + "。当前仅取得公告标题与分类，请打开原文核实。", publishedAt: published, source: "公司公告 · 东方财富索引", url: "https://data.eastmoney.com/notices/detail/\(symbol.suffix(6))/\(id).html", kind: "announcement")
        }
    }
    func news(_ name: String) async throws -> [NewsItem] {
        let article: [String: Any] = ["searchScope": "default", "sort": "latest", "pageIndex": 1, "pageSize": 12]
        let param: [String: Any] = ["uid": "", "keyword": name, "type": ["cmsArticle"], "client": "web", "clientType": "web", "clientVersion": "curr", "param": ["cmsArticle": article]]
        let paramData = try JSONSerialization.data(withJSONObject: param)
        var components = URLComponents(string: "https://search-api-web.eastmoney.com/search/jsonp")!
        components.queryItems = [URLQueryItem(name: "cb", value: "cb"), URLQueryItem(name: "param", value: String(decoding: paramData, as: UTF8.self))]
        let data = try await fetch(components.url!.absoluteString)
        guard let raw = String(data: data, encoding: .utf8), let start = raw.firstIndex(of: "("), let end = raw.lastIndex(of: ")"), start < end, let body = String(raw[raw.index(after: start)..<end]).data(using: .utf8), let root = try JSONSerialization.jsonObject(with: body) as? [String: Any], let result = root["result"] as? [String: Any], let items = result["cmsArticle"] as? [[String: Any]] else { throw AppError("财经新闻暂不可用") }
        return items.compactMap { row in
            guard let id = row["code"] as? String, id.allSatisfy({ $0.isASCII && $0.isNumber }), let title = row["title"] as? String else { return nil }
            return NewsItem(id: "news-" + id, title: Self.stripHTML(title), summary: String(Self.stripHTML(row["content"] as? String ?? "").prefix(1400)), publishedAt: row["date"] as? String ?? "", source: row["mediaName"] as? String ?? "财经新闻", url: "https://finance.eastmoney.com/a/\(id).html", kind: "news")
        }
    }
    static func parseFinancials(_ root: [String: Any], symbol: String, now: Date = Date()) throws -> [FinancialReport] {
        guard let result = root["result"] as? [String: Any], let rows = result["data"] as? [[String: Any]] else { throw AppError("财务指标暂不可用") }
        let cutoff = chinaDate(now, "yyyy-MM-dd")
        let reports = rows.compactMap { row -> FinancialReport? in
            guard row["SECURITY_CODE"] as? String == String(symbol.suffix(6)), let rawDate = row["REPORT_DATE"] as? String, let rawPublished = row["NOTICE_DATE"] as? String else { return nil }
            let date = String(rawDate.prefix(10)), published = String(rawPublished.prefix(10))
            guard parseChina(date, "yyyy-MM-dd") != nil, parseChina(published, "yyyy-MM-dd") != nil, date <= cutoff, published <= cutoff else { return nil }
            func value(_ field: String) -> Double? {
                let n = (row[field] as? NSNumber)?.doubleValue ?? (row[field] as? String).flatMap(Double.init)
                return n?.isFinite == true ? n : nil
            }
            guard value("TOTALOPERATEREVE") != nil || value("PARENTNETPROFIT") != nil else { return nil }
            return FinancialReport(reportDate: date, publishedAt: published, periodName: row["REPORT_DATE_NAME"] as? String ?? date, revenue: value("TOTALOPERATEREVE"), revenueYoY: value("TOTALOPERATEREVETZ"), netProfit: value("PARENTNETPROFIT"), netProfitYoY: value("PARENTNETPROFITTZ"), deductedProfit: value("KCFJCXSYJLR"), operatingCashFlow: value("NETCASH_OPERATE_PK"), roe: value("ROEJQ"), grossMargin: value("XSMLL"), netMargin: value("XSJLL"), debtRatio: value("ZCFZL"), eps: value("EPSJB"), url: "https://emweb.securities.eastmoney.com/PC_HSF10/NewFinanceAnalysis/Index?type=web&code=\(symbol.uppercased())")
        }.sorted { $0.reportDate > $1.reportDate }
        guard !reports.isEmpty else { throw AppError("暂无可核实的已披露财务指标") }
        return reports
    }
    func financials(_ symbol: String) async throws -> [FinancialReport] {
        if let cached = await financialCache.get(symbol) { return cached }
        let marketCode = String(symbol.suffix(6)) + "." + symbol.prefix(2).uppercased()
        var url = URLComponents(string: "https://datacenter.eastmoney.com/securities/api/data/v1/get")!
        url.queryItems = [URLQueryItem(name: "reportName", value: "RPT_F10_FINANCE_MAINFINADATA"), URLQueryItem(name: "filter", value: "(SECUCODE=\"\(marketCode)\")"), URLQueryItem(name: "columns", value: "ALL"), URLQueryItem(name: "sortColumns", value: "REPORT_DATE"), URLQueryItem(name: "sortTypes", value: "-1"), URLQueryItem(name: "pageSize", value: "4"), URLQueryItem(name: "pageNumber", value: "1")]
        let reports = try Self.parseFinancials(await object(url.url!.absoluteString), symbol: symbol)
        await financialCache.set(symbol, reports: reports)
        return reports
    }
    static func stripHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression).replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
    }
    func detail(_ stock: Stock, quote: Quote?) async -> (StockDetail, String) {
        var detail = StockDetail(symbol: stock.symbol, quote: quote)
        var status = ""
        // Independent sources run concurrently; failure of one never fabricates another.
        async let minutesResult = capture { try await self.minute(stock.symbol) }
        async let candlesResult = capture { try await self.candles(stock.symbol) }
        async let flowsResult = capture { try await self.flows(stock.symbol) }
        async let intradayResult = capture { try await self.intradayFlows(stock.symbol) }
        async let announcementResult = capture { try await self.announcements(stock.symbol) }
        async let newsResult = capture { try await self.news(stock.name) }
        async let financialResult = capture { try await self.financials(stock.symbol) }
        switch await minutesResult { case .success(let value): detail.series = value.0; detail.seriesDate = value.1; status = value.2; case .failure: detail.issues.append("分时数据暂不可用") }
        switch await candlesResult { case .success(let value): detail.candles = value; case .failure: detail.issues.append("日线数据暂不可用") }
        detail.technicals = TechnicalAnalysis.calculate(detail.candles)
        switch await financialResult { case .success(let value): detail.financials = value; case .failure: detail.issues.append("基本面财务指标暂不可用，盈利与财务质量判断受限") }
        switch await flowsResult { case .success(let value): detail.flows = value; case .failure: detail.issues.append("日资金流历史暂不可用") }
        switch await intradayResult { case .success(let value): detail.intradayFlows = value; case .failure: detail.issues.append("分钟资金流暂不可用，仅显示可取得的日资金流") }
        if detail.flows.isEmpty && detail.intradayFlows.isEmpty { detail.issues.append("资金流数据缺失，资金相关判断暂停") }
        var news: [NewsItem] = []
        switch await announcementResult { case .success(let value): news += value; case .failure: detail.issues.append("公司公告暂不可用") }
        switch await newsResult { case .success(let value): news += value; case .failure: detail.issues.append("财经新闻暂不可用") }
        var seen = Set<String>()
        detail.news = news.filter { seen.insert($0.id).inserted }.sorted { $0.publishedAt > $1.publishedAt }
        detail.rules = RuleEngine.analyze(stock: stock, detail: detail)
        return (detail, status)
    }
}
private actor FinancialCache {
    private var values: [String: (Date, [FinancialReport])] = [:]
    func get(_ symbol: String) -> [FinancialReport]? {
        guard let entry = values[symbol], Date().timeIntervalSince(entry.0) >= 0, Date().timeIntervalSince(entry.0) < 1800 else { return nil }
        return entry.1
    }
    func set(_ symbol: String, reports: [FinancialReport]) { values[symbol] = (Date(), reports) }
}
func capture<T>(_ operation: () async throws -> T) async -> Result<T, Error> {
    do { return .success(try await operation()) } catch { return .failure(error) }
}
