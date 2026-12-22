// O master define uma senha provisória para um participante.
import { caller, cors, json, serviceClient } from '../_shared/http.js'

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors })
  const { client, me } = await caller(req)
  if (!me?.is_master || me.status !== 'approved') return json({ error: 'Somente o master pode fazer isso.' }, 403)
  const { user_id, password } = await req.json().catch(() => ({}))
  if (!user_id || String(password ?? '').length < 8) return json({ error: 'A senha precisa de 8 caracteres ou mais.' }, 400)
  const { error } = await serviceClient().auth.admin.updateUserById(user_id, { password })
  if (error) return json({ error: error.message }, 400)
  await client.rpc('admin_log_password', { p_user: user_id })
  return json({ ok: true })
})
