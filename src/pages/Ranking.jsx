import { useState } from 'react'
import { Link } from 'react-router-dom'
import { useRpc } from '../lib/api'
import { addMonths, brl, clampMonth, dayShort, dueOf, monthName, monthOf } from '../lib/format'
import { titleOf } from '../lib/aker'
import { Ret, Segments, State } from '../components/ui'

export default function Ranking({ boot }) {
  const s = boot.settings
  const now = clampMonth(boot.today, s)
  const [kind, setKind] = useState('month')
  const [month, setMonth] = useState(now)
  const q = useRpc('ranking', { p_kind: kind, p_period: month })
  const r = q.data
  const split = kind === 'month' ? s.monthly_split : s.annual_split
  const ranked = r?.rows.filter((x) => x.position != null) ?? [], training = r?.rows.filter((x) => x.position == null) ?? []
  const row = (x) => <li key={x.user_id} className={x.user_id === boot.me.id ? 'me' : ''}><Link to={`/p/${x.user_id}`}>
    {x.position != null && <i>{x.position}</i>}<span><b>{x.name}</b><small><span className="keep">{brl(x.equity_end)}</span>{x.position == null ? (x.goal === 'treino' ? ', só treina' : ', sem taxa no prazo') : !x.eligible && !boot.rehearsal && !r.closed && (kind === 'month' ? `, taxa até ${dayShort(dueOf(month, s))}` : ', taxa pendente')}</small></span>
    <span className="end"><Ret v={x.ret} /><small>{x.prize > 0 && !boot.rehearsal && `${titleOf(kind, 1 + ranked.filter((y) => y.eligible && y.position < x.position).length)}, ${brl(x.prize)}`}</small></span></Link></li>
  return (
    <section>
      <h1>Ranking</h1>
      <Segments label="Período" value={kind} onChange={setKind} options={[['month', 'Travessia do mês'], ['year', 'Grande Horizonte']]} />
      {kind === 'month' && <div className="stepper">
        <button className="link" disabled={month <= monthOf(s.start_date)} onClick={() => setMonth(addMonths(month, -1))}>Anterior</button>
        <span>{monthName(month)}</span>
        <button className="link" disabled={month >= now} onClick={() => setMonth(addMonths(month, 1))}>Próximo</button></div>}
      {!r ? <State q={q} /> : <>
        <p className="total"><span>{kind === 'month' ? 'Arrecadado no mês' : 'Acumulado para o ano'}</span><b>{brl(r.pool)}</b></p>
        <p className="muted small">{kind === 'month' ? 'Quanto cada carteira rendeu neste mês.' : 'Quanto cada carteira rendeu desde a entrada.'} {split.map((v, i) => `${i + 1}º leva ${v}%`).join(', ')}. {r.closed ? 'Resultado final.' : 'Parcial, muda com as cotações.'}</p>
        {boot.rehearsal && <p className="notice">Ensaio: esta classificação será zerada em 31/12 e não vale prêmio.</p>}
        {r.rows.length > 0 && (r.bench.ibov != null || r.bench.cdi != null) && <p className="bench">
          <span>No período</span>{r.bench.ibov != null && <span>Ibovespa <Ret v={r.bench.ibov} /></span>}{r.bench.cdi != null && <span>CDI <Ret v={r.bench.cdi} /></span>}</p>}
        {ranked.length ? <ol className="rows rank">{ranked.map(row)}</ol>
          : <p className="muted pad">{boot.today < s.start_date ? `O ranking começa em ${s.start_date.split('-').reverse().join('/')}.` : 'Ninguém na disputa ainda.'}</p>}
        {training.length > 0 && <><h2>Fora da disputa</h2><p className="muted small">Só treinam ou não pagaram até o dia {s.fee_day}. Em ordem alfabética.</p><ul className="rows rank">{training.map(row)}</ul></>}
      </>}
    </section>
  )
}
