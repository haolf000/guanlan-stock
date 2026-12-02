import Foundation

enum ResearchCoverage {
    static let labels = ["fundamentals": "基本面", "capital": "资金面", "main_force": "主力动向", "news": "消息面", "technicals": "技术面"]
    static func evaluate(_ detail: StockDetail, now: Date = Date()) -> [ResearchDimension] {
        let today = chinaDate(now, "yyyy-MM-dd")
        let trading = scheduledTrading(now)
        let quote = detail.quote
        let fresh = quote?.isFresh(at: now, trading: trading) == true
        let report = detail.financials?.first
        var fundamentals = ResearchDimension(id: "fundamentals", label: "基本面", status: report == nil ? "unavailable" : "partial", summary: report == nil ? "财务指标未取得，盈利与财务质量判断受限" : "已取得披露财务指标，仍需结合业务与估值", evidence: [], limitations: ["尚未取得完整业务分析、同业估值及全部财报附注"], asOf: report?.reportDate)
        if let report {
            fundamentals.evidence.append("\(report.periodName)，报告期 \(report.reportDate)，披露 \(report.publishedAt)，来源：\(report.source)。")
            if let revenue = report.revenue { fundamentals.evidence.append(String(format: "营业收入 %.2f 亿元%@。", revenue / 1e8, report.revenueYoY.map { String(format: "，同比 %+.2f%%", $0) } ?? "")) }
            if let profit = report.netProfit { fundamentals.evidence.append(String(format: "归母净利润 %.2f 亿元%@。", profit / 1e8, report.netProfitYoY.map { String(format: "，同比 %+.2f%%", $0) } ?? "")) }
            if let cash = report.operatingCashFlow { fundamentals.evidence.append(String(format: "经营现金流累计 %.2f 亿元。", cash / 1e8)) }
            if let roe = report.roe { fundamentals.evidence.append(String(format: "加权ROE %.2f%%，按披露口径，未自行年化。", roe)) }
            if let date = parseChina(report.reportDate, "yyyy-MM-dd"), now.timeIntervalSince(date) > 200 * 86400 {
                fundamentals.status = "stale"; fundamentals.summary = "最近取得的财务报告期距今较久，需核对是否有更新披露"; fundamentals.limitations.append("报告期超过200天，不能直接代表当前经营质量")
            }

        }
        let flow = detail.intradayFlows.last ?? detail.flows.last
        var main = ResearchDimension(id: "main_force", label: "主力动向", status: flow == nil ? "unavailable" : "stale", summary: flow == nil ? "资金统计未取得，不能判断主力流向" : "资金统计需要核对日期与延迟", evidence: [], limitations: ["主力是成交单分类估算，不是机构真实持仓或席位身份"], asOf: flow?.timestamp ?? flow?.date)
        if let flow {
            main.evidence.append(String(format: "%@，主力累计净流入 %+.2f 万元。", flow.timestamp ?? flow.date, flow.main / 10000))
            let validTime: Bool
            if let timestamp = flow.timestamp, let time = parseChina(timestamp) { validTime = time <= now.addingTimeInterval(60) && (!trading || now.timeIntervalSince(time) <= 300) }
            else { validTime = !trading }
            if flow.date == today && validTime { main.status = "available"; main.summary = "可核对当日累计流向及大单、超大单构成" }
            else if flow.timestamp == nil && flow.date == today { main.status = "partial"; main.summary = "仅取得日统计，无法判断当前分钟资金变化" }
            else { main.limitations.append("资金日期或分钟时间不满足当前判断要求") }
        }
        var capital = ResearchDimension(id: "capital", label: "资金面", status: fresh ? "partial" : "unavailable", summary: fresh ? "可观察成交与流动性，资金环境覆盖仍有限" : "缺少有效成交快照", evidence: [], limitations: ["尚未接入融资融券、行业资金和全市场资金环境，不能据单一净流入推断资金面全面转强"], asOf: quote?.timestamp)
        if let quote, fresh {
            capital.evidence.append(String(format: "%@：成交额 %.2f 亿元，成交量 %.2f 万股。", quote.timestamp, quote.turnover / 1e8, quote.volume / 1e4))
            if let turnover = quote.turnoverRate { capital.evidence.append(String(format: "换手率 %.2f%%。", turnover)) }
        }
        let newsItems = detail.news.filter { parseChina($0.publishedAt).map { $0 <= now.addingTimeInterval(60) } == true }
        let todayItems = newsItems.filter { $0.publishedAt.hasPrefix(today) }
        let news = ResearchDimension(id: "news", label: "消息面", status: newsItems.isEmpty ? "unavailable" : todayItems.isEmpty ? "partial" : "available", summary: newsItems.isEmpty ? "本次检索没有有效消息，不能当作没有消息" : todayItems.isEmpty ? "有历史消息，本次未返回今日消息" : "取得今日消息，需核对原文与事件发生时间", evidence: newsItems.prefix(3).map { "\($0.publishedAt) · \($0.source)：\($0.title)" }, limitations: ["目前只有公告标题、分类和新闻摘要，未读取全部原文"], asOf: newsItems.first?.publishedAt)
        let t = detail.technicals
        let technicalStatus: String
        if let t, let date = parseChina(t.asOf, "yyyy-MM-dd"), now.timeIntervalSince(date) < 10 * 86400 { technicalStatus = t.bars >= 34 ? "available" : "partial" }
        else { technicalStatus = t == nil ? "unavailable" : "stale" }
        var technical = ResearchDimension(id: "technicals", label: "技术面", status: technicalStatus, summary: t == nil ? "日线缺失，不能确认趋势和量价持续性" : "以历史日线计算趋势、动量与支撑压力", evidence: [], limitations: ["指标来自前复权历史日线；盘中量与全天量不可直接比较，指标不保证未来走势"], asOf: t?.asOf)
        if let t {
            if let ma = t.ma20 { technical.evidence.append(String(format: "截至 %@，MA20 %.2f。", t.asOf, ma)) }
            if let rsi = t.rsi14 { technical.evidence.append(String(format: "RSI14 %.2f。", rsi)) }
            if let support = t.support20, let resistance = t.resistance20 { technical.evidence.append(String(format: "前20根日线低高范围 %.2f–%.2f，仅作历史参考。", support, resistance)) }
        }
        return [fundamentals, capital, main, news, technical]
    }
}
