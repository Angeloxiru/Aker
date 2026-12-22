import test from 'node:test'
import assert from 'node:assert/strict'
import { parseYahooQuote, parseYahooEvents, parseCdi, parseBrapiQuote, TICKER } from '../functions/_shared/fontes.js'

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
test('brapi', () => assert.equal(parseBrapiQuote('X', { results: [{ regularMarketPrice: 5, regularMarketTime: '2027-01-04T17:00:00.000Z' }] }).market_time, 1799082000))
test('aceita ações e recusa BDR, opção e fração', () => {
  for (const t of ['PETR4', 'B3SA3', 'TAEE11']) assert.ok(TICKER.test(t))
  for (const t of ['AAPL34', 'PETRA100', 'PETR4F', 'PETR1']) assert.ok(!TICKER.test(t))
})
