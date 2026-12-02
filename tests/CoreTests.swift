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
    static var failure: URLError?
    static var timeouts: [TimeInterval] = []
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
        let failure = Self.failure
        Self.timeouts.append(request.timeoutInterval)
        Self.lock.unlock()
        if let failure { client?.urlProtocol(self, didFailWithError: failure); return }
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
            if CommandLine.arguments.contains("--probe-research") { try await probeResearch(); return }
            try core(); try storage(); try researchInputs(); try await agent(); try await credentials()
            print("PASS: \(checkCount) assertions — 持仓语义、五维研究、财务披露、技术指标、SQLite、Agent 工具与引用校验")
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
        let advice = Advice(stance: "建仓观察", summary: "证据不足，等待条件。", evidence: ["行情来自工具"], triggers: ["有效消息出现后重评"], risks: ["资金数据缺失"], limitations: ["仅当前快照"], sourceIDs: [], dimensions: ResearchCoverage.evaluate(detail))
        let calls = ResearchAgent.toolLabels.keys.sorted().enumerated().map { index, name -> [String: Any] in ["id": "call-\(index)", "type": "function", "function": ["name": name, "arguments": "{}"]] }
        let assistant: [String: Any] = ["role": "assistant", "content": NSNull(), "tool_calls": calls]
        let first: [String: Any] = ["choices": [["message": assistant]]]
        let final: [String: Any] = ["choices": [["message": ["role": "assistant", "content": String(decoding: try JSONEncoder().encode(advice), as: UTF8.self)]]]]
        MockProtocol.responses = [first, final]; MockProtocol.requests = []
        let result = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }
        try check(result.steps.count == 7, "调用七个工具覆盖五维与持仓视角")
        try check(result.snapshot?.quote?.price == q.price, "研究保留原始快照")
        try check(result.position?.symbol == stock.symbol, "研究保留持仓快照")
        try check(result.mode == "agent", "Agent与规则区分")
        try check(MockProtocol.requests.count == 2, "工具回传后生成建议")
        let messages = MockProtocol.requests.last?["messages"] as? [[String: Any]] ?? []
        try check(messages.filter { $0["role"] as? String == "tool" }.count == 7, "七个工具结果确实回传")
        let toolPayloads = messages.filter { $0["role"] as? String == "tool" }.compactMap { row -> [String: Any]? in guard let text = row["content"] as? String else { return nil }; return (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] }
        let positionPayload = toolPayloads.compactMap { $0["positionContext"] as? [String: Any] }.first
        try check(positionPayload?["status"] as? String == "unspecified", "未录入持仓通过工具标为未知")
        try check(positionPayload?["shares"] == nil, "未知持仓不向模型伪造0股")
        try check(result.advice.dimensions?.first(where: { $0.id == "main_force" })?.status == "unavailable", "检查资金工具不等于资金数据可用")
        var flat = stock; flat.positionConfirmedAt = chinaDate()
        MockProtocol.responses = [first, final]
        let emptyPosition = try await agent.run(stock: flat, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }
        try check(emptyPosition.position?.positionContext.status == "flat", "已确认0股也能完成Agent建仓研究")
        var missingDimension = advice; missingDimension.dimensions?.removeLast()
        MockProtocol.responses = [first, ["choices": [["message": ["content": String(decoding: try JSONEncoder().encode(missingDimension), as: UTF8.self)]]]]]
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("漏掉维度应拒绝") } catch { try check(error.localizedDescription.contains("五个维度"), "拒绝未覆盖全部维度的建议") }
        var fabricatedAvailability = advice; fabricatedAvailability.dimensions = advice.dimensions?.map { item in var value = item; value.status = "available"; value.evidence = ["虚构证据"]; return value }
        MockProtocol.responses = [first, ["choices": [["message": ["content": String(decoding: try JSONEncoder().encode(fabricatedAvailability), as: UTF8.self)]]]]]
        let verified = try await agent.run(stock: flat, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }
        try check(verified.advice.dimensions?.first(where: { $0.id == "fundamentals" })?.status == "unavailable", "模型不能伪造基本面可用状态")
        try check(verified.advice.dimensions?.allSatisfy { !$0.evidence.contains("虚构证据") } == true, "维度证据来自程序校验的数据")
        MockProtocol.responses = [final]
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("未调用工具的回答应拒绝") } catch { try check(error.localizedDescription.contains("证据核对"), "拒绝未调查就给建议") }
        var bad = advice; bad.sourceIDs = ["invented-source"]
        MockProtocol.responses = [first, ["choices": [["message": ["content": String(decoding: try JSONEncoder().encode(bad), as: UTF8.self)]]]]]
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("虚构引用应拒绝") } catch { try check(error.localizedDescription.contains("未检索到"), "拒绝虚构引用") }
        MockProtocol.failure = URLError(.timedOut); MockProtocol.requests = []; MockProtocol.timeouts = []
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("超时应返回地址提示") } catch { try check(error.localizedDescription.contains("/v1") && error.localizedDescription.contains("超时"), "超时提示核对路径，不断言一定是漏填v1") }
        try check(MockProtocol.requests.count == 1, "超时不增加自动请求")
        try check(MockProtocol.timeouts == [60], "保留现有请求等待时间")
        MockProtocol.failure = nil; MockProtocol.status = 404; MockProtocol.responses = [[:]]
        do { _ = try await agent.run(stock: stock, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("404应返回地址提示") } catch { try check(error.localizedDescription.contains("404") && error.localizedDescription.contains("/v1"), "404提示完整API基础路径") }
        MockProtocol.status = 200
        try check(try ResearchAgent.endpoint("https://example.test").path == "/chat/completions", "只提示不改写用户基础路径")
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
    static func researchInputs() throws {
        let legacy = Data("{\"symbol\":\"sh600519\",\"name\":\"贵州茅台\",\"cost\":0,\"shares\":0,\"horizon\":\"波段\"}".utf8)
        var stock = try JSONDecoder().decode(Stock.self, from: legacy)
        try check(stock.positionContext.status == "unspecified", "旧数据库默认0股兼容为未录入")
        try check(stock.positionContext.shares == nil, "未知不是空仓")
        stock.positionConfirmedAt = "2026-12-01 18:00:00"
        try check(stock.positionContext.status == "flat", "明确0股记录为空仓")
        try check(stock.positionContext.researchMode == "entry_review", "空仓研究入场条件")
        let rules = RuleEngine.analyze(stock: stock, detail: StockDetail(symbol: stock.symbol, quote: quote()), now: parseChina("2026-12-01 18:00:00")!)
        try check(rules.stance == "建仓观察", "零持仓不阻断规则分析")
        try check(rules.triggers.contains(where: { $0.contains("建仓条件") }) && rules.triggers.contains(where: { $0.contains("放弃条件") }), "空仓给出入场和放弃条件")
        stock.shares = 100; stock.cost = 1500
        try check(stock.positionContext.status == "holding" && stock.positionContext.researchMode == "holding_review", "持仓切换管理视角")
        let row: [String: Any] = ["SECURITY_CODE": "300476", "REPORT_DATE": "2026-09-30 00:00:00", "NOTICE_DATE": "2026-10-30 00:00:00", "TOTALOPERATEREVE": 18_460_532_503.25, "PARENTNETPROFIT": 3_383_763_767.52, "TOTALOPERATEREVETZ": 30.76538658107, "NETCASH_OPERATE_PK": 3_520_617_335.5, "ROEJQ": 11.88, "XSMLL": NSNull()]
        let reports = try MarketData.parseFinancials(["result": ["data": [row]]], symbol: "sz300476", now: parseChina("2026-12-02 10:00:00")!)
        try check(reports[0].revenue == 18_460_532_503.25, "财务金额保留人民币元")
        try check(reports[0].grossMargin == nil, "缺失财务字段不是0")
        try check(reports[0].publishedAt == "2026-10-30", "财务披露时间保留")
        var future = row; future["NOTICE_DATE"] = "2027-01-01 00:00:00"
        try rejects({ _ = try MarketData.parseFinancials(["result": ["data": [future]]], symbol: "sz300476", now: parseChina("2026-12-02 10:00:00")!) }, "未披露财报不能进入分析")
        try rejects({ _ = try MarketData.parseFinancials(["result": ["data": [row]]], symbol: "sh600519") }, "拒绝其他股票财务数据")
        let classic = [44.34,44.09,44.15,43.61,44.33,44.83,45.10,45.42,45.84,46.08,45.89,46.03,45.61,46.28,46.28]
        func candles(_ closes: [Double]) -> [Candle] { closes.enumerated().map { i, value in Candle(date: chinaDate(parseChina("2026-08-01", "yyyy-MM-dd")!.addingTimeInterval(Double(i) * 86400), "yyyy-MM-dd"), open: value, close: value, high: value + 1, low: value - 1, volume: 1000) } }
        let rsi = TechnicalAnalysis.calculate(candles(classic))!
        try check(abs((rsi.rsi14 ?? 0) - 70.4641350211) < 0.00001, "Wilder RSI14已知算例")
        try check(rsi.ma20 == nil && rsi.macd == nil, "样本不足不编造MA20或MACD")
        let sequence = TechnicalAnalysis.calculate(candles(Array(1...60).map(Double.init)))!
        try check(sequence.ma5 == 58 && sequence.ma20 == 50.5 && sequence.ma60 == 30.5, "均线计算")
        try check(sequence.support20 == 39 && sequence.resistance20 == 60, "20日高低点排除最新一根")
        try check(sequence.rsi14 == 100, "连续上涨RSI边界")
        try check(abs((sequence.macd ?? 0) - 7) < 0.000001 && abs(sequence.histogram ?? 1) < 0.000001, "线性序列MACD已知稳态")
        try check(TechnicalAnalysis.calculate([]) == nil, "空日线不生成指标")
        let coverage = ResearchCoverage.evaluate(StockDetail(symbol: "sz300476"))
        try check(coverage.count == 5 && Set(coverage.map(\.id)).count == 5, "五维覆盖互不遗漏")
        try check(coverage.allSatisfy { $0.status == "unavailable" }, "无数据不显示五维就绪")
    }
    static func probeResearch() async throws {
        let market = MarketData()
        let quotes = try await market.quotes(["sz300476"])
        guard let q = quotes["sz300476"] else { throw AppError("缺少胜宏科技行情") }
        let (detail, _) = await market.detail(Stock(symbol: q.symbol, name: q.name), quote: q)
        print("\(q.name) 行情 \(q.timestamp)；财报 \(detail.financials?.count ?? 0)；日线 \(detail.candles.count)；技术指标日期 \(detail.technicals?.asOf ?? "缺失")")
        for dimension in ResearchCoverage.evaluate(detail) { print("\(dimension.label)：\(dimension.status) · \(dimension.summary)") }
        guard let report = detail.financials?.first else { throw AppError("基本面真实接口验收未通过") }
        print("报告期 \(report.reportDate)；披露 \(report.publishedAt)；营收 \(report.revenue.map(String.init(describing:)) ?? "缺失")")
        print("接口缺失：\(detail.issues.joined(separator: "；"))")
        print("PASS: 基本面真实接入及五维缺失状态处理")
    }
    @MainActor static func credentials() async throws {
        let client = FakeCredentialStorage()
        client.present = true
        client.value = "local-fixture"
        let cache = CredentialCache(store: client)
        for _ in 0..<100 { _ = cache.hasKey; _ = cache.status; _ = cache.persistence }
        try check(client.readCount == 0 && cache.status == .configured, "启动与界面状态只检查配置存在，不读取密钥内容")
        try check(try cache.keyForResearch() == "local-fixture", "首次调用Agent才读取本地密钥")
        for _ in 0..<100 { _ = try cache.keyForResearch() }
        try check(client.readCount == 1, "同次运行复用内存缓存")
        try cache.save("replacement-fixture")
        try check(client.saveCount == 1 && cache.persistence == "local", "配置保存到本地存储")
        try check(try cache.keyForResearch() == "replacement-fixture" && client.readCount == 1, "保存后不重新读取密钥")
        try rejects({ try cache.save("   ") }, "空白密钥不能覆盖原配置")
        cache.invalidate()
        try check(cache.hasKey && cache.status == .configured, "内存失效不会删除持久化配置")
        try cache.remove()
        try check(client.removeCount == 1 && !cache.hasKey, "删除本地配置同步清除内存")
        let empty = CredentialCache(store: FakeCredentialStorage())
        try check(try empty.keyForResearch() == nil && !empty.hasKey, "没有密钥返回未配置状态")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("guanlan-local-credential-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let storage = try Storage(directory: root.appendingPathComponent(appID))
        let store = DatabaseCredentialStore(storage: storage)
        try storage.put("stocks", [Stock(symbol: "sh600519", name: "贵州茅台")])
        try store.save("persistence-fixture")
        let path = storage.directory.appendingPathComponent("guanlan.sqlite")
        let permissions = (try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? NSNumber)?.intValue
        try check(permissions == 0o600, "数据库权限仅当前用户可读写")
        let reopened = try Storage(directory: storage.directory)
        let restarted = CredentialCache(store: DatabaseCredentialStore(storage: reopened))
        try check(restarted.hasKey && (try restarted.keyForResearch()) == "persistence-fixture", "重启后从SQLite恢复本地配置")
        try restarted.save("updated-fixture' ? ")
        try check(try store.read() == "updated-fixture' ?", "参数绑定保存特殊字符密钥")
        try check(storage.get("settings", as: Settings.self) == nil, "模型密钥不混入普通设置")
        try check(storage.get("stocks", as: [Stock].self)?.count == 1, "保存密钥保留已有自选股")
        try restarted.remove()
        try check(!store.exists && (try store.read()) == nil, "删除配置同时移除数据库记录与缓存")
        try check(storage.get("stocks", as: [Stock].self)?.count == 1, "删除密钥不影响自选股")
        try store.save("cleanup-fixture")
        reopened.close()
        try storage.wipe()
        try check(!FileManager.default.fileExists(atPath: path.path), "卸载清理删除含密钥的本地数据库")

    }
}

final class FakeCredentialStorage: CredentialAccess {
    var present = false
    var value: String?
    private(set) var readCount = 0
    private(set) var saveCount = 0
    private(set) var removeCount = 0
    var exists: Bool { present }
    func read() throws -> String? { readCount += 1; return value }
    func save(_ key: String) throws { saveCount += 1; value = key; present = true }
    func remove() throws { removeCount += 1; value = nil; present = false }
}
