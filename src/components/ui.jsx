import { useEffect, useState } from 'react'
import { markPaths, markSmall } from './mark'
import { pct } from '../lib/format'

export const Mark = ({ width }) => (
  <svg className="mark" width={width} viewBox="-72 0 144 52" aria-hidden="true" strokeWidth={width < 90 ? 2.4 : 1.1}
    dangerouslySetInnerHTML={{ __html: width < 90 ? markSmall : markPaths }} />
)

export const Ret = ({ v }) => <span className={'ret ' + (v > 0.00005 ? 'up' : v < -0.00005 ? 'down' : '')}>{pct(v)}</span>

export const State = ({ q, empty }) => (
  <p className="muted pad">{q.error ? <>{q.error} <button className="link" onClick={q.reload}>Tentar de novo</button></> : q.data ? empty : 'Carregando…'}</p>
)

export const Segments = ({ value, onChange, options, label }) => (
  <div className="segments" role="group" aria-label={label}>
    {options.map(([v, t]) => <button type="button" key={v} aria-pressed={v === value} onClick={() => onChange(v)}>{t}</button>)}
  </div>
)

let push = () => {}
export const toast = (text, bad = false) => push({ text, bad })
export function Toaster() {
  const [t, set] = useState(null)
  push = set
  useEffect(() => { if (!t) return; const id = setTimeout(() => set(null), 5000); return () => clearTimeout(id) }, [t])
  return <div className="toast" role="status">{t && <p className={t.bad ? 'bad' : ''} onClick={() => set(null)}>{t.text}</p>}</div>
}

// Executa uma ação, avisa o resultado e impede clique duplo.
export function useAction() {
  const [busy, setBusy] = useState(false)
  const run = async (action, ok) => {
    if (busy) return false
    setBusy(true)
    try { await action(); if (ok) toast(ok); return true } catch (e) { toast(e.message, true); return false } finally { setBusy(false) }
  }
  return [busy, run]
}
