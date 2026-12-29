// Ficha da ação: indicadores do último balanço e histórico de preços. Só informa, não afeta ordens.
import { caller, cors, json, serviceClient } from '../_shared/http.js'
import { fetchInfo, TICKER } from '../_shared/fontes.js'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  const { me } = await caller(req)
  if (me?.status !== 'approved') return json({ error: 'Cadastro ainda não liberado.' }, 403)
  const body = await req.json().catch(() => ({}))
  const ticker = String(body.ticker ?? '').toUpperCase().trim()
  if (!TICKER.test(ticker)) return json({ error: 'Código inválido.' }, 400)

  // guardada no banco por 12 horas, para não repetir a consulta a cada pessoa
  const db = serviceClient()
  const { data: saved } = await db.rpc('robot_info', { p_ticker: ticker })
  if (!saved?.known) return json({ error: 'Ação não encontrada.' }, 404)
  if (saved.fresh) return json(saved.data)
  try {
    const data = await fetchInfo(ticker)
    await db.rpc('robot_info_save', { p_ticker: ticker, p_data: data })
    return json(data)
  } catch {
    return saved.data ? json(saved.data) : json({ error: 'Informações indisponíveis agora.' }, 502)
  }
})
