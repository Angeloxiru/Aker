// Parte do service worker que mostra os avisos e abre o app no lugar certo.
self.addEventListener('push', (e) => {
  let d = {}
  try { d = e.data.json() } catch { /* aviso sem conteúdo */ }
  e.waitUntil(self.registration.showNotification(d.title || 'Torneio Aker', {
    body: d.body || '', tag: d.tag, icon: 'icons/icon-192.png', data: { url: d.url || '#/' }
  }))
})
self.addEventListener('notificationclick', (e) => {
  e.notification.close()
  const url = new URL(e.notification.data?.url || '#/', self.registration.scope).href
  e.waitUntil((async () => {
    const open = (await self.clients.matchAll({ type: 'window' })).find((c) => c.url.startsWith(self.registration.scope))
    if (!open) return self.clients.openWindow(url)
    await open.focus()
    return open.navigate(url)
  })())
})
