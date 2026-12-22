// Busca a cotação de um ativo para exibir na tela. Não executa ordens.
import { brapiContext, caller, cors, json, serviceClient } from '../_shared/http.js'
import { fetchQuotes, fetchTurnover, TICKER } from '../_shared/fontes.js'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  const { me } = await caller(req)
  if (me?.status !== 'approved') return json({ error: 'Cadastro ainda não liberado.' }, 403)
  const body = await req.json().catch(() => ({}))
  const ticker = String(body.ticker ?? '').toUpperCase().trim()
  if (!TICKER.test(ticker)) return json({ error: 'Só ações da B3, como PETR4 ou WEGE3.' }, 400)

  const db = serviceClient()
  const { data: asset } = await db.rpc('robot_asset', { p_ticker: ticker })
  // Final 11 também é FII e ETF: só passa o que está na lista de units.
  if (!asset || !asset.active || (!asset.known && ticker.endsWith('11'))) return json({ error: `${ticker} não está liberado no torneio.` }, 400)
  if (asset.fresh) return json({ ok: true })
  const { ok: [q] } = await fetchQuotes([ticker], asset.source, brapiContext(db, true))
  if (!q) return json({ error: `Não encontrei cotação para ${ticker}.` }, 404)
  if (!asset.vetted) q.turnover = await fetchTurnover(ticker).catch(() => null)
  const { error } = await db.rpc('robot_lookup', { p_quote: q })
  return error ? json({ error: error.message }, 500) : json({ ok: true })
})
