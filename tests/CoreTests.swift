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
    static var hangAt: Int?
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
        let failure = (payload["testFailure"] as? Int).map { URLError(URLError.Code(rawValue: $0)) } ?? Self.failure
        let hang = Self.hangAt == Self.requests.count
        Self.timeouts.append(request.timeoutInterval)
        Self.lock.unlock()
        if hang { return }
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
        var detail = StockDetail(symbol: q.symbol, quote: q)
        let row: [String: Any] = ["SECURITY_CODE": "600519", "REPORT_DATE": "2026-09-30 00:00:00", "NOTICE_DATE": "2026-10-30 00:00:00", "TOTALOPERATEREVE": 1000000, "PARENTNETPROFIT": 100000]
        detail.financials = try MarketData.parseFinancials(["result": ["data": [row]]], symbol: stock.symbol)
        detail.technicals = TechnicalSnapshot(asOf: chinaDate(Date(), "yyyy-MM-dd"), bars: 60)
        detail.flows = [Flow(date: chinaDate(Date(), "yyyy-MM-dd"), main: 100, small: 1, medium: 1, large: 40, superLarge: 60, timestamp: chinaDate())]
        detail.news = [NewsItem(id: "news-1", title: "测试公告", summary: "测试摘要", publishedAt: chinaDate(), source: "测试源", url: "https://data.eastmoney.com/1", kind: "announcement")]
        let advice = Advice(stance: "条件观察", summary: "五维结论存在分歧，按条件评估。", evidence: ["行情快照"], triggers: ["确认后重评", "条件失效则放弃"], risks: ["数据延迟"], limitations: [], sourceIDs: ["news-1"])
        func reply(_ object: Any) throws -> [String: Any] { ["choices": [["message": ["content": String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)]]]] }
        let dimension = try reply(["summary": "基于已披露的带日期数据分析，注意覆盖限制。", "sourceIDs": [String]()] as [String: Any])
        let news = try reply(["summary": "公告只有标题摘要，需核对原文。", "sourceIDs": ["news-1"]] as [String: Any])
        let final = try reply(jsonObject(advice))
        let responses = [dimension, dimension, dimension, news, dimension, final]
        MockProtocol.requests = []; MockProtocol.timeouts = []; MockProtocol.responses = responses
        let store = JobCheckpoint()
        let job = ResearchJob.create(stock: stock, detail: detail, settings: Settings())
        let result = try await agent.resume(job, key: "unit-test-only") { await store.save($0) }
        let completed = await store.load()!
        try check(result.steps.count == 7 && completed.stages.allSatisfy { $0.status == "completed" }, "核对、五维独立分析、汇总共七步")
        try check(MockProtocol.requests.count == 6, "五个独立模型请求及一次持仓汇总")
        try check(MockProtocol.timeouts.allSatisfy { $0 > 170 && $0 <= 180 }, "每步请求上限180秒")
        try check(result.advice.dimensions?.count == 5, "最终完整覆盖五维")
        try check(result.snapshot?.quote?.price == q.price && result.position?.symbol == stock.symbol, "保留数据和持仓快照")
        let firstMessages = MockProtocol.requests.first?["messages"] as? [[String: Any]] ?? []
        let firstInput = firstMessages.last?["content"] as? String ?? ""
        try check(firstInput.contains("reports") && !firstInput.contains("dailyFlows"), "基本面步骤只接收相关精简证据")
        let finalMessages = MockProtocol.requests.last?["messages"] as? [[String: Any]] ?? []
        let finalInput = try JSONSerialization.jsonObject(with: Data((finalMessages.last?["content"] as? String ?? "{}").utf8)) as? [String: Any] ?? [:]
        try check((finalInput["dimensions"] as? [Any])?.count == 5 && finalInput["reports"] == nil, "持仓汇总使用五维结论而不重复全部原始数据")
        let pos = (finalInput["position"] as? [String: Any])?["positionContext"] as? [String: Any]
        try check(pos?["status"] as? String == "unspecified" && pos?["shares"] == nil, "未知持仓不伪造0股")
        try check(result.advice.limitations.contains { $0.contains("研究开始时") }, "长任务标记历史快照与复核要求")
        try check(result.advice.dimensions?.first?.status == "partial", "模型解释不覆盖可信可用状态")
        MockProtocol.requests = []; MockProtocol.responses = [dimension, dimension, ["testFailure": URLError.timedOut.rawValue]]
        do { _ = try await agent.resume(job, key: "unit-test-only") { await store.save($0) }; throw AppError("应超时") } catch { try check(error.localizedDescription.contains("主力动向") && error.localizedDescription.contains("超时"), "超时标明失败维度") }
        let failed = await store.load()!
        try check(failed.status == "failed" && failed.stages.filter { $0.status == "completed" }.count == 3, "中途超时保留核对及前两维结论")
        try check(failed.stages[3].status == "failed" && failed.stages[1].result != nil, "失败步骤与完成结论分别存储")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("research-checkpoint-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Storage(directory: root)
        try db.put("researchJobs", [job.symbol: failed])
        let restored = db.get("researchJobs", as: [String: ResearchJob].self)![job.symbol]!
        try check(restored.stages[1].result?.summary == failed.stages[1].result?.summary, "SQLite恢复中断结果")
        let encoded = String(decoding: try JSONEncoder().encode(restored), as: UTF8.self)
        try check(!encoded.contains("unit-test-only"), "持久化快照不含密钥")
        MockProtocol.responses = [dimension, news, dimension, final]
        _ = try await agent.resume(restored, key: "unit-test-only") { await store.save($0) }
        try check(MockProtocol.requests.count == 7, "重试只调用失败维度及后三步，不重复已完成维度")
        var interrupted = failed; interrupted.status = "running"; interrupted.stages[3].status = "running"; interrupted.interrupt()
        try check(interrupted.status == "interrupted" && interrupted.stages[3].status == "failed" && interrupted.stages[1].result != nil, "重启标记中断且保留完成结果")
        var exhausted = failed; exhausted.elapsed = 900
        MockProtocol.requests = []; MockProtocol.responses = []
        do { _ = try await agent.resume(exhausted, key: "unit-test-only") { await store.save($0) }; throw AppError("应拒绝超预算") } catch { try check(error.localizedDescription.contains("15分钟"), "累计15分钟预算包含此前失败步骤") }
        try check(MockProtocol.requests.isEmpty, "超预算不再产生模型请求")
        var nearDeadline = failed; nearDeadline.elapsed = 899.95
        MockProtocol.requests = []; MockProtocol.responses = [dimension]; MockProtocol.hangAt = 1
        do { _ = try await agent.resume(nearDeadline, key: "unit-test-only") { await store.save($0) }; throw AppError("应触发剩余预算") } catch { try check(error.localizedDescription.contains("超时"), "实际请求受剩余整次预算限制") }
        try check(MockProtocol.timeouts.last.map { $0 < 0.1 } == true, "整次剩余时间小于180秒时缩短当前请求")
        MockProtocol.hangAt = nil
        let timer = Date()
        do { let _: Int = try await researchDeadline(seconds: 0.03) { try await Task.sleep(nanoseconds: 60_000_000_000); return 1 }; throw AppError("应触发硬超时") } catch { try check(error.localizedDescription.contains("超时") && Date().timeIntervalSince(timer) < 1, "截止计时实际取消等待任务") }
        MockProtocol.requests = []; MockProtocol.responses = [dimension]; MockProtocol.hangAt = 1
        let cancelStore = JobCheckpoint()
        let task = Task { try await agent.resume(job, key: "unit-test-only") { await cancelStore.save($0) } }
        for _ in 0..<100 {
            if await cancelStore.load()?.stages[1].status == "running" { break }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        task.cancel()
        do { _ = try await task.value; throw AppError("应取消") } catch { try check(error.localizedDescription.contains("取消"), "取消传递至网络任务") }
        let cancelled = await cancelStore.load()!
        try check(cancelled.status == "cancelled" && cancelled.advice == nil && cancelled.stages[0].status == "completed", "取消保留完成步骤但不生成建议")
        MockProtocol.hangAt = nil
        var flat = stock; flat.positionConfirmedAt = chinaDate()
        MockProtocol.responses = responses
        let flatResult = try await agent.run(stock: flat, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }
        try check(flatResult.position?.positionContext.status == "flat", "确认0股仍可完成建仓研究")
        var held = stock; held.shares = 100; held.cost = 1500
        MockProtocol.responses = responses
        let heldResult = try await agent.run(stock: held, detail: detail, settings: Settings(), key: "unit-test-only") { _ in }
        try check(heldResult.position?.positionContext.status == "holding", "正持仓完成持仓研究")
        var missing = detail; missing.financials = nil
        MockProtocol.requests = []; MockProtocol.responses = Array(responses.dropFirst())
        let missingResult = try await agent.run(stock: stock, detail: missing, settings: Settings(), key: "unit-test-only") { _ in }
        try check(MockProtocol.requests.count == 5 && missingResult.advice.dimensions?.first?.status == "unavailable", "完全缺失的维度记录限制并跳过无意义模型调用")
        MockProtocol.responses = [try reply(["summary": "虚构引用", "sourceIDs": ["invented"]] as [String: Any])]
        do { _ = try await agent.resume(job, key: "unit-test-only") { await store.save($0) }; throw AppError("应拒绝引用") } catch { try check(error.localizedDescription.contains("未检索到"), "维度拒绝虚构引用") }
        var bad = advice; bad.sourceIDs = ["invented"]
        MockProtocol.responses = Array(responses.dropLast()) + [try reply(jsonObject(bad))]
        do { _ = try await agent.resume(job, key: "unit-test-only") { await store.save($0) }; throw AppError("应拒绝引用") } catch { try check(error.localizedDescription.contains("未检索到"), "汇总拒绝虚构引用") }
        let failedSynthesis = await store.load()!
        try check(failedSynthesis.stages.filter { $0.status == "completed" }.count == 6, "汇总失败保留全部五维结果")
        MockProtocol.status = 404; MockProtocol.responses = [[:]]
        do { _ = try await agent.resume(job, key: "unit-test-only") { await store.save($0) }; throw AppError("应404") } catch { try check(error.localizedDescription.contains("404") && error.localizedDescription.contains("/v1"), "保留API基础路径提示") }
        MockProtocol.status = 200
        try check(try ResearchAgent.endpoint("https://example.test/custom").path == "/custom/chat/completions", "不改写自定义路径")
        var stale = detail; stale.quote?.timestamp = "2020-01-01 10:00:00"
        do { _ = try await agent.run(stock: stock, detail: stale, settings: Settings(), key: "unit-test-only") { _ in }; throw AppError("应拒绝旧行情") } catch { try check(error.localizedDescription.contains("过期"), "新任务拒绝过期初始报价") }
        var historical = failedSynthesis; historical.snapshot?.quote?.timestamp = "2020-01-01 10:00:00"
        MockProtocol.responses = [final]
        let dated = try await agent.resume(historical, key: "unit-test-only") { _ in }
        try check(dated.advice.limitations.contains { $0.contains("暂停直接操作判断") }, "续跑旧快照不丢弃五维但明确暂停当前操作判断")
        let legacySettings = try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(Settings()))
        try check(legacySettings.model == Settings().model, "既有设置无需迁移即可解码")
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

actor JobCheckpoint {
    private var value: ResearchJob?
    func save(_ job: ResearchJob) { value = job }
    func load() -> ResearchJob? { value }
}
