// Robô: chamado pelo agendador do banco a cada 5 minutos. O banco decide o que buscar (robot_plan)
// e aplica todas as regras (robot_ingest); aqui só se consulta a internet.
import { json, serviceClient } from '../_shared/http.js'
import { fetchCdi, fetchEvents, fetchQuote, inBatches } from '../_shared/fontes.js'

Deno.serve(async (req) => {
  const db = serviceClient()
  const { data: allowed } = await db.rpc('robot_check', { p_secret: req.headers.get('x-robot-secret') ?? '' })
  if (!allowed) return json({ error: 'não autorizado' }, 401)

  const { data: plan, error } = await db.rpc('robot_plan')
  if (error) return json({ error: error.message }, 500)

  const token = Deno.env.get('BRAPI_TOKEN')
  const quotes = await inBatches(plan.quotes, (t) => fetchQuote(t, token))
  const events = await inBatches(plan.events, fetchEvents)
  const errors = [...quotes.errors, ...events.errors]
  let cdi = []
  if (plan.cdi_from) {
    try { cdi = await fetchCdi(plan.cdi_from, plan.today) } catch (e) { errors.push(`CDI: ${e.message}`) }
  }

  const { data, error: e2 } = await db.rpc('robot_ingest', {
    p: { quotes: quotes.ok, events: events.ok.flat(), cdi, cdi_tried: Boolean(plan.cdi_from),
      events_ok: plan.events.length > 0 && events.errors.length === 0, note: errors.join(' | ') }
  })
  if (e2) return json({ error: e2.message }, 500)
  return json({ ...data, quotes: quotes.ok.length, errors })
})
