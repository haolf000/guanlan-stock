export interface Stock { symbol: string; name: string; cost: number; shares: number; horizon: string; stopLoss?: number; target?: number; positionConfirmedAt?: string }
export interface Quote { symbol: string; name: string; price: number; previousClose: number; open: number; high: number; low: number; change: number; changePercent: number; volume: number; turnover: number; turnoverRate?: number; marketCap?: number; timestamp: string; fetchedAt: string; source: string }
export interface Flow { date: string; main: number; small: number; medium: number; large: number; superLarge: number; mainPercent?: number; source: string; timestamp?: string; frequency: string }
export interface ChartPoint { time: string; price: number; volume: number }
export interface Candle { date: string; open: number; close: number; high: number; low: number; volume: number }
export interface NewsItem { id: string; title: string; summary: string; publishedAt: string; source: string; url: string; kind: string }
export interface ResearchDimension { id: string; label: string; status: 'available' | 'partial' | 'unavailable' | 'stale'; summary: string; evidence: string[]; limitations: string[]; asOf?: string }
export interface FinancialReport { reportDate: string; publishedAt: string; periodName: string; revenue?: number; revenueYoY?: number; netProfit?: number; netProfitYoY?: number; deductedProfit?: number; operatingCashFlow?: number; roe?: number; grossMargin?: number; netMargin?: number; debtRatio?: number; eps?: number; source: string; url: string }
export interface TechnicalSnapshot { asOf: string; bars: number; ma5?: number; ma10?: number; ma20?: number; ma60?: number; rsi14?: number; macd?: number; signal?: number; histogram?: number; support20?: number; resistance20?: number; priorAverageVolume20?: number; latestVolume?: number; note: string }
export interface Advice { stance: string; summary: string; evidence: string[]; triggers: string[]; risks: string[]; limitations: string[]; sourceIDs: string[]; dimensions?: ResearchDimension[] }
export interface Detail { symbol: string; quote?: Quote; series: ChartPoint[]; seriesDate: string; candles: Candle[]; flows: Flow[]; intradayFlows: Flow[]; news: NewsItem[]; issues: string[]; updatedAt: string; rules?: Advice; financials?: FinancialReport[]; technicals?: TechnicalSnapshot }
export interface AgentStep { tool: string; label: string; at: string; status: string }
export interface Analysis { id: string; symbol: string; name: string; createdAt: string; mode: string; model: string; advice: Advice; steps: AgentStep[]; sources: NewsItem[]; dataAsOf: string; position?: Stock }
export interface Alert { id: string; symbol: string; title: string; message: string; createdAt: string; kind: string }
export interface Settings { refreshSeconds: number; moveThreshold: number; notifications: boolean; autoAnalyze: boolean; apiBase: string; model: string; menuSymbol: string }
export interface State { researchJobs?: ResearchJob[]; stocks: Stock[]; quotes: Record<string, Quote>; indexes: Quote[]; settings: Settings; hasAPIKey: boolean; alerts: Alert[]; analyses: Analysis[]; marketStatus: string; lastRefresh?: string; refreshing: boolean; error?: string; dataDirectory: string; loginEnabled: boolean; notificationStatus: string; version: string; keyStatus?: 'configured' | 'ready' | 'missing' | 'unavailable'; keyStorage?: 'local' }

export interface ResearchStage { id: string; label: string; status: string; startedAt?: string; elapsed: number; error?: string; result?: ResearchDimension; sourceIDs: string[] }
export interface ResearchJob { id: string; symbol: string; createdAt: string; status: string; position: Stock; model: string; elapsed: number; stages: ResearchStage[] }
