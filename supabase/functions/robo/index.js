// Robô: chamado pelo agendador do banco a cada 5 minutos. O banco decide o que buscar (robot_plan)
// e aplica todas as regras (robot_ingest); aqui só se consulta a internet e se enviam os avisos.
import { brapiContext, json, serviceClient } from '../_shared/http.js'
import { fetchCdi, fetchEvents, fetchIbov, fetchQuotes, inBatches } from '../_shared/fontes.js'
import { sendNotices } from '../_shared/avisos.js'

Deno.serve(async (req) => {
  const db = serviceClient()
  const { data: allowed } = await db.rpc('robot_check', { p_secret: req.headers.get('x-robot-secret') ?? '' })
  if (!allowed) return json({ error: 'não autorizado' }, 401)

  const { data: plan, error } = await db.rpc('robot_plan')
  if (error) return json({ error: error.message }, 500)

  const ctx = brapiContext(db, false)
  const quotes = await fetchQuotes(plan.quotes, plan.source, ctx)
  const events = await inBatches(plan.events, (t) => fetchEvents(t, ctx), ctx.token ? 3 : 6)
  const errors = [...quotes.errors, ...events.errors]
  let cdi = [], ibov = []
  if (plan.cdi_from) try { cdi = await fetchCdi(plan.cdi_from, plan.today) } catch (e) { errors.push(`CDI: ${e.message}`) }
  if (plan.ibov) try { ibov = await fetchIbov(ctx) } catch (e) { errors.push(`Ibovespa: ${e.message}`) }

  const { data, error: e2 } = await db.rpc('robot_ingest', {
    p: { quotes: quotes.ok, events: events.ok.flat(), cdi, cdi_tried: Boolean(plan.cdi_from), ibov, ibov_tried: plan.ibov,
      events_ok: plan.events.length > 0 && events.errors.length === 0, note: errors.join(' | ') }
  })
  if (e2) return json({ error: e2.message }, 500)
  // falha em aviso não atrapalha o torneio
  const push = await sendNotices(db).catch((e) => ({ error: e.message }))
  return json({ ...data, quotes: quotes.ok.length, ibov: ibov.length, push, errors })
})
