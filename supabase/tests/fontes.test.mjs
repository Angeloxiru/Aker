import test from 'node:test'
import assert from 'node:assert/strict'
import { parseYahooQuote, parseYahooEvents, parseCdi, parseBrapiQuote, parseBrapiEvents, parseYahooIbov, parseTurnover, fetchQuotes, BRAPI_DELAY_MIN, TICKER, parseFundamentals, indicators, parseHistory } from '../functions/_shared/fontes.js'

const base = { meta: { regularMarketPrice: 11, regularMarketTime: 1000, chartPreviousClose: 10, currentTradingPeriod: { regular: { end: 2000 } } },
  timestamp: [600, 660, 720, 1000], indicators: { quote: [{ open: [10, null, 10.5, 11] }] } }
test('usa a abertura do minuto e descarta vazio e minuto incompleto', () => {
  assert.deepEqual(parseYahooQuote('PETR4', base).ticks, [[600, 10], [720, 10.5]])
})
test('inclui o preço final depois do encerramento', () => {
  const r = structuredClone(base); r.meta.regularMarketTime = 2100
  assert.deepEqual(parseYahooQuote('PETR4', r).ticks.at(-1), [2100, 11])
})
test('proventos e desdobramentos', () => {
  const d = Date.UTC(2027, 1, 3, 13) / 1000
  assert.deepEqual(parseYahooEvents('X', { events: { dividends: { a: { amount: 0.3, date: d } }, splits: { b: { numerator: 2, denominator: 1, date: d } } } }),
    [{ ticker: 'X', ex_date: '2027-02-03', kind: 'provento', value: 0.3 }, { ticker: 'X', ex_date: '2027-02-03', kind: 'split', value: 2 }])
})
test('CDI do Banco Central', () => assert.deepEqual(parseCdi([{ data: '04/01/2027', valor: '0.055131' }]), [{ date: '2027-01-04', rate: 0.055131 }]))
test('brapi: desconta o horário adiantado', () => {
  const q = parseBrapiQuote('X', { regularMarketPrice: 5, regularMarketTime: '2027-01-04T17:00:00.000Z' })
  assert.equal(q.market_time, 1799082000 - BRAPI_DELAY_MIN * 60)
  assert.deepEqual(q.ticks, [[q.market_time, 5]])
  assert.ok(BRAPI_DELAY_MIN >= 20)
})
test('brapi: soma dividendo e JCP da mesma data e ignora antigos e futuros', () => {
  const d = (exDate, rate) => ({ exDate, rate })
  assert.deepEqual(parseBrapiEvents('X', { dividendsData: { cashDividends: [d('2027-02-03T03:00:00.000Z', 0.4), d('2027-02-03T03:00:00.000Z', 0.1),
    d('2026-08-12T03:00:00.000Z', 1), d('2027-03-01T03:00:00.000Z', 1)] } }, Date.UTC(2027, 1, 10)), [{ ticker: 'X', ex_date: '2027-02-03', kind: 'provento', value: 0.5 }])
})
test('Ibovespa e volume mediano', () => {
  assert.deepEqual(parseYahooIbov({ timestamp: [Date.UTC(2027, 0, 4, 13) / 1000, 1], indicators: { quote: [{ close: [165000, null] }] } }), [{ date: '2027-01-04', close: 165000 }])
  assert.equal(parseTurnover({ indicators: { quote: [{ close: [10, 10, 10, null], volume: [1, 5, 100, 9] }] } }), 50)
})
test('troca de fonte sozinha, respeitando a principal e a cota', async (t) => {
  const calls = []
  let yahooUp = true
  t.mock.method(globalThis, 'fetch', async (url) => {
    const b = String(url).includes('brapi'); calls.push(b ? 'brapi' : 'yahoo')
    if (!b && !yahooUp) return new Response('', { status: 500 })
    return Response.json(b ? { results: [{ regularMarketPrice: 5, regularMarketTime: '2027-01-04T17:00:00.000Z' }] } : { chart: { result: [base] } })
  })
  const ctx = { token: 't', take: async () => true }
  assert.equal((await fetchQuotes(['PETR4'], 'yahoo', ctx)).ok[0].price, 11)
  assert.equal((await fetchQuotes(['PETR4'], 'brapi', ctx)).ok[0].price, 5)
  yahooUp = false
  assert.equal((await fetchQuotes(['PETR4'], 'yahoo', ctx)).ok[0].price, 5)
  assert.match((await fetchQuotes(['PETR4'], 'yahoo', { ...ctx, take: async () => false })).errors.join(), /cota/)
  yahooUp = true; calls.length = 0
  assert.equal((await fetchQuotes(['PETR4'], 'brapi', { take: async () => true })).ok[0].price, 11)
  assert.deepEqual(calls, ['yahoo'])
})
test('aceita ações e recusa BDR, opção e fração', () => {
  for (const t of ['PETR4', 'B3SA3', 'TAEE11']) assert.ok(TICKER.test(t))
  for (const t of ['AAPL34', 'PETRA100', 'PETR4F', 'PETR1']) assert.ok(!TICKER.test(t))
})

