// Fontes externas: Yahoo Finance, brapi (com BRAPI_TOKEN) e Banco Central (CDI).
// A fonte principal é escolhida pelo master; a outra entra sozinha quando a principal falha.
const UA = { 'User-Agent': 'Mozilla/5.0', Accept: 'application/json' }
export const TICKER = /^[A-Z][A-Z0-9]{3}([3-8]|11)$/

// A brapi carimba preços atrasados com um horário adiantado. Medido em 21 e 22/12/2026: o pregão que abriu
// às 10:03 aparece como 10:19. Descontar o atraso mantém a regra de que ninguém compra o passado.
// O desconto é maior que o medido de propósito: a mais só faz a ordem esperar, a menos abriria a brecha.
export const BRAPI_DELAY_MIN = 30

async function getJson(url, headers = UA) {
  const res = await fetch(url, { headers, signal: AbortSignal.timeout(12000) })
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  return res.json()
}

async function yahoo(symbol, query) {
  let err
  for (const h of ['query1', 'query2']) {
    try {
      const j = await getJson(`https://${h}.finance.yahoo.com/v8/finance/chart/${encodeURIComponent(symbol)}?${query}`)
      const r = j?.chart?.result?.[0]
      if (r) return r
      err = new Error('sem dados')
    } catch (e) { err = e }
  }
  throw err
}

// ctx = { token, take }: "take" reserva uma consulta na cota mensal guardada no banco.
async function brapi(symbol, query, { token, take }) {
  if (!token) throw new Error('brapi sem token')
  if (!(await take())) throw new Error('cota da brapi no limite')
  const r = (await getJson(`https://brapi.dev/api/quote/${encodeURIComponent(symbol)}?${query}`, { ...UA, Authorization: `Bearer ${token}` }))?.results?.[0]
  if (!r) throw new Error('sem dados')
  return r
}

const spDate = (epoch) => new Date(epoch * 1000).toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' })

// Converte a resposta de 1 em 1 minuto. Usa a ABERTURA de cada minuto: é um preço
// fixo, que não muda conforme a hora em que o robô roda.
export function parseYahooQuote(ticker, r) {
  const m = r.meta ?? {}
  if (m.regularMarketPrice == null || !m.regularMarketTime) throw new Error('sem preço')
  const opens = r.indicators?.quote?.[0]?.open ?? []
  const ticks = (r.timestamp ?? [])
    .map((t, i) => [t, opens[i]])
    .filter(([t, p]) => p > 0 && t % 60 === 0)
  // Depois do encerramento, o preço final do dia também vale para as últimas ordens.
  const end = m.currentTradingPeriod?.regular?.end
  if (end && m.regularMarketTime >= end) ticks.push([m.regularMarketTime, m.regularMarketPrice])
  return {
    ticker, name: m.longName || m.shortName || '', price: m.regularMarketPrice,
    prev_close: m.chartPreviousClose ?? m.previousClose ?? null, market_time: m.regularMarketTime, ticks
  }
}

export function parseBrapiQuote(ticker, r) {
  const t = Math.floor(new Date(r?.regularMarketTime).getTime() / 1000) - BRAPI_DELAY_MIN * 60
  if (!r?.regularMarketPrice || !t) throw new Error('sem preço')
  return {
    ticker, name: r.longName || r.shortName || '', price: r.regularMarketPrice,
    prev_close: r.regularMarketPreviousClose ?? null, market_time: t, ticks: [[t, r.regularMarketPrice]]
  }
}

// Busca vários ativos: primeiro na fonte principal, depois os que faltaram na outra.
export async function fetchQuotes(tickers, source, ctx) {
  const run = {
    // a brapi grátis aceita uma consulta por vez
    brapi: (list) => inBatches(list, async (t) => parseBrapiQuote(t, await brapi(t, '', ctx)), 1),
    yahoo: (list) => inBatches(list, async (t) => parseYahooQuote(t, await yahoo(`${t}.SA`, 'range=1d&interval=1m')))
  }
  const order = source === 'brapi' ? ['brapi', 'yahoo'] : ['yahoo', 'brapi']
  const first = await run[order[0]](tickers)
  const missing = tickers.filter((t) => !first.ok.some((q) => q.ticker === t))
  if (!missing.length) return first
  if (!ctx.token) return order[0] === 'brapi' ? run.yahoo(missing) : first
  const second = await run[order[1]](missing)
  // só vira aviso o que falhou nas duas
  const failed = missing.filter((t) => !second.ok.some((q) => q.ticker === t))
  return { ok: [...first.ok, ...second.ok], errors: [...first.errors, ...second.errors].filter((e) => failed.some((t) => e.startsWith(`${t}:`))) }
}

