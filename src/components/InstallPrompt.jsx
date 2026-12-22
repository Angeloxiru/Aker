import { useEffect, useState } from 'react'

const KEY = 'aker-install-dismissed'
const isIOS = () => /iPhone|iPad|iPod/i.test(navigator.userAgent)
const installed = () => window.matchMedia('(display-mode: standalone)').matches || navigator.standalone === true

export default function InstallPrompt() {
  const [event, setEvent] = useState(null)
  const [show, setShow] = useState(() => isIOS() && !installed() && !localStorage.getItem(KEY))
  useEffect(() => {
    const on = (e) => { if (localStorage.getItem(KEY)) return; e.preventDefault(); setEvent(e); setShow(true) }
    window.addEventListener('beforeinstallprompt', on)
    return () => window.removeEventListener('beforeinstallprompt', on)
  }, [])
  if (!show) return null
  const close = () => { localStorage.setItem(KEY, '1'); setShow(false) }
  return (
    <aside className="install">
      <p>{event ? 'Instale o Aker na tela inicial.' : 'Para instalar: no Safari, toque em Compartilhar e depois em Adicionar à Tela de Início.'}</p>
      {event && <button className="link" onClick={async () => { event.prompt(); await event.userChoice; setShow(false) }}>Instalar</button>}
      <button className="link quiet" onClick={close}>{event ? 'Agora não' : 'Entendi'}</button>
    </aside>
  )
}
