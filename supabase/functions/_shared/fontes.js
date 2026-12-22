// Fontes externas: Yahoo Finance (principal), brapi (reserva, se houver BRAPI_TOKEN) e Banco Central (CDI).
const UA = { 'User-Agent': 'Mozilla/5.0', Accept: 'application/json' }
export const TICKER = /^[A-Z][A-Z0-9]{3}([3-8]|11)$/

async function getJson(url, headers = UA) {
  const res = await fetch(url, { headers, signal: AbortSignal.timeout(12000) })
  if (!res.ok) throw new Error(`HTTP ${res.status}`)
  return res.json()
}

async function yahoo(ticker, query) {
  let err
  for (const h of ['query1', 'query2']) {
    try {
      const j = await getJson(`https://${h}.finance.yahoo.com/v8/finance/chart/${ticker}.SA?${query}`)
      const r = j?.chart?.result?.[0]
      if (r) return r
      err = new Error('sem dados')
    } catch (e) { err = e }
  }
  throw err
}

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

export function parseBrapiQuote(ticker, j) {
  const r = j?.results?.[0]
  const t = Math.floor(new Date(r?.regularMarketTime).getTime() / 1000)
  if (!r?.regularMarketPrice || !t) throw new Error('sem preço')
  return {
    ticker, name: r.longName || r.shortName || '', price: r.regularMarketPrice,
    prev_close: r.regularMarketPreviousClose ?? null, market_time: t, ticks: [[t, r.regularMarketPrice]]
  }
}

export async function fetchQuote(ticker, brapiToken) {
  try {
    return parseYahooQuote(ticker, await yahoo(ticker, 'range=1d&interval=1m'))
  } catch (e) {
    if (!brapiToken) throw e
    return parseBrapiQuote(ticker, await getJson(`https://brapi.dev/api/quote/${ticker}`, { ...UA, Authorization: `Bearer ${brapiToken}` }))
  }
}

const spDate = (epoch) => new Date(epoch * 1000).toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' })

export function parseYahooEvents(ticker, r) {
  const div = Object.values(r.events?.dividends ?? {}).map((d) => ({ ticker, ex_date: spDate(d.date), kind: 'provento', value: d.amount }))
  const spl = Object.values(r.events?.splits ?? {}).map((s) => ({ ticker, ex_date: spDate(s.date), kind: 'split', value: s.numerator / s.denominator }))
  return [...div, ...spl].filter((e) => e.value > 0)
}
export const fetchEvents = async (ticker) => parseYahooEvents(ticker, await yahoo(ticker, 'range=1mo&interval=1d&events=div%2Csplits'))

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
