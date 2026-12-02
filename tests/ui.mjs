import { chromium } from 'playwright-core';
import { createServer } from 'vite';
import { mkdir } from 'node:fs/promises';
import assert from 'node:assert/strict';

// Test-only bridge fixtures. The production application never ships these data.
const server = await createServer({ server: { host: '127.0.0.1', port: 0 }, logLevel: 'error' });
await server.listen();
const address = server.httpServer.address();
const browser = await chromium.launch({ executablePath: '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome', headless: true, args: ['--disable-background-networking', '--disable-component-update', '--disable-sync', '--no-first-run'] });
const page = await browser.newPage({ viewport: { width: 1380, height: 950 }, deviceScaleFactor: 1 });
const failures = [];
page.on('pageerror', error => failures.push(error.message));
await page.addInitScript(() => {
  const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  const timestamp = new Date(Date.now() + 8 * 3600_000).toISOString().slice(0, 19).replace('T', ' ');
  const settings = { refreshSeconds: 15, moveThreshold: 3, notifications: false, autoAnalyze: false, apiBase: 'https://api.openai.com/v1', model: 'gpt-4.1-mini', menuSymbol: '' };
  const state = { stocks: [], quotes: {}, indexes: [], settings, hasAPIKey: false, alerts: [], analyses: [], marketStatus: '已收盘', lastRefresh: timestamp, refreshing: false, dataDirectory: '/tmp/guanlan-ui-test/local.guanlan.stock', loginEnabled: false, notificationStatus: '尚未授权', version: '0.3.0', keyStatus: 'missing', keyStorage: null };
  const q = { symbol: 'sh600519', name: '贵州茅台', price: 1481.06, previousClose: 1465.5, open: 1464.33, high: 1486.43, low: 1450.10, change: 15.56, changePercent: 1.06, volume: 3856000, turnover: 5679880000, turnoverRate: .31, timestamp, fetchedAt: timestamp, source: '测试行情' };
  ['sh000001', 'sz399001', 'sz399006'].forEach((symbol, i) => { const quote = { ...q, symbol, name: ['上证指数', '深证成指', '创业板指'][i], price: [3653.22, 11001.46, 2469.09][i], changePercent: [-.58, -1.37, -2.88][i] }; state.quotes[symbol] = quote; state.indexes.push(quote); });
  const dimensions = [{id:'fundamentals',label:'基本面',status:'partial',summary:'测试财务指标已取得，缺少同业估值',evidence:['测试报告营收数据'],limitations:['未覆盖完整业务分析'],asOf:date},{id:'capital',label:'资金面',status:'partial',summary:'仅成交与流动性',evidence:[],limitations:['融资背景未接入'],asOf:timestamp},{id:'main_force',label:'主力动向',status:'unavailable',summary:'分钟资金暂不可用',evidence:[],limitations:['不得填成0'],asOf:null},{id:'news',label:'消息面',status:'available',summary:'测试消息已取得',evidence:[],limitations:[],asOf:timestamp},{id:'technicals',label:'技术面',status:'unavailable',summary:'日线暂不可用',evidence:[],limitations:[],asOf:null}];
  const advice = { dimensions, stance: '关注量价分歧', summary: '价格上涨，但资金统计显示净流出。观察后续持续性，并核实消息是否已被价格反映。', evidence: ['测试行情：当日收盘价 1481.06 元，涨幅 1.06%。', '测试资金：累计主力净流出 2.51 亿元。'], triggers: ['价格、量能或重要公告变化后重新评估', '行情过期时撤销判断'], risks: ['主力资金为成交分类估算，不能识别机构持仓'], limitations: ['本机规则未判读新闻语义'], sourceIDs: [] };
  const detail = { symbol: q.symbol, quote: q, seriesDate: date.replaceAll('-', ''), series: [1464.33, 1458.79, 1463.94, 1471.17, 1476.31, 1486.38, 1481.65, 1480.03, 1475.58, 1481.54, 1482.62, 1484.64, 1481.06].map((price, i) => ({ time: String(930 + i * 30).padStart(4, '0'), price, volume: i * 1000 })), candles: [], flows: [{ date, main: -251042000, small: -227370, medium: 251269376, large: -164583136, superLarge: -86458864, mainPercent: -4.42, source: '测试日资金', frequency: 'day' }], intradayFlows: [{ date, timestamp, main: -251042021, small: -227365, medium: 251269385, large: -164583139, superLarge: -86458882, source: '测试分钟资金', frequency: 'minute' }], news: [{ id: 'test-news', title: '贵州茅台：中期利润分配方案公告（界面测试）', summary: '仅用于界面验收', publishedAt: timestamp, source: '测试公告', url: 'https://data.eastmoney.com/notices/detail/600519/AN202611271832113728.html', kind: 'announcement' }, { id: 'test-xss', title: '<img src=x onerror="window.injected=true">', summary: '测试转义', publishedAt: timestamp, source: '测试', url: 'https://finance.eastmoney.com/a/202611303943209485.html', kind: 'news' }], issues: [], updatedAt: timestamp, rules: advice };
  let pendingResearch;
  window.__testJob = (status = 'failed') => {
    const job = { id: 'test-job', symbol: q.symbol, createdAt: timestamp, status, position: structuredClone(state.stocks[0]), model: 'test-model', elapsed: 182, stages: [{id:'verify',label:'核对数据与持仓快照'}, ...dimensions.map(d => ({id:d.id,label:d.label+'分析'})), {id:'synthesis',label:'结合持仓汇总操作条件'}].map((s,i) => ({...s,status:i<3?'completed':i===3?(status==='running'?'running':'failed'):'pending',elapsed:i<3?10:0,sourceIDs:[],...(i>0&&i<3?{result:dimensions[i-1]}:{}),...(i===3&&status==='failed'?{error:'主力动向请求超时，已完成步骤保留'}:{})})) };
    state.researchJobs = [job];
    window.__nativeEvent?.({name:'state',payload:structuredClone(state)});
  };
  window.__testCalls = [];
  window.__testExpireQuote = () => { state.quotes[q.symbol].timestamp = '2020-01-01 10:00:00'; window.__nativeEvent?.({ name: 'state', payload: structuredClone(state) }); };
  window.__testRestoreQuote = () => { state.quotes[q.symbol].timestamp = timestamp; window.__nativeEvent?.({ name: 'state', payload: structuredClone(state) }); };
  window.webkit = { messageHandlers: { guanlan: { postMessage: async ({ id, action, payload }) => {
    window.__testCalls.push({ action, payload });
    let result = state, error;
    if (action === 'addStock') {
      if (payload.code !== '600519') error = '没有查到这只股票';
      else if (state.stocks.length) error = '这只股票已在自选列表中';
      else { state.stocks.push({ symbol: 'sh600519', name: '贵州茅台', cost: 0, shares: 0, horizon: '波段' }); state.quotes[q.symbol] = q; }
    }
    if (action === 'getDetail') result = detail;
    if (action === 'savePosition') { Object.assign(state.stocks[0], payload); state.stocks[0].positionConfirmedAt = payload.positionProvided ? timestamp : undefined; }
    if (action === 'removeStock') state.stocks = [];
    if (action === 'analyze' && payload.mode !== 'agent') { result = { id: 'test-analysis', symbol: q.symbol, name: q.name, createdAt: timestamp, mode: 'rules', model: '本机规则', position: structuredClone(state.stocks[0]), advice, steps: [], sources: [], dataAsOf: timestamp }; state.analyses.unshift(result); }
    if (action === 'analyze' && payload.mode === 'agent') {
      if (!payload.retry) { window.__testJob('running'); pendingResearch = id; return; }
      const job = state.researchJobs[0]; job.status = 'completed'; job.stages.forEach(s => {s.status='completed';delete s.error;});
      window.__nativeEvent?.({name:'researchJob',payload:structuredClone(job)});
      result = {id:'step-analysis',symbol:q.symbol,name:q.name,createdAt:timestamp,mode:'agent',model:'test-model',position:structuredClone(state.stocks[0]),advice,steps:[],sources:[],dataAsOf:timestamp};
      state.analyses.unshift(result);
    }
    if (action === 'cancelResearch') {
      const job = state.researchJobs?.[0];
      if (job) {job.status='cancelled';job.stages.filter(s=>s.status==='running').forEach(s=>{s.status='cancelled';s.error='已取消，完成步骤已保留';});}
      if (pendingResearch) {window.__nativeReply?.({id:pendingResearch,error:'研究已取消，完成步骤已保留'});pendingResearch=undefined;}
      window.__nativeEvent?.({name:'researchJob',payload:structuredClone(job)}); result=true;
    }
    if (action === 'saveSettings') { state.settings = payload.settings; if (payload.apiKey) { state.hasAPIKey = true; state.keyStatus = 'ready'; state.keyStorage = 'local'; } }
    if (action === 'deleteKey') { state.hasAPIKey = false; state.keyStatus = 'missing'; state.keyStorage = null; }
    if (action === 'setLogin') state.loginEnabled = payload.enabled;
    if (action === 'cleanup') throw new Error('UI test must never execute cleanup');
    setTimeout(() => { if (!error) window.__nativeEvent?.({ name: 'state', payload: structuredClone(state) }); window.__nativeReply?.({ id, result: structuredClone(result), error }); }, 50);
  } } } };
});

