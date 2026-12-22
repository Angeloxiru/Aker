import test from 'node:test'
import assert from 'node:assert/strict'
import { parseYahooQuote, parseYahooEvents, parseCdi, parseBrapiQuote, parseBrapiEvents, parseYahooIbov, parseTurnover, fetchQuotes, BRAPI_DELAY_MIN, TICKER } from '../functions/_shared/fontes.js'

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
