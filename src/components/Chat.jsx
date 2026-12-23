import { useCallback, useEffect, useRef, useState } from 'react'
import { Link } from 'react-router-dom'
import { rpc } from '../lib/api'
import { brl, monthName, stamp } from '../lib/format'
import { State, useAction } from './ui'

const MAX = 500
// Conversa com uma pessoa, ou a sala de todos quando "user" é nulo.
export default function Chat({ user = null, me, settings: s, onRead, onInfo }) {
  const [d, setD] = useState(null)
  const [list, setList] = useState([])
  const [error, setError] = useState(null)
  const [text, setText] = useState('')
  const [busy, run] = useAction()
  const top = useRef(0), end = useRef(null)
  const reload = useCallback(async () => {
    try {
      // relê as 20 últimas: uma mensagem pode ser gravada com pequeno atraso
      const r = await rpc('chat_read', { p_with: user, p_after: Math.max(0, top.current - 20) })
      top.current = Math.max(top.current, ...r.messages.map((m) => m.id))
      setList((old) => [...new Map([...old, ...r.messages].map((m) => [m.id, m])).values()].sort((a, b) => a.id - b.id))
      setD(r); setError(null); onInfo?.(r)
    } catch (e) { setError(e.message) }
  }, [user, onInfo])
  // com a conversa aberta, procura novidades a cada 5 segundos
  useEffect(() => {
    reload()
    const tick = () => document.visibilityState === 'visible' && reload()
    const id = setInterval(tick, 5000)
    document.addEventListener('visibilitychange', tick)
    return () => { clearInterval(id); document.removeEventListener('visibilitychange', tick) }
  }, [reload])
  const last = list.at(-1)?.id
  useEffect(() => { if (last) { end.current?.scrollIntoView({ block: 'end' }); onRead?.() } }, [last]) // eslint-disable-line react-hooks/exhaustive-deps
  if (!d) return <State q={{ error, reload }} />

  const send = (e) => { e.preventDefault(); run(async () => { await rpc('chat_send', { p_body: text, p_with: user }); setText(''); await reload() }) }
  const remove = (m) => confirm('Apagar esta mensagem?') && run(async () => { await rpc('chat_delete', { p_id: m.id }); setList((l) => l.filter((x) => x.id !== m.id)) })
  const due = s && d.owed.length > 0, months = d.owed.map(monthName).join(', '), total = due && brl(s.monthly_fee * d.owed.length), pay = [s?.pix_key && `Pix ${s.pix_key}`, s?.payment_info].filter(Boolean).join(', ')
  const draft = () => (d.master ? `Paguei ${total}, referente a ${months}.`
    : `Oi, ${d.name.split(' ')[0]}! Falta a taxa de ${months}: ${total}.${pay ? ` Para pagar: ${pay}.` : ''} Depois me avise por aqui.`).slice(0, MAX)
  return (
    <div className="chat">
      {due && <div className="notice due">
        <p><b>Taxa pendente: {total}</b></p><p>{months}</p>
        {pay ? <p>Para pagar: {pay}</p> : <p className="muted small">{d.master ? 'Pergunte ao organizador como pagar.' : 'Cadastre sua chave Pix em Painel do master, Ajustes.'}</p>}
        <button className="link" onClick={() => setText(draft())}>{d.master ? 'Avisar que paguei' : 'Preencher cobrança'}</button></div>}
      {list.length ? <ul className="bubbles">{list.map((m) => <li key={m.id} className={m.mine ? 'mine' : ''}>
        {m.name && !m.mine && <Link to={`/p/${m.from}`}>{m.name}</Link>}{m.body}
        <small>{stamp(m.at)}{m.mine && m.id <= d.read_to && ', lida'}{(m.mine || (!user && me?.is_master)) && <button disabled={busy} onClick={() => remove(m)}>Apagar</button>}</small></li>)}</ul>
        : <p className="muted pad">Nenhuma mensagem ainda.</p>}
      <form onSubmit={send}><label>Mensagem<textarea rows={2} maxLength={MAX} required value={text} onChange={(e) => setText(e.target.value)} /></label>
        <button className="primary" disabled={busy || !text.trim()}>Enviar</button></form>
      <span ref={end} />
    </div>
  )
}