// Volume financeiro mediano por dia no último mês.
export function parseTurnover(r) {
  const q = r.indicators?.quote?.[0] ?? {}
  const v = (q.close ?? []).map((c, i) => c * (q.volume?.[i] ?? 0)).filter((x) => x > 0).sort((a, b) => a - b)
  return v.length ? Math.round(v[Math.floor(v.length / 2)]) : null
}
export const fetchTurnover = async (ticker) => parseTurnover(await yahoo(`${ticker}.SA`, 'range=1mo&interval=1d'))

export function parseYahooEvents(ticker, r) {
  const div = Object.values(r.events?.dividends ?? {}).map((d) => ({ ticker, ex_date: spDate(d.date), kind: 'provento', value: d.amount }))
  const spl = Object.values(r.events?.splits ?? {}).map((s) => ({ ticker, ex_date: spDate(s.date), kind: 'split', value: s.numerator / s.denominator }))
  return [...div, ...spl].filter((e) => e.value > 0)
}
// A brapi separa dividendo e JCP: soma os que têm a mesma data ex. Só olha o último mês, como no Yahoo.
export function parseBrapiEvents(ticker, r, now = Date.now()) {
  const sum = {}
  for (const d of r.dividendsData?.cashDividends ?? []) {
    const t = new Date(d.exDate).getTime()
    if (d.rate > 0 && t <= now && t > now - 31 * 864e5) { const k = spDate(t / 1000); sum[k] = (sum[k] ?? 0) + d.rate }
  }
  return Object.entries(sum).map(([ex_date, v]) => ({ ticker, ex_date, kind: 'provento', value: Number(v.toFixed(8)) }))
}
export async function fetchEvents(ticker, ctx) {
  try { return parseYahooEvents(ticker, await yahoo(`${ticker}.SA`, 'range=1mo&interval=1d&events=div%2Csplits')) } catch (e) {
    if (!ctx.token) throw e
    return parseBrapiEvents(ticker, await brapi(ticker, 'dividends=true', ctx))
  }
}

// ---------- Ficha da ação: indicadores e histórico ----------
// Quantas ações formam cada unit. Unit fora da lista fica sem P/L e P/VP, para não mostrar conta errada.
const UNITS = { ALUP11: 3, BPAC11: 3, BRBI11: 3, ENGI11: 5, KLBN11: 5, SANB11: 2, SAPR11: 5, TAEE11: 3 }
const FIELDS = ['trailingOperatingRevenue', 'trailingGrossProfit', 'trailingNetIncome', 'trailingOperatingIncome', 'trailingTotalOperatingIncomeAsReported',
  'trailingReconciledDepreciation', 'annualReconciledDepreciation', 'quarterlyTotalDebt', 'quarterlyCapitalLeaseObligations',
  'quarterlyCashCashEquivalentsAndShortTermInvestments', 'quarterlyStockholdersEquity', 'quarterlyOrdinarySharesNumber']

// Último valor de cada campo do balanço: { campo: { v, date, usd } }
export function parseFundamentals(j) {
  const out = {}
  for (const r of j?.timeseries?.result ?? []) {
    const k = r.meta?.type?.[0]
    const x = (r[k] ?? []).filter((y) => y?.reportedValue?.raw != null).sort((a, b) => a.asOfDate.localeCompare(b.asOfDate)).at(-1)
    if (x) out[k] = { v: Number(x.reportedValue.raw), date: x.asOfDate, usd: x.currencyCode === 'USD' }
  }
  return out
}

// fx = [[data, dólar no fim do mês]]. Balanço em dólar: patrimônio pelo câmbio da data, lucro pela média dos 12 meses.
export function indicators(ticker, f, chart, fx = [], now = Date.now()) {
  const g = (k) => f[k]?.v ?? null
  const ratio = (a, b) => (a != null && b > 0 ? Number((a / b).toFixed(4)) : null)
  const until = (date) => fx.filter(([d]) => d.slice(0, 7) <= date.slice(0, 7)).map(([, v]) => v)
  const brl = (k, avg) => {
    const x = f[k]
    if (!x || !x.usd) return x?.v ?? null
    const r = until(x.date).slice(avg ? -12 : -1)
    return r.length ? x.v * r.reduce((a, b) => a + b, 0) / r.length : null
  }
  const per = ticker.endsWith('11') ? UNITS[ticker] : 1
  let shares = f.quarterlyOrdinarySharesNumber?.v ?? null
  // desdobramento depois do balanço muda a quantidade de ações
  for (const s of Object.values(chart.events?.splits ?? {}))
    if (shares && spDate(s.date) > f.quarterlyOrdinarySharesNumber.date) shares *= s.numerator / s.denominator
  const each = (v) => (v != null && shares > 0 && per ? Number((v / shares * per).toFixed(6)) : null)
  const op = g('trailingTotalOperatingIncomeAsReported') ?? g('trailingOperatingIncome')
  const dep = g('trailingReconciledDepreciation') ?? g('annualReconciledDepreciation')
  const cash = g('quarterlyCashCashEquivalentsAndShortTermInvestments'), debt = g('quarterlyTotalDebt')
  const div = Object.values(chart.events?.dividends ?? {}).filter((d) => d.date * 1000 > now - 365 * 864e5 && d.date * 1000 <= now)
  return {
    eps: each(brl('trailingNetIncome', true)), bvps: each(brl('quarterlyStockholdersEquity', false)),
    div12: Number(div.reduce((a, d) => a + d.amount, 0).toFixed(6)),
    gross: ratio(g('trailingGrossProfit'), g('trailingOperatingRevenue')), net: ratio(g('trailingNetIncome'), g('trailingOperatingRevenue')),
    debt: op != null && dep != null && debt != null && cash != null ? ratio(debt - (g('quarterlyCapitalLeaseObligations') ?? 0) - cash, op + dep) : null,
    ref: f.trailingNetIncome?.date ?? f.quarterlyStockholdersEquity?.date ?? null, usd: Boolean(f.trailingNetIncome?.usd)
  }
}

