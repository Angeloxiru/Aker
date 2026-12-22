import { useState } from 'react'
import { Link } from 'react-router-dom'
import { rpc, useRpc } from '../lib/api'
import { brl, int, stamp } from '../lib/format'
import { State, useAction } from '../components/ui'

export default function Feed({ boot }) {
  const q = useRpc('feed')
  const [older, setOlder] = useState([])
  const [end, setEnd] = useState(false)
  const [busy, run] = useAction()
  const first = q.data ?? []
  const seen = new Set(first.map((t) => t.id))
  const rows = [...first, ...older.filter((t) => !seen.has(t.id))]
  const more = () => run(async () => {
    const next = await rpc('feed', { p_before: rows.at(-1).id })
    setOlder([...older, ...next]); setEnd(next.length < 50)
  })
  const annul = (t) => {
    const reason = prompt(`Anular ${t.qty} ${t.ticker} de ${t.name}? Escreva o motivo:`)
    if (reason) run(async () => { await rpc('admin_void_trade', { p_id: t.id, p_reason: reason }); setOlder([]); setEnd(false); await q.reload() }, 'Operação anulada.')
  }
  return (
    <section>
      <h1>Operações</h1>
      <p className="muted small">Todas as compras e vendas executadas no torneio.</p>
      {rows.length ? <ul className="rows">{rows.map((t) => <li key={t.id}><div>
        <span><b><Link to={`/p/${t.user_id}`}>{t.name}</Link></b><small>{t.side === 'buy' ? 'comprou' : 'vendeu'} {int(t.qty)} {t.ticker} a {brl(t.price)}</small></span>
        <span className="end">{brl(t.qty * t.price)}<small>{stamp(t.traded_at)} {boot.me.is_master && <button className="link" disabled={busy} onClick={() => annul(t)}>Anular</button>}</small></span>
      </div></li>)}</ul> : <State q={q} empty="Nenhuma operação ainda." />}
      {first.length === 50 && !end && <button className="link" disabled={busy} onClick={more}>Ver mais antigas</button>}
    </section>
  )
}
