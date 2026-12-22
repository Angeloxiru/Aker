// Envia os avisos pendentes (Web Push). As chaves são criadas aqui na primeira execução e ficam só no banco.
import webpush from 'npm:web-push@3.6.7'

export async function sendNotices(db) {
  let { data: n, error } = await db.rpc('robot_notices')
  if (error) throw new Error(error.message)
  if (!n.public) {
    const k = webpush.generateVAPIDKeys()
    await db.rpc('robot_set_vapid', { p_public: k.publicKey, p_private: k.privateKey })
    return { sent: 0, failed: 0 }
  }
  const dead = []
  let sent = 0, failed = 0
  await Promise.all(n.items.map(async (i) => {
    try {
      const r = webpush.generateRequestDetails({ endpoint: i.endpoint, keys: { p256dh: i.p256dh, auth: i.auth } },
        JSON.stringify({ title: i.title, body: i.body, url: i.url, tag: i.tag }),
        { vapidDetails: { subject: n.subject, publicKey: n.public, privateKey: n.private }, TTL: 86400 })
      delete r.headers['Content-Length']
      const res = await fetch(r.endpoint, { method: r.method, headers: r.headers, body: r.body, signal: AbortSignal.timeout(10000) })
      await res.body?.cancel()
      if (res.ok) sent++; else { failed++; if (res.status === 404 || res.status === 410) dead.push(i.endpoint) }
    } catch { failed++ }
  }))
  if (dead.length) await db.rpc('robot_push_dead', { p_endpoints: dead })
  return { sent, failed }
}