// Fechamentos: por dia no último ano e por semana antes disso.
export function parseHistory(r) {
  const c = r.indicators?.quote?.[0]?.close ?? []
  const all = [...new Map((r.timestamp ?? []).map((t, i) => [spDate(t), c[i]]).filter(([, v]) => v > 0)).entries()]
  const from = all.length - 252
  return all.filter((_, i) => i >= from || (from - i) % 5 === 0).map(([d, v]) => [d, Number(v.toFixed(2))])
}

export async function fetchInfo(ticker) {
  const now = Math.floor(Date.now() / 1000), sym = encodeURIComponent(`${ticker}.SA`)
  const chart = await yahoo(`${ticker}.SA`, 'range=5y&interval=1d&events=div%2Csplits')
  // sem balanço, a ficha ainda mostra o gráfico e o DY
  const f = await getJson(`https://query1.finance.yahoo.com/ws/fundamentals-timeseries/v1/finance/timeseries/${sym}?type=${FIELDS.join('%2C')}&period1=${now - 730 * 86400}&period2=${now}`)
    .then(parseFundamentals).catch(() => ({}))
  let fx = []
  if (Object.values(f).some((x) => x.usd)) {
    const r = await yahoo('USDBRL=X', 'range=2y&interval=1mo').catch(() => null)
    fx = (r?.timestamp ?? []).map((t, i) => [spDate(t + 86400), r.indicators.quote[0].close[i]]).filter(([, v]) => v > 0)
  }
  return { ...indicators(ticker, f, chart, fx), hist: parseHistory(chart) }
}

export function parseYahooIbov(r) {
  const c = r.indicators?.quote?.[0]?.close ?? []
  return (r.timestamp ?? []).map((t, i) => ({ date: spDate(t), close: c[i] })).filter((x) => x.close > 0)
}
export const parseBrapiIbov = (r) => (r.historicalDataPrice ?? []).map((x) => ({ date: spDate(x.date), close: x.close })).filter((x) => x.close > 0)
export async function fetchIbov(ctx) {
  // o mesmo dia pode vir duas vezes (fechamento e preço atual): vale o último
  const last = (rows) => [...new Map(rows.map((x) => [x.date, x])).values()]
  try { return last(parseYahooIbov(await yahoo('^BVSP', 'range=1mo&interval=1d'))) } catch (e) {
    if (!ctx.token) throw e
    return last(parseBrapiIbov(await brapi('^BVSP', 'range=1mo&interval=1d', ctx)))
  }
}

// Série 12 do Banco Central: CDI diário, em % ao dia.
export const parseCdi = (rows) => rows.map((r) => ({ date: r.data.split('/').reverse().join('-'), rate: Number(r.valor) }))
export async function fetchCdi(from, to) {
  const br = (d) => d.split('-').reverse().join('/')
  const url = `https://api.bcb.gov.br/dados/serie/bcdata.sgs.12/dados?formato=json&dataInicial=${br(from)}&dataFinal=${br(to)}`
  const res = await fetch(url, { headers: UA, signal: AbortSignal.timeout(15000) })
  if (res.status === 404) return [] // o BC responde 404 quando ainda não há taxa no período
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  return parseCdi(await res.json())
}

// Executa em pequenos lotes para não sobrecarregar a fonte.
export async function inBatches(items, fn, size = 6) {
  const ok = [], errors = []
  for (let i = 0; i < items.length; i += size) {
    const part = items.slice(i, i + size)
    const res = await Promise.allSettled(part.map(fn))
    res.forEach((r, k) => (r.status === 'fulfilled' ? ok.push(r.value) : errors.push(`${part[k]}: ${r.reason?.message}`)))
  }
  return { ok, errors }
}
