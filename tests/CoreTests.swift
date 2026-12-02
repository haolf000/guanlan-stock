import Foundation
import CoreFoundation

var checkCount = 0
func check(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    guard try condition() else { throw AppError("FAIL: " + message) }; checkCount += 1
}
func rejects(_ operation: () throws -> Void, _ message: String) throws {
    do { try operation() } catch { checkCount += 1; return }
    throw AppError("FAIL: " + message)
}
final class MockProtocol: URLProtocol {
    static var responses: [[String: Any]] = []
    static var requests: [[String: Any]] = []
    static var status = 200
    static let lock = NSLock()
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        let payload = Self.responses.isEmpty ? [:] : Self.responses.removeFirst()
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open(); defer { stream.close() }
            var data = Data(), bytes = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&bytes, maxLength: bytes.count); if n <= 0 { break }; data.append(contentsOf: bytes.prefix(n)) }
            body = data
        }
        if let data = body, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { Self.requests.append(object) }
        let status = Self.status
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: (try? JSONSerialization.data(withJSONObject: payload)) ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct CoreTests {
    static func main() async {
        do {
            if CommandLine.arguments.contains("--probe") { try await probe(); return }
            try core(); try storage(); try await agent()
            print("PASS: \(checkCount) assertions — A 股代码、行情单位、资金口径、过期暂停、SQLite 清理、Agent 工具与引用校验")
        } catch { fputs("\(error.localizedDescription)\n", stderr); exit(1) }
    }
    static func quote() -> Quote {
        Quote(symbol: "sh600519", name: "贵州茅台", price: 1481.06, previousClose: 1465.50, open: 1464.33, high: 1486.43, low: 1450.10, change: 15.56, changePercent: 1.06, volume: 3856000, turnover: 5679880000, turnoverRate: 0.31, marketCap: 1851446000000, timestamp: "2026-12-01 16:14:36", fetchedAt: "2026-12-01 18:00:00")
    }
    static func core() throws {
        try check(try normalizeSymbol("600519") == "sh600519", "上海代码")
        try check(try normalizeSymbol(" SZ300750 ") == "sz300750", "深圳前缀与空白")
        try check(try normalizeSymbol("920001") == "bj920001", "北交所新代码")
        try rejects({ _ = try normalizeSymbol("sz600519") }, "拒绝市场不匹配")
        try rejects({ _ = try normalizeSymbol("600519,sh000001") }, "拒绝请求注入")
        try rejects({ _ = try normalizeSymbol("６００５１９") }, "拒绝全角数字")
        try rejects({ _ = try normalizeSymbol("123456") }, "拒绝未支持代码")
        let raw = "v_sh600519=\"1~贵州茅台~600519~1481.06~1465.50~1464.33~38560~20957~17604~1481.00~19~1480.96~8~1480.95~1~1480.71~1~1480.60~1~1481.06~0~1481.17~1~1481.20~1~1481.66~1~1481.96~1~~20261201161436~15.56~1.06~1486.43~1450.10~1481.06/38560/5679880937~38560~567988~0.31~22.53~~1486.43~1450.10~2.48~18514.46~18514.46~6.83~1612.05\";"
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
        let quotes = try MarketData.parseQuotes(raw.data(using: encoding)!)
        try check(quotes["sh600519"]?.name == "贵州茅台", "GB18030 中文名称")
        try check(quotes["sh600519"]?.price == 1481.06, "真实格式价格")
        try check(quotes["sh600519"]?.volume == 3_856_000, "手转股")
        try check(quotes["sh600519"]?.turnover == 5_679_880_000, "万元转元")
        try check(quotes["sh600519"]?.timestamp == "2026-12-01 16:14:36", "行情时间不是拉取时间")
        try rejects({ _ = try MarketData.parseQuotes(Data("v_pv_none_match=\"1\";".utf8)) }, "无数据不能解析成零价格")
        try rejects({ _ = try MarketData.parseQuotes(raw.replacingOccurrences(of: "~1.06~", with: "~-~").data(using: encoding)!) }, "缺失涨跌幅不能显示0")
        try rejects({ _ = try MarketData.parseQuotes(raw.replacingOccurrences(of: "~1.06~", with: "~nan~").data(using: encoding)!) }, "非有限行情字段不进入状态")
        let flow = try MarketData.parseFlows(["data": ["klines": ["2026-12-01,-251042000.0,-227370.0,251269376.0,-164583136.0,-86458864.0,-4.42,-0.00,4.42,-2.90,-1.52,1481.06,1.06"]]])
        try check(flow[0].main == -251_042_000, "资金单位为元")
        try check(flow[0].main == flow[0].large + flow[0].superLarge, "主力=大单+超大单")
        let intraday = try MarketData.parseIntradayFlows(["data": ["klines": ["2026-12-01 15:00,-251042021.0,-227365.0,251269385.0,-164583139.0,-86458882.0"]]])
        try check(intraday[0].timestamp == "2026-12-01 15:00:00", "分钟资金保留时间")
        try check(intraday[0].mainPercent == nil, "缺失占比不能编为0")
        try rejects({ _ = try MarketData.parseFlows(["data": ["klines": ["2026-12-01,-,0,0,0,0,0"]]]) }, "资金字段缺失不当成零")
        let closed = parseChina("2026-12-01 18:00:00")!
        try check(quote().isFresh(at: closed, trading: false), "收盘当日快照可带日期复盘")
        try check(!quote().isFresh(at: closed, trading: true), "盘中过期120秒停用")
        try check(!quote().isFresh(at: parseChina("2026-12-02 10:00:00")!, trading: false), "不能将昨日快照当今日")
        try check(scheduledTrading(parseChina("2026-12-01 09:30:00")!), "开盘边界")
        try check(!scheduledTrading(parseChina("2026-12-01 11:30:00")!), "午休边界")
        try check(!scheduledTrading(parseChina("2026-12-01 12:30:00")!), "午休不轮询盘中频率")
        try check(scheduledTrading(parseChina("2026-12-01 13:00:00")!), "下午开盘")
        try check(!scheduledTrading(parseChina("2026-12-01 15:00:00")!), "收盘边界")
        try check(!scheduledTrading(parseChina("2026-12-05 10:00:00")!), "周末")
        var detail = StockDetail(symbol: "sh600519", quote: quote(), flows: flow, intradayFlows: intraday)
        let stock = Stock(symbol: "sh600519", name: "贵州茅台", cost: 1500, shares: 100, stopLoss: 1490)
        let advice = RuleEngine.analyze(stock: stock, detail: detail, now: closed)
        try check(advice.stance == "检查风险条件", "自定义风险价触发")
        try check(advice.evidence.contains(where: { $0.contains("-1894.00") }), "持仓亏损计算")
        try check(advice.risks.contains(where: { $0.contains("分歧") }), "涨价资金流出分歧")
        try check(advice.limitations.contains(where: { $0.contains("未返回今日消息") }), "无消息与没有消息有区别")
        detail.quote?.timestamp = "2026-11-30 15:00:00"
        try check(RuleEngine.analyze(stock: stock, detail: detail, now: closed).stance == "等待有效数据", "过期行情中止判断")
        var intradayDetail = StockDetail(symbol: "sh600519", quote: quote(), flows: flow)
        intradayDetail.quote?.timestamp = "2026-12-01 10:00:00"
        let morning = parseChina("2026-12-01 10:00:30")!
        let dailyOnly = RuleEngine.analyze(stock: stock, detail: intradayDetail, now: morning)
        try check(!dailyOnly.evidence.contains(where: { $0.contains("主力累计") }), "盘中日资金无分钟时间不用于当前判断")
        intradayDetail.intradayFlows = intraday
        try check(!RuleEngine.analyze(stock: stock, detail: intradayDetail, now: morning).evidence.contains(where: { $0.contains("主力累计") }), "未来分钟资金不能参与判断")
        try rejects({ _ = try ResearchAgent.endpoint("http://api.example.com/v1") }, "API禁用明文HTTP")
        try rejects({ _ = try ResearchAgent.endpoint("https://key@api.example.com/v1") }, "API禁止URL凭证")
        try check(try ResearchAgent.endpoint("https://api.example.com/v1").path == "/v1/chat/completions", "兼容API地址")
    }
    static func storage() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("guanlan-tests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Storage(directory: root.appendingPathComponent(appID))
        let sibling = root.appendingPathComponent("keep.txt"); try Data("keep".utf8).write(to: sibling)
        try db.put("stocks", [Stock(symbol: "sh600519", name: "贵州茅台", cost: 1500, shares: 100)])
        try check(db.get("stocks", as: [Stock].self)?.first?.shares == 100, "持仓SQLite往返")
        let alert = AlertRecord(symbol: "sh600519", title: "测试", message: "测试", kind: "price")
        try db.append(alert, kind: "alert", id: alert.id)
        try check(db.history("alert", as: AlertRecord.self).first?.id == alert.id, "历史SQLite往返")
        try check(db.get("missing", as: String.self) == nil, "缺失配置")
        try db.wipe()
        try check(!FileManager.default.fileExists(atPath: db.directory.path), "清理删除数据库及WAL目录")
        try check(FileManager.default.fileExists(atPath: sibling.path), "清理不影响其他文件")
        let unsafe = try Storage(directory: root.appendingPathComponent("not-owned"))
        try rejects({ try unsafe.wipe() }, "清理路径校验")
    }
    static func agent() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockProtocol.self]
        let agent = ResearchAgent(session: URLSession(configuration: config))
        var q = quote(); q.timestamp = chinaDate()
        let stock = Stock(symbol: q.symbol, name: q.name)
        let detail = StockDetail(symbol: q.symbol, quote: q)
        let advice = Advice(stance: "继续观察", summary: "证据不足，等待条件。", evidence: ["行情来自工具"], triggers: ["有效消息出现后重评"], risks: ["资金数据缺失"], limitations: ["仅当前快照"], sourceIDs: [])
        let calls = ResearchAgent.toolLabels.keys.sorted().enumerated().map { index, name -> [String: Any] in ["id": "call-\(index)", "type": "function", "function": ["name": name, "arguments": "{}"]] }
        let assistant: [String: Any] = ["role": "assistant", "content": NSNull(), "tool_calls": calls]
        let first: [String: Any] = ["choices": [["message": assistant]]]
        let final: [String: Any] = ["choices": [["message": ["role": "assistant", "content": String(decoding: try JSONEncoder().encode(advice), as: UTF8.self)]]]]
        MockProtocol.responses = [first, final]; MockProtocol.requests = []
        let result = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }
        try check(result.steps.count == 4, "真实工具调用循环完成四类证据")
        try check(result.snapshot?.quote?.price == q.price, "研究保留原始快照")
        try check(result.position?.symbol == stock.symbol, "研究保留持仓快照")
        try check(result.mode == "agent", "Agent与规则区分")
        try check(MockProtocol.requests.count == 2, "工具回传后生成建议")
        let messages = MockProtocol.requests.last?["messages"] as? [[String: Any]] ?? []
        try check(messages.filter { $0["role"] as? String == "tool" }.count == 4, "四个工具结果确实回传")
        MockProtocol.responses = [final]
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("未调用工具的回答应拒绝") } catch { try check(error.localizedDescription.contains("证据核对"), "拒绝未调查就给建议") }
        var bad = advice; bad.sourceIDs = ["invented-source"]
        MockProtocol.responses = [first, ["choices": [["message": ["content": String(decoding: try JSONEncoder().encode(bad), as: UTF8.self)]]]]]
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("虚构引用应拒绝") } catch { try check(error.localizedDescription.contains("未检索到"), "拒绝虚构引用") }
        var stale = detail; stale.quote?.timestamp = "2020-01-01 10:00:00"
        do { _ = try await agent.run(stock: stock, detail: stale, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("旧行情应拒绝") } catch { try check(error.localizedDescription.contains("过期"), "Agent也遵守数据过期门禁") }
    }
    static func probe() async throws {
        let market = MarketData()
        let quotes = try await market.quotes(["sh000001", "sz399001", "sz399006", "sh600519", "sz300750"])
        guard let quote = quotes["sh600519"] else { throw AppError("缺少真实股票行情") }
        let (detail, status) = await market.detail(Stock(symbol: quote.symbol, name: quote.name), quote: quote)
        print("行情 \(quotes.count) 条；\(quote.name) \(quote.price)；行情时间 \(quote.timestamp)")
        print("分时 \(detail.series.count)；日线 \(detail.candles.count)；日资金 \(detail.flows.count)；分钟资金 \(detail.intradayFlows.count)；消息 \(detail.news.count)；市场 \(status)")
        print("接口问题：\(detail.issues.joined(separator: "；"))")
        if detail.flows.isEmpty { do { _ = try await market.flows(quote.symbol) } catch { print("日资金错误：\(error.localizedDescription)") } }
        if detail.intradayFlows.isEmpty { do { _ = try await market.intradayFlows(quote.symbol) } catch { print("分钟资金错误：\(error.localizedDescription)") } }
        guard detail.series.count > 0, detail.flows.count > 0, detail.intradayFlows.count > 0, detail.news.count > 0 else { throw AppError("真实接口验收不完整") }
        print("PASS: 真实行情、日/分钟资金、消息接口验收")
    }
}
