import { rpc } from './api'

const bytes = (b64) => Uint8Array.from(atob(b64.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0))
const supported = () => 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window
const iosBrowser = () => /iPhone|iPad|iPod/i.test(navigator.userAgent) && navigator.standalone !== true
const registration = () => navigator.serviceWorker.getRegistration()
const save = (sub) => { const { endpoint, keys } = sub.toJSON(); return rpc('push_subscribe', { p_endpoint: endpoint, p_p256dh: keys.p256dh, p_auth: keys.auth }) }

// on, off, denied, ios (precisa instalar antes) ou none (navegador sem suporte)
export async function pushState() {
  if (iosBrowser()) return 'ios'
  const reg = supported() && await registration()
  if (!reg) return 'none'
  if (Notification.permission === 'denied') return 'denied'
  return Notification.permission === 'granted' && await reg.pushManager.getSubscription() ? 'on' : 'off'
}

export async function enablePush(key) {
  if (!key) throw new Error('Os avisos ainda estão sendo preparados. Tente em alguns minutos.')
  if (await Notification.requestPermission() !== 'granted') throw new Error('O celular não autorizou os avisos.')
  const reg = await registration()
  await (await reg.pushManager.getSubscription())?.unsubscribe()
  await save(await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: bytes(key) }))
}

export async function disablePush() {
  const sub = supported() && await (await registration())?.pushManager.getSubscription()
  if (!sub) return
  await rpc('push_unsubscribe', { p_endpoint: sub.endpoint })
  await sub.unsubscribe()
}

// Ao abrir o app, confirma no servidor o aparelho que já tinha avisos ligados.
export async function syncPush() {
  if (await pushState() !== 'on') return
  await save(await (await registration()).pushManager.getSubscription())
}
