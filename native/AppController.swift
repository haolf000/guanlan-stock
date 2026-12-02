import Cocoa
import WebKit
import UserNotifications
import ServiceManagement

@MainActor
final class AppController: NSObject, WKScriptMessageHandler, WKNavigationDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    var window: NSWindow!
    var web: WKWebView!
    var statusItem: NSStatusItem!
    let storage: Storage
    var market = MarketData()
    var agent = ResearchAgent()
    let credentials: CredentialCache
    var stocks: [Stock]
    var settings: Settings
    var quotes: [String: Quote] = [:]
    var details: [String: StockDetail] = [:]
    var alerts: [AlertRecord]
    var analyses: [AnalysisRecord]
    var refreshing = false
    var lastRefresh: String?
    var lastRefreshDate: Date = .distantPast
    var lastDetailCheck: Date = .distantPast
    var providerStatus = ""
    var lastProviderCheck: Date = .distantPast
    var providerRefreshing = false
    var error: String?
    var timer: Timer?
    var generation = 0
    var wiping = false
    var notificationStatus = "未启用"
    var analysisBusy = Set<String>()
    var researchTasks: [String: Task<AnalysisRecord, Error>] = [:]
    var researchJobs: [String: ResearchJob] = [:]
    var detailsRefreshing = false
    var detailTasks: [String: Task<StockDetail, Error>] = [:]
    var alertKeys: Set<String>
    var modelRequests: [String]
    var previousQuotes: [String: Quote] = [:]

    override init() {
        do { storage = try Storage() } catch { fatalError("本机数据库初始化失败：\(error.localizedDescription)") }
        credentials = CredentialCache(store: DatabaseCredentialStore(storage: storage))
        stocks = storage.get("stocks", as: [Stock].self) ?? []
        settings = storage.get("settings", as: Settings.self) ?? Settings()
        alerts = storage.history("alert", as: AlertRecord.self)
        analyses = storage.history("analysis", as: AnalysisRecord.self)
        alertKeys = Set(storage.get("alertKeys", as: [String].self) ?? [])
        modelRequests = storage.get("modelRequests", as: [String].self) ?? []
        super.init()
        researchJobs = storage.get("researchJobs", as: [String: ResearchJob].self) ?? [:]
        for symbol in Array(researchJobs.keys) { researchJobs[symbol]?.interrupt() }
        try? storage.put("researchJobs", researchJobs)
    }
    func launch() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(self, name: "guanlan")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 900), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "观澜 · A股研究助手"; window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(calibratedRed: 0.955, green: 0.961, blue: 0.958, alpha: 1)
        window.minSize = NSSize(width: 1040, height: 720)
        window.contentView = web; window.delegate = self; window.isReleasedWhenClosed = false; window.isRestorable = false; window.center()
        guard let resources = Bundle.main.resourceURL else { return }
        let root = resources.appendingPathComponent("Web", isDirectory: true)
        web.loadFileURL(root.appendingPathComponent("index.html"), allowingReadAccessTo: root)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "◉ 观澜"
        let menu = NSMenu()
        let open = NSMenuItem(title: "打开观澜", action: #selector(showWindow), keyEquivalent: ""); open.target = self; menu.addItem(open)
        let refreshItem = NSMenuItem(title: "刷新行情", action: #selector(refreshFromMenu), keyEquivalent: ""); refreshItem.target = self; menu.addItem(refreshItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出观澜", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        UNUserNotificationCenter.current().delegate = self
        updateNotificationStatus()
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        timer = Timer.scheduledTimer(timeInterval: 1, target: self, selector: #selector(timerFired), userInfo: nil, repeats: true)
        showWindow()
        Task { await refresh(force: true) }
    }
    @objc func showWindow() { window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true) }
    @objc func refreshFromMenu() { Task { await refresh(force: true) } }
    @objc func timerFired() { Task { await tick() } }
    @objc func woke() {
        providerStatus = ""; lastProviderCheck = .distantPast; lastRefreshDate = .distantPast; lastDetailCheck = .distantPast
        details.removeAll(); error = "电脑已唤醒，正在核对最新行情"; broadcast()
        Task { await refresh(force: true) }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { sender.orderOut(nil); return false }
    var isTrading: Bool {
        if Date().timeIntervalSince(lastProviderCheck) < 300, providerStatus.contains("交易中") { return scheduledTrading() }
        if Date().timeIntervalSince(lastProviderCheck) < 300, providerStatus.contains("休") || providerStatus.contains("收盘") || providerStatus.contains("未开盘") { return false }
        return scheduledTrading()
    }
    var loginEnabled: Bool { if #available(macOS 13.0, *) { return SMAppService.mainApp.status == .enabled }; return false }
    func state() -> AppState {
        let indexes = ["sh000001", "sz399001", "sz399006"].compactMap { quotes[$0] }
        let status = Date().timeIntervalSince(lastProviderCheck) < 300 ? marketLabel(provider: providerStatus) : marketLabel()
        let summaries = analyses.map { record -> AnalysisRecord in var summary = record; summary.snapshot = nil; return summary }
        return AppState(stocks: stocks, quotes: quotes, indexes: indexes, settings: settings, hasAPIKey: credentials.hasKey, alerts: alerts, analyses: summaries, marketStatus: status, lastRefresh: lastRefresh, refreshing: refreshing, error: error, dataDirectory: storage.directory.path, loginEnabled: loginEnabled, notificationStatus: notificationStatus, keyStatus: credentials.status.rawValue, keyStorage: credentials.persistence, researchJobs: researchJobs.values.map(\.summary))
    }
    func emit(_ name: String, _ payload: Any) {
        guard !wiping, let data = try? JSONSerialization.data(withJSONObject: ["name": name, "payload": payload], options: [.fragmentsAllowed]), let string = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.__nativeEvent && window.__nativeEvent(\(string))", completionHandler: nil)
    }
    func broadcast() { emit("state", jsonObject(state())); updateMenu() }
    func updateMenu() {
        let symbol = settings.menuSymbol.isEmpty ? stocks.first?.symbol ?? "" : settings.menuSymbol
        if let quote = quotes[symbol] {
            let stale = quote.isFresh(trading: isTrading) ? "" : " · 旧"
            statusItem?.button?.title = String(format: "%@ %+.2f%%", String(quote.name.prefix(3)), quote.changePercent) + stale
        } else { statusItem?.button?.title = "◉ 观澜" }
    }
    func tick() async {
        guard !wiping else { return }
        let interval = scheduledTrading() ? Double(settings.refreshSeconds) : 300
        if Date().timeIntervalSince(lastRefreshDate) >= interval { await refresh(force: false) }
    }
    func refresh(force: Bool) async {
        guard !wiping, !refreshing else { return }
        if !force, Date().timeIntervalSince(lastRefreshDate) < (scheduledTrading() ? Double(settings.refreshSeconds) : 300) { return }
        let epoch = generation
        refreshing = true; broadcast()
        defer { if epoch == generation && !wiping { refreshing = false; broadcast() } }
        do {
            let symbols = ["sh000001", "sz399001", "sz399006"] + stocks.map(\.symbol)
            let result = try await market.quotes(symbols)
            guard epoch == generation && !wiping else { return }
            previousQuotes = quotes
            quotes.merge(result) { _, new in new }
            lastRefresh = chinaDate(); lastRefreshDate = Date(); error = nil
            let missing = stocks.filter { result[$0.symbol] == nil }
            if !missing.isEmpty { error = "部分股票未返回新行情：" + missing.map(\.name).joined(separator: "、") + "；已保留原时间并暂停过期数据判断" }
            if !providerRefreshing, Date().timeIntervalSince(lastProviderCheck) > (scheduledTrading() ? 45 : 240) {
                providerRefreshing = true
                Task {
                    defer { self.providerRefreshing = false }
                    if let value = try? await market.minute("sh000001"), epoch == generation, !wiping {
                        providerStatus = value.2; lastProviderCheck = Date(); broadcast()
                    }
                }
            }
            guard epoch == generation && !wiping else { return }
            for stock in stocks { if let quote = result[stock.symbol] { checkPriceAlerts(stock: stock, quote: quote, old: previousQuotes[stock.symbol]) } }
            let checkDetails = Date().timeIntervalSince(lastDetailCheck) >= (isTrading ? 180 : 900)
            if checkDetails && !detailsRefreshing {
                lastDetailCheck = Date()
                detailsRefreshing = true
                Task {
                    defer { self.detailsRefreshing = false }
                    // Secondary sources never block the independent quote refresh loop.
                    for stock in stocks {
                        guard epoch == generation, !wiping else { break }
                        _ = try? await loadDetail(stock.symbol, force: true)
                    }
                }
            }
        } catch {
            guard epoch == generation, !wiping else { return }
            self.error = "行情更新失败：\(error.localizedDescription)。当前显示上次数据，过期后暂停判断。"
            lastRefreshDate = Date()
        }
    }
    func loadDetail(_ symbol: String, force: Bool = false) async throws -> StockDetail {
        guard !wiping, let stock = stocks.first(where: { $0.symbol == symbol }) else { throw AppError("请先添加这只股票") }
        if let task = detailTasks[symbol] { return try await task.value }
        if !force, var detail = details[symbol], let time = parseChina(detail.updatedAt), Date().timeIntervalSince(time) < 120 {
            detail.quote = quotes[symbol]; detail.rules = RuleEngine.analyze(stock: stock, detail: detail)
            return detail
        }
        let epoch = generation
        let snapshot = quotes[symbol]
        let task = Task<StockDetail, Error> { [self] in
            let result = await market.detail(stock, quote: snapshot)
            guard epoch == generation, !wiping, stocks.contains(where: { $0.symbol == symbol }) else { throw AppError("数据请求已取消") }
            var detail = result.0; detail.quote = quotes[symbol]
            guard let currentStock = stocks.first(where: { $0.symbol == symbol }) else { throw AppError("股票已从自选中移除") }
            detail.rules = RuleEngine.analyze(stock: currentStock, detail: detail)
            let previousDetail = details[symbol]
            details[symbol] = detail
            checkNewsAndFlowAlerts(stock: stock, old: previousDetail, new: detail)
            if !result.1.isEmpty { providerStatus = result.1; lastProviderCheck = Date() }
            emit("detail", jsonObject(detail)); return detail
        }
        detailTasks[symbol] = task
        defer { detailTasks[symbol] = nil }
        return try await task.value
    }
    func addStock(_ input: String) async throws {
        let symbol = try normalizeSymbol(input)
        guard !stocks.contains(where: { $0.symbol == symbol }) else { throw AppError("这只股票已在自选列表中") }
        guard stocks.count < 30 else { throw AppError("第一版最多支持 30 只自选股") }
        let epoch = generation
        let fetched = try await market.quotes([symbol])
        guard epoch == generation, !wiping else { throw AppError("操作已取消") }
        guard !stocks.contains(where: { $0.symbol == symbol }), stocks.count < 30 else { throw AppError("股票已添加或自选数量达到上限") }
        guard let quote = fetched[symbol] else { throw AppError("没有查到这只股票") }
        var next = stocks; next.append(Stock(symbol: symbol, name: quote.name))
        try storage.put("stocks", next); stocks = next; quotes[symbol] = quote
        broadcast()
        Task { _ = try? await loadDetail(symbol, force: true) }
    }
    func addAlert(stock: Stock, key: String, title: String, message: String, kind: String) {
        let datedKey = chinaDate(Date(), "yyyy-MM-dd") + ":" + stock.symbol + ":" + key
        guard !wiping, !alertKeys.contains(datedKey) else { return }
        let record = AlertRecord(symbol: stock.symbol, title: title, message: message, kind: kind)
        do {
            try storage.append(record, kind: "alert", id: record.id)
            alertKeys.insert(datedKey)
            alertKeys = Set(alertKeys.filter { $0.hasPrefix(chinaDate(Date(), "yyyy-MM-dd")) })
            try storage.put("alertKeys", Array(alertKeys))
            alerts.insert(record, at: 0); alerts = Array(alerts.prefix(100))
            if settings.notifications {
                let content = UNMutableNotificationContent(); content.title = stock.name + " · " + title; content.body = message; content.sound = .default
                UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: record.id, content: content, trigger: nil))
            }
            broadcast()
            if settings.autoAnalyze, isTrading, credentials.hasKey, !analysisBusy.contains(stock.symbol) {
                Task { do { _ = try await self.analyze(stock.symbol, automatic: true) } catch { self.emit("toast", ["message": "自动分析未完成：\(error.localizedDescription)", "kind": "error"]) } }
            }
        } catch { self.error = "提醒记录保存失败：\(error.localizedDescription)" }
    }
    func checkPriceAlerts(stock: Stock, quote: Quote, old: Quote?) {
        guard isTrading, quote.isFresh(trading: true) else { return }
        // The first snapshot establishes a baseline; threshold notifications fire on crossings.
        if let old, old.isFresh(trading: true) {
            if abs(quote.changePercent) >= settings.moveThreshold, abs(old.changePercent) < settings.moveThreshold {
                addAlert(stock: stock, key: quote.changePercent >= 0 ? "move-up" : "move-down", title: "涨跌幅达到关注阈值", message: String(format: "当前 %+.2f%%，价格 %.2f 元。行情 %@", quote.changePercent, quote.price, quote.timestamp), kind: "price")
            }
            if let stop = stock.stopLoss, stock.shares > 0, quote.price <= stop, old.price > stop {
                addAlert(stock: stock, key: "stop", title: "触及自定义风险价", message: String(format: "当前 %.2f 元，风险价 %.2f 元。请检查持仓。", quote.price, stop), kind: "risk")
            }
            if let target = stock.target, quote.price >= target, old.price < target {
                addAlert(stock: stock, key: "target", title: "达到自定义关注价", message: String(format: "当前 %.2f 元，关注价 %.2f 元。", quote.price, target), kind: "price")
            }
        }
    }
    func checkNewsAndFlowAlerts(stock: Stock, old: StockDetail?, new: StockDetail) {
        guard let old else { return }
        let existing = Set(old.news.map(\.id))
        for item in new.news where !existing.contains(item.id) && item.publishedAt.hasPrefix(chinaDate(Date(), "yyyy-MM-dd")) {
            addAlert(stock: stock, key: item.id, title: item.kind == "announcement" ? "新公司公告" : "新财经消息", message: item.title, kind: "news")
        }
        if let current = new.intradayFlows.last ?? new.flows.last, let previous = old.intradayFlows.last ?? old.flows.last, current.date == chinaDate(Date(), "yyyy-MM-dd"), previous.date == current.date, current.main * previous.main < 0 {
            addAlert(stock: stock, key: "flow-sign", title: "当日资金净流向变化", message: String(format: "累计资金统计转为%@ %.2f 万元；%@。", current.main >= 0 ? "净流入" : "净流出", abs(current.main) / 10000, current.timestamp ?? current.date), kind: "flow")
        }
    }
    func analyze(_ symbol: String, automatic: Bool = false, useRules: Bool = false, retry: Bool = false) async throws -> AnalysisRecord {
        guard !wiping, !analysisBusy.contains(symbol) else { throw AppError("这只股票正在研究中，请稍候") }
        analysisBusy.insert(symbol)
        let task = Task { try await self.performAnalysis(symbol, automatic: automatic, useRules: useRules, retry: retry) }
        researchTasks[symbol] = task
        defer { researchTasks[symbol] = nil; analysisBusy.remove(symbol) }
        return try await task.value
    }
    func saveResearchJob(_ job: ResearchJob, epoch: Int) throws {
        guard epoch == generation, !wiping, stocks.contains(where: { $0.symbol == job.symbol }) else { throw AppError("研究已取消") }
        if Task.isCancelled && ["running", "completed"].contains(job.status) { throw CancellationError() }
        var next = researchJobs; next[job.symbol] = job
        try storage.put("researchJobs", next); researchJobs = next
        emit("researchJob", jsonObject(job.summary))
    }
    func performAnalysis(_ symbol: String, automatic: Bool, useRules: Bool, retry: Bool) async throws -> AnalysisRecord {
        guard let initialStock = stocks.first(where: { $0.symbol == symbol }) else { throw AppError("请先添加股票") }
        let modelKey = useRules ? nil : try credentials.keyForResearch()
        if !useRules && modelKey == nil { throw AppError("请先在偏好设置配置模型 API 密钥；也可选择本机规则分析") }
        let epoch = generation, started = Date()
        emit("research", ["symbol": symbol, "status": "running", "step": retry ? "正在恢复未完成步骤" : "正在刷新证据"])
        defer { if epoch == generation, !wiping { emit("research", ["symbol": symbol, "status": "idle"]) } }
        let record: AnalysisRecord
        if let key = modelKey {
            var job: ResearchJob
            if retry {
                guard let saved = researchJobs[symbol], ["failed", "cancelled", "interrupted"].contains(saved.status) else { throw AppError("没有可重试的研究，请开始新研究") }
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                guard try encoder.encode(initialStock) == encoder.encode(saved.position), saved.model == settings.model, saved.apiBase == settings.apiBase else { throw AppError("持仓或模型配置已变化，请开始新研究，避免混用不同输入") }
                guard saved.createdAt.hasPrefix(chinaDate(Date(), "yyyy-MM-dd")), saved.elapsed < ResearchAgent.totalTimeout else { throw AppError("原快照已跨日或已达到15分钟上限，请开始新研究") }
                job = saved
            } else {
                await refreshQuotesOnly()
                let detail = try await researchDeadline(seconds: min(180, ResearchAgent.totalTimeout - Date().timeIntervalSince(started))) { try await self.loadDetail(symbol, force: true) }
                try Task.checkCancellation()
                guard epoch == generation, !wiping, let currentStock = stocks.first(where: { $0.symbol == symbol }) else { throw AppError("分析已取消") }
                job = ResearchJob.create(stock: currentStock, detail: detail, settings: settings)
                job.elapsed = Date().timeIntervalSince(started)
            }
            modelRequests = modelRequests.filter { parseChina($0).map { Date().timeIntervalSince($0) < 3600 } ?? false }
            guard modelRequests.count < (automatic ? 6 : 12) else { throw AppError("已达到每小时研究次数上限，稍后再试") }
            if automatic, let recent = analyses.first(where: { $0.symbol == symbol && $0.mode == "agent" }), let time = parseChina(recent.createdAt), Date().timeIntervalSince(time) < 600 { throw AppError("距上次分析不足10分钟，已合并触发") }
            modelRequests.append(chinaDate()); try storage.put("modelRequests", modelRequests)
            record = try await agent.resume(job, key: key) { [weak self] progress in
                guard let self else { throw CancellationError() }
                try self.saveResearchJob(progress, epoch: epoch)
            }
        } else {
            await refreshQuotesOnly()
            let detail = try await loadDetail(symbol, force: true)
            try Task.checkCancellation()
            guard let stock = stocks.first(where: { $0.symbol == symbol }) else { throw AppError("股票已移除") }
            record = AnalysisRecord(symbol: symbol, name: stock.name, mode: "rules", model: "本机规则", advice: RuleEngine.analyze(stock: stock, detail: detail), steps: [], sources: [], dataAsOf: detail.quote?.timestamp ?? "无有效行情", snapshot: detail, position: stock)
        }
        try Task.checkCancellation()
        guard epoch == generation, !wiping, stocks.contains(where: { $0.symbol == symbol }) else { throw AppError("分析已取消") }
        try storage.append(record, kind: "analysis", id: record.id)
        analyses.removeAll { $0.id == record.id }; analyses.insert(record, at: 0); analyses = Array(analyses.prefix(100)); broadcast()
        return record
    }
    func refreshQuotesOnly() async {
        let epoch = generation
        if let result = try? await market.quotes(["sh000001", "sz399001", "sz399006"] + stocks.map(\.symbol)), epoch == generation, !wiping {
            quotes.merge(result) { _, new in new }; lastRefresh = chinaDate(); lastRefreshDate = Date(); broadcast()
        }
    }
    func updateNotificationStatus() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] value in
            Task { @MainActor in self?.notificationStatus = value.authorizationStatus == .authorized ? "已允许" : value.authorizationStatus == .denied ? "系统已拒绝，请在系统设置中开启" : "尚未授权"; self?.broadcast() }
        }
    }
    func saveSettings(_ payload: [String: Any]) async throws {
        guard let data = try? JSONSerialization.data(withJSONObject: payload["settings"] ?? [String: Any]()), var next = try? JSONDecoder().decode(Settings.self, from: data), [5, 10, 15, 30, 60].contains(next.refreshSeconds), next.moveThreshold.isFinite, next.moveThreshold >= 0.5, next.moveThreshold <= 30, !next.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, next.model.count <= 100 else { throw AppError("设置格式无效") }
        _ = try ResearchAgent.endpoint(next.apiBase)
        if let key = payload["apiKey"] as? String, !key.isEmpty { try credentials.save(key) }
        if next.notifications && !settings.notifications {
            let allowed = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            if !allowed { next.notifications = false }
        }
        guard !wiping else { throw AppError("应用正在清理") }
        try storage.put("settings", next); settings = next; updateNotificationStatus(); broadcast()
    }
    func cleanup() async throws {
        guard !wiping else { throw AppError("正在清理") }
        wiping = true; generation += 1; timer?.invalidate(); timer = nil
        detailTasks.values.forEach { $0.cancel() }; detailTasks.removeAll()
        researchTasks.values.forEach { $0.cancel() }; researchTasks.removeAll()
        market.cancelAll(); agent.cancel()
        credentials.invalidate()
        do {
            if #available(macOS 13.0, *), SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval { try await SMAppService.mainApp.unregister() }
            try credentials.remove()
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
            UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            try storage.wipe()
            let fm = FileManager.default
            for root in [fm.urls(for: .cachesDirectory, in: .userDomainMask).first, fm.urls(for: .libraryDirectory, in: .userDomainMask).first?.appendingPathComponent("WebKit"), fm.urls(for: .libraryDirectory, in: .userDomainMask).first?.appendingPathComponent("Saved Application State")] {
                guard let root else { continue }
                let component = root.lastPathComponent == "Saved Application State" ? appID + ".savedState" : appID
                let target = root.appendingPathComponent(component)
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            }
            UserDefaults.standard.removePersistentDomain(forName: appID)
            UserDefaults.standard.synchronize()
            let preferences = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Preferences/\(appID).plist")
            if fm.fileExists(atPath: preferences.path) { try fm.removeItem(at: preferences) }
            // Exit before any in-flight callback can recreate app files.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { NSApp.terminate(nil) }
        } catch {
            // Remain stopped after a partial cleanup; never silently recreate deleted data.
            throw AppError("清理未全部完成：\(error.localizedDescription)。请退出应用，并参考 README 的残留清理说明。")
        }
    }
    nonisolated func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        Task { @MainActor in
            guard message.frameInfo.isMainFrame, message.webView === web, let url = message.frameInfo.request.url, url.isFileURL, let resources = Bundle.main.resourceURL, url.standardizedFileURL.path.hasPrefix(resources.appendingPathComponent("Web").path + "/"), let body = message.body as? [String: Any], let id = body["id"] as? String, id.count < 100, let action = body["action"] as? String else { return }
            do {
                let result = try await handle(action, body["payload"] as? [String: Any] ?? [:])
                reply(id, result: result, error: nil)
            } catch { reply(id, result: NSNull(), error: error.localizedDescription) }
        }
    }
    func reply(_ id: String, result: Any, error: String?) {
        let object: [String: Any] = ["id": id, "result": result, "error": error as Any? ?? NSNull()]
        guard let data = try? JSONSerialization.data(withJSONObject: object), let string = String(data: data, encoding: .utf8) else { return }
        web?.evaluateJavaScript("window.__nativeReply && window.__nativeReply(\(string))", completionHandler: nil)
    }
    func handle(_ action: String, _ payload: [String: Any]) async throws -> Any {
        guard !wiping else { throw AppError("数据清理中，请退出应用") }
        switch action {
        case "getState": return jsonObject(state())
        case "refresh": await refresh(force: true); return jsonObject(state())
        case "addStock": try await addStock(payload["code"] as? String ?? ""); return jsonObject(state())
        case "removeStock":
            let symbol = payload["symbol"] as? String ?? ""
            researchTasks[symbol]?.cancel()
            var nextJobs = researchJobs; nextJobs[symbol] = nil; try storage.put("researchJobs", nextJobs); researchJobs = nextJobs
            let next = stocks.filter { $0.symbol != symbol }; try storage.put("stocks", next); stocks = next; details[symbol] = nil
            broadcast(); return jsonObject(state())
        case "savePosition":
            guard let symbol = payload["symbol"] as? String, let index = stocks.firstIndex(where: { $0.symbol == symbol }), let cost = payload["cost"] as? Double, let shares = payload["shares"] as? Int, let horizon = payload["horizon"] as? String, cost.isFinite, cost >= 0, cost < 1_000_000, shares >= 0, shares <= 100_000_000, (shares == 0 || cost > 0), ["短线", "波段", "中长期"].contains(horizon) else { throw AppError("请填写有效成本、整数股数和持股周期；持仓大于零时成本须大于零") }
            let stop = payload["stopLoss"] as? Double, target = payload["target"] as? Double
            guard [stop, target].compactMap({ $0 }).allSatisfy({ $0.isFinite && $0 > 0 && $0 < 1_000_000 }) else { throw AppError("风险价与关注价必须为有效正数") }
            if let stop, let target, stop >= target { throw AppError("风险价应低于关注价") }
            let provided = payload["positionProvided"] as? Bool ?? true
            guard provided || (shares == 0 && cost == 0) else { throw AppError("请填写持仓数量；确认空仓可填0，未录入请将成本与股数都留空") }
            var next = stocks; next[index].cost = shares > 0 ? cost : 0; next[index].shares = shares; next[index].horizon = horizon; next[index].stopLoss = stop; next[index].target = target
            next[index].positionConfirmedAt = provided ? chinaDate() : nil
            try storage.put("stocks", next); stocks = next
            if var detail = details[symbol] { detail.rules = RuleEngine.analyze(stock: next[index], detail: detail); details[symbol] = detail; emit("detail", jsonObject(detail)) }
            broadcast(); return jsonObject(state())
        case "getDetail": return jsonObject(try await loadDetail(payload["symbol"] as? String ?? "", force: payload["force"] as? Bool ?? false))
        case "analyze": return jsonObject(try await analyze(payload["symbol"] as? String ?? "", useRules: payload["mode"] as? String == "rules", retry: payload["retry"] as? Bool ?? false))
        case "cancelResearch": researchTasks[payload["symbol"] as? String ?? ""]?.cancel(); return true
        case "saveSettings": try await saveSettings(payload); return jsonObject(state())
        case "deleteKey": try credentials.remove(); guard !wiping else { throw AppError("应用正在清理") }; settings.autoAnalyze = false; try storage.put("settings", settings); broadcast(); return jsonObject(state())
        case "setLogin":
            if #available(macOS 13.0, *) { if payload["enabled"] as? Bool == true { try SMAppService.mainApp.register() } else { try await SMAppService.mainApp.unregister() } }
            broadcast(); return jsonObject(state())
        case "openLink":
            guard let value = payload["url"] as? String, let url = URL(string: value), url.scheme == "https", let host = url.host, ["data.eastmoney.com", "finance.eastmoney.com", "www.sse.com.cn", "www.szse.cn", "www.bse.cn", "emweb.securities.eastmoney.com"].contains(host), url.user == nil, url.password == nil else { throw AppError("只能打开已支持的数据来源链接") }
            NSWorkspace.shared.open(url); return true
        case "revealData": NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: storage.directory.path); return true
        case "cleanup":
            guard payload["confirmation"] as? String == "清除全部数据" else { throw AppError("请先输入“清除全部数据”以确认") }
            try await cleanup(); return true
        default: throw AppError("不支持的操作")
        }
    }
    nonisolated func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let url = navigationAction.request.url, url.isFileURL, let resources = Bundle.main.resourceURL, url.standardizedFileURL.path.hasPrefix(resources.appendingPathComponent("Web").path + "/") { decisionHandler(.allow) }
        else { decisionHandler(.cancel) }
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) { completionHandler([.banner, .sound]) }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) { Task { @MainActor in self.showWindow() }; completionHandler() }
}