try {
  await page.goto(`http://127.0.0.1:${address.port}`);
  await page.getByRole('heading', { name: '市场有波澜，决策有依据。' }).waitFor();
  await mkdir('artifacts', { recursive: true });
  await page.screenshot({ path: 'artifacts/01-empty.png', fullPage: true });
  await page.getByRole('button', { name: /^持仓分析/ }).click();
  await page.getByRole('heading', { name: /券商账户连接/ }).waitFor();
  assert.equal(await page.getByRole('button', { name: '绑定券商账户（暂未开放）' }).isDisabled(), true);
  await page.getByRole('button', { name: /^量化交易/ }).click();
  assert.equal(await page.getByRole('button', { name: '交易账户（暂未开放）' }).isDisabled(), true);
  await page.getByRole('button', { name: '市场观察', exact: true }).click();
  await page.getByRole('button', { name: '添加我的自选股' }).click();
  await page.getByPlaceholder('例如 600519').fill('123456');
  await page.getByRole('dialog').getByRole('button', { name: '添加自选', exact: true }).click();
  await page.getByRole('alert').getByText('没有查到这只股票').waitFor();
  await page.getByPlaceholder('例如 600519').fill('600519');
  await page.getByRole('dialog').getByRole('button', { name: '添加自选', exact: true }).click();
  await page.getByRole('row').filter({ hasText: '贵州茅台' }).waitFor();
  await page.getByRole('img', { name: '贵州茅台分时价格图' }).waitFor();
  assert.equal(await page.locator('.news-item img').count(), 0, '新闻标题通过 React 安全转义');
  assert.equal(await page.evaluate(() => window.injected), undefined);
  await page.screenshot({ path: 'artifacts/02-dashboard.png', fullPage: true });
  await page.evaluate(() => window.__testExpireQuote());
  await page.locator('.research-stock').getByText('等待有效数据').waitFor();
  await page.evaluate(() => window.__testRestoreQuote());
  await page.locator('.research-card .position-context').getByText('持仓未录入 · 建仓研究').waitFor();
  await page.getByRole('button', { name: '编辑贵州茅台持仓' }).click();
  await page.getByLabel('持仓数量（股）').fill('0');
  await page.getByRole('button', { name: '保存设置', exact: true }).click();
  await page.locator('.research-card .position-context').getByText('空仓 · 建仓研究').waitFor();
  assert.equal(await page.getByRole('button', { name: '运行规则分析' }).isEnabled(), true);
  await page.getByRole('button', { name: '编辑贵州茅台持仓' }).click();
  await page.getByLabel('持仓成本（元）').fill('1500');
  await page.getByLabel('持仓数量（股）').fill('100');
  await page.getByLabel('风险价（元，可选）').fill('1400');
  await page.getByRole('button', { name: '保存设置', exact: true }).click();
  await page.getByText('100 股 · 成本 1,500.00').waitFor();
  await page.locator('.research-card .position-context').filter({ hasText: '持仓研究' }).waitFor();
  assert.equal(await page.locator('.research-card .dimension-item.unavailable').count(), 2);
  await page.getByRole('button', { name: /^持仓分析/ }).click();
  await page.getByRole('button', { name: '分析持仓', exact: true }).click();
  await page.getByRole('button', { name: '市场观察', exact: true }).click();
  await page.getByRole('button', { name: '运行规则分析' }).click();
  await page.getByRole('status').getByText('本机规则分析已保存；配置模型后可启用研究 Agent').waitFor();
  await page.getByRole('button', { name: '研究工作台', exact: true }).click();
  await page.getByRole('heading', { name: '贵州茅台 · 决策卡' }).waitFor();
  await page.getByRole('heading', { name: '行动与失效条件' }).waitFor();
  assert.equal(await page.locator('.full-advice .position-snapshot-notice').count(), 0, '新研究持仓匹配时不提示过期');
  await page.getByRole('button', {name:'编辑持仓',exact:true}).click();
  await page.getByLabel('持仓数量（股）').fill('200');
  await page.getByRole('button', {name:'保存设置',exact:true}).click();
  await page.locator('.full-advice .position-snapshot-notice').getByText('持仓或关注条件已更新。', {exact:false}).waitFor();

  assert.equal(await page.locator('.full-advice .dimension-item').count(), 5);
  await page.screenshot({ path: 'artifacts/03-research.png', fullPage: true });
  await page.getByRole('button', { name: '复盘记录', exact: true }).click();
  await page.locator('.history-summary').click();
  await page.getByRole('heading', { name: '判断依据' }).waitFor();
  await page.getByRole('button', { name: /偏好设置/ }).click();
  assert.equal(await page.getByRole('button', { name: '手动解锁', exact: true }).count(), 0);
  const apiAddress = page.getByLabel('API 服务地址', {exact:true});
  await apiAddress.fill('https://example.test');
  await page.getByText('当前只填写了域名。', {exact:false}).waitFor();
  await page.locator('.api-request-preview').getByText('https://example.test/chat/completions', {exact:true}).waitFor();
  await apiAddress.fill('https://example.test/custom/api');
  assert.equal(await page.locator('.api-address-warning').count(), 0, '自定义API路径不强制要求v1');
  await page.locator('.api-request-preview').getByText('https://example.test/custom/api/chat/completions', {exact:true}).waitFor();
  await apiAddress.fill('https://example.test/v1/chat/completions');
  await page.getByText('当前填写了完整接口地址', {exact:false}).waitFor();
  await apiAddress.fill('https://api.openai.com/v1');
  assert.equal(await page.locator('.api-address-warning').count(), 0);
  await page.getByLabel('模型名称').fill('test-model');
  await page.getByLabel('API 密钥').fill('test-only-never-sent');
  await page.getByRole('button', { name: '保存偏好设置' }).click();
  await page.getByText('已配置（不回显）', { exact: true }).waitFor();
  assert.equal(await page.getByLabel('API 密钥', {exact:true}).count(), 0, '配置后不显示密钥输入框或旧密钥');
  await page.getByRole('button', {name:'更换密钥', exact:true}).click();
  assert.equal(await page.getByLabel('API 密钥', {exact:true}).inputValue(), '', '更换时是空输入，不回填原密钥');
  await page.getByRole('button', {name:'保存偏好设置', exact:true}).click();
  await page.getByText('已配置（不回显）', {exact:true}).waitFor();
  await page.screenshot({ path: 'artifacts/04-settings.png', fullPage: true });
  await page.getByRole('button', { name: '研究工作台', exact: true }).click();
  await page.evaluate(() => window.__testJob());
  const progress = page.getByRole('region', {name:'分步研究结果'});
  await progress.getByText('主力动向请求超时，已完成步骤保留', {exact:true}).waitFor();
  assert.equal(await progress.locator('.job-stage.completed').count(),3,'中断时展示已完成的核对和两维结果');
  assert.equal(await progress.locator('.job-stage p').count(),3,'显示两个分步结论和一个错误');
  await page.screenshot({path:'artifacts/06-partial-research.png',fullPage:true});
  await progress.getByRole('button',{name:'继续未完成步骤'}).click();
  await progress.getByText('已完成',{exact:true}).first().waitFor();
  await page.waitForFunction(() => document.querySelectorAll('.job-stage.completed').length===7);
  assert.equal(await page.evaluate(() => window.__testCalls.some(c=>c.action==='analyze'&&c.payload.retry===true)),true,'重试传入断点恢复标记');
  await page.getByRole('button',{name:'开始 Agent 研究',exact:true}).click();
  await progress.getByText('进行中',{exact:true}).first().waitFor();
  await progress.getByRole('button',{name:'取消研究',exact:true}).click();
  await progress.getByText('已取消',{exact:true}).first().waitFor();
  assert.equal(await progress.locator('.job-stage.completed').count(),3,'取消后保留已完成步骤');
  await progress.getByRole('button',{name:'继续未完成步骤'}).waitFor();
  assert.equal(await page.evaluate(() => window.__testCalls.some(c=>c.action==='cancelResearch')),true);
  await page.getByRole('button',{name:/偏好设置/}).click();

  await page.getByRole('button', { name: '清除全部本机数据', exact: true }).click();
  assert.equal(await page.getByRole('button', { name: '清除并退出' }).isDisabled(), true);
  await page.getByLabel('输入“清除全部数据”确认').fill('清除全部数据');
  assert.equal(await page.getByRole('button', { name: '清除并退出' }).isEnabled(), true);
  await page.getByRole('dialog').getByRole('button', { name: '取消', exact: true }).click();
  await page.setViewportSize({ width: 1040, height: 740 });
  await page.getByRole('button', { name: '市场观察', exact: true }).click();
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth), true, '最小窗口宽度无横向溢出');
  await page.screenshot({ path: 'artifacts/05-small-window.png', fullPage: true });
  assert.deepEqual(failures, []);
  assert.equal(await page.evaluate(() => window.__testCalls.some(c => c.action === 'cleanup')), false);
  console.log('PASS: 分步结论、失败续跑、取消保留结果、SQLite密钥隐藏与持仓/账户入口回归');
} finally { await browser.close(); await server.close(); }
