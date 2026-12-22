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

// Atualiza sozinho sempre que houver versão nova. Se a troca não pegar (ex.: cache
// atrasado do site), tenta de novo a cada 5 minutos e oferece o botão, sem entrar em loop.
const RETRY = 5 * 60000
let busy = false, typing = false, check = () => {}
export async function ensureLatestVersion(onManual) {
  if (busy || document.visibilityState !== 'visible') return
  busy = true
  try {
    const newer = await getPublishedVersionIfNewer()
    if (!newer) return
    const [tried, at] = (sessionStorage.getItem(RELOAD_FLAG) || '').split('|')
    if (tried === newer && Date.now() - at < RETRY) return onManual?.(newer)
    if (typing) return // espera a pessoa salvar ou sair da tela, para não apagar o que ela escreveu
    sessionStorage.setItem(RELOAD_FLAG, `${newer}|${Date.now()}`)
    await applyUpdate({ force: tried === newer })
  } finally { busy = false }
}

// Verifica ao abrir, ao voltar para o app, ao recuperar a conexão, ao trocar de tela e a cada minuto.
export function watchUpdates(onManual) {
  check = () => ensureLatestVersion(onManual)
  const onInput = () => { typing = true }
  check()
  const id = setInterval(check, 60000)
  document.addEventListener('visibilitychange', check)
  document.addEventListener('input', onInput)
  addEventListener('online', check)
  return () => {
    clearInterval(id)
    document.removeEventListener('visibilitychange', check)
    document.removeEventListener('input', onInput)
    removeEventListener('online', check)
  }
}

// Ao trocar de tela nada mais está sendo digitado: é a melhor hora de atualizar.
export function routeChanged() { typing = false; check() }

// Diz, uma única vez, que o app acabou de mudar de versão.
export function justUpdated() {
  try {
    const last = localStorage.getItem('aker-version')
    localStorage.setItem('aker-version', APP_VERSION)
    return last && last !== APP_VERSION ? APP_VERSION : null
  } catch { return null }
}
