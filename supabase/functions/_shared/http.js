import { createClient } from 'npm:@supabase/supabase-js@2'

export const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS'
}
export const json = (body, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } })

export const serviceClient = () =>
  createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false } })

// Token e controle da cota mensal da brapi. "lookup" = consulta de tela, que tem fatia menor da cota.
export const brapiContext = (db, lookup) => ({
  token: Deno.env.get('BRAPI_TOKEN'),
  take: async () => (await db.rpc('robot_brapi_take', { p_lookup: lookup })).data === true
})

// Lê os dados de quem chamou com o próprio token da pessoa.
export async function caller(req) {
  const c = createClient(Deno.env.get('SUPABASE_URL'), Deno.env.get('SUPABASE_ANON_KEY'), {
    auth: { persistSession: false }, global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } }
  })
  const { data, error } = await c.rpc('boot')
  return { client: c, me: error ? null : data.me }
}
