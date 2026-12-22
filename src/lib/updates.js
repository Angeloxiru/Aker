// =====================================================================
// Verificação de versão e auto-update.
// Compara o commit embutido no bundle
// com o version.json publicado no site (GitHub Pages). Se diferirem, há um
// deploy novo -> o service worker se atualiza e a página recarrega.
// =====================================================================

/* global __APP_VERSION__, __APP_BUILD__ */
export const APP_VERSION = typeof __APP_VERSION__ !== 'undefined' ? __APP_VERSION__ : 'dev'
export const APP_BUILD = typeof __APP_BUILD__ !== 'undefined' ? __APP_BUILD__ : 'dev'
const RELOAD_FLAG = 'aker-update-reload'

// Retorna o build publicado se for diferente da que está rodando; senão null.
export async function getPublishedVersionIfNewer() {
  try {
    const res = await fetch(`./version.json?ts=${Date.now()}`, { cache: 'no-store' })
    if (!res.ok) return null
    const data = await res.json()
    if (data?.build && data.build !== APP_BUILD) return data.build
  } catch {
    /* offline ou indisponível: mantém versão atual */
  }
  return null
}

// Troca o service worker pelo novo e recarrega. Nunca remove o registro: isso
// apagaria a inscrição dos avisos no celular. Com force, limpa também os caches.
export async function applyUpdate({ force = true } = {}) {
  try {
    const reg = await navigator.serviceWorker?.getRegistration()
    if (reg) {
      await reg.update()
      const next = reg.installing || reg.waiting
      if (next && next.state !== 'activated') await new Promise((done) => {
        setTimeout(done, 15000)
        next.addEventListener('statechange', () => ['activated', 'redundant'].includes(next.state) && done())
      })
    }
    if (force && window.caches) await Promise.all((await caches.keys()).map((k) => caches.delete(k)))
  } catch {
    /* sem conexão: recarrega com o que houver */
  } finally {
    window.location.reload()
  }
}

// Na entrada: se houver versão nova, atualiza automaticamente uma vez.
// Se após recarregar ainda divergir (ex.: cache de CDN atrasado), evita loop
// e chama onManual() para oferecer o update por botão.
export async function ensureLatestVersion(onManual) {
  const newer = await getPublishedVersionIfNewer()
  if (!newer) {
    sessionStorage.removeItem(RELOAD_FLAG)
    return
  }
  if (sessionStorage.getItem(RELOAD_FLAG) === newer) {
    // já tentamos recarregar para esta versão; não entrar em loop
    onManual?.(newer)
    return
  }
  sessionStorage.setItem(RELOAD_FLAG, newer)
  await applyUpdate({ force: false })
}