const bal = (o, currencyCode = 'BRL') => parseFundamentals({ timeseries: { result: Object.entries(o).map(([k, raw]) => ({ meta: { type: [k] }, [k]: [null, { asOfDate: '2026-06-30', currencyCode, reportedValue: { raw: 1 } }, { asOfDate: '2026-09-30', currencyCode, reportedValue: { raw } }] })) } })
const MGLU = { trailingOperatingRevenue: 38201173000, trailingGrossProfit: 11423666000, trailingNetIncome: -6777000, trailingOperatingIncome: 1410e6, trailingTotalOperatingIncomeAsReported: 1672e6,
  trailingReconciledDepreciation: 1325e6, quarterlyTotalDebt: 8845e6, quarterlyCapitalLeaseObligations: 3684e6, quarterlyCashCashEquivalentsAndShortTermInvestments: 2050e6, quarterlyStockholdersEquity: 11171e6, quarterlyOrdinarySharesNumber: 775686978 }
test('indicadores conferidos com a brapi em 29/12/2026 (MGLU3)', () => {
  const i = indicators('MGLU3', bal(MGLU), {})
  assert.equal(i.gross, 0.299); assert.equal(i.net, -0.0002); assert.equal(i.debt, 1.038); assert.ok(i.eps < 0); assert.equal(i.ref, '2026-09-30')
})
test('indicador sem dado fica vazio, não vira zero nem conta errada', () => {
  const { trailingReconciledDepreciation, trailingGrossProfit, ...o } = MGLU
  const i = indicators('MGLU3', bal(o), {})
  assert.equal(i.debt, null); assert.equal(i.gross, null)
  assert.deepEqual([indicators('XPTO3', {}, {}).eps, indicators('XPTO3', {}, {}).ref], [null, null])
})
test('unit soma as ações que a formam; unit desconhecida fica sem P/L', () => {
  const f = bal({ trailingNetIncome: 1655838000, quarterlyOrdinarySharesNumber: 1033496721 })
  assert.equal(indicators('TAEE11', f, {}).eps.toFixed(2), '4.81')
  assert.equal(indicators('ZZZZ11', f, {}).eps, null)
})
test('balanço em dólar: lucro pela média e patrimônio pelo câmbio da data', () => {
  const f = bal({ trailingNetIncome: 100, quarterlyStockholdersEquity: 100, quarterlyOrdinarySharesNumber: 100 }, 'USD')
  const i = indicators('PETR4', f, {}, [['2026-08-31', 4], ['2026-09-30', 6], ['2026-10-31', 99]])
  assert.deepEqual([i.eps, i.bvps, i.usd], [5, 6, true])
  assert.equal(indicators('PETR4', f, {}).eps, null)
})
test('desdobramento depois do balanço e dividendos de 12 meses', () => {
  const now = Date.UTC(2026, 11, 29), s = (y, m, d) => Date.UTC(y, m, d, 13) / 1000
  const i = indicators('X', bal({ trailingNetIncome: 100, quarterlyOrdinarySharesNumber: 100 }), { events: { splits: { a: { date: s(2026, 10, 3), numerator: 2, denominator: 1 } },
    dividends: { a: { date: s(2025, 11, 1), amount: 9 }, b: { date: s(2026, 5, 1), amount: 0.4 }, c: { date: s(2026, 11, 1), amount: 0.1 } } } }, [], now)
  assert.equal(i.eps, 0.5); assert.equal(i.div12, 0.5)
})
test('histórico: diário no último ano, semanal antes', () => {
  const n = 1000, t0 = Date.UTC(2022, 0, 1, 13) / 1000
  const h = parseHistory({ timestamp: Array.from({ length: n }, (_, i) => t0 + i * 86400), indicators: { quote: [{ close: Array.from({ length: n }, (_, i) => (i === 990 ? null : i + 1)) }] } })
  assert.equal(h.at(-1)[1], 1000); assert.equal(h.length, 252 + 149); assert.ok(h.every(([, v]) => v > 0))
})
