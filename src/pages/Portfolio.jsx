import { Link, useParams } from 'react-router-dom'
import { rpc, useRpc } from '../lib/api'
import { brl, day, int, stamp, time } from '../lib/format'
import { Ret, State, useAction } from '../components/ui'
import Chart from '../components/Chart'

const KIND = { aporte: 'Capital inicial', compra: 'Compra', venda: 'Venda', cdi: 'CDI', provento: 'Provento', fracao: 'Fração', ajuste: 'Ajuste' }
const STATUS = { filled: 'Executada', rejected: 'Recusada', canceled: 'Cancelada', expired: 'Expirada' }

export default function Portfolio({ boot }) {
  const { id } = useParams()
  const mine = !id || id === boot.me.id
  const q = useRpc('portfolio', { p_user: id || boot.me.id })
  const [busy, run] = useAction()
  const p = q.data
  if (!p) return <State q={q} />
  const invested = p.equity - p.cash
  return (
    <>
      <section className="hero">
        <h1>{mine ? 'Minha carteira' : <Link to={`/p/${p.id}`}>{p.name}</Link>}</h1>
        <p className="figure">{brl(p.equity)}</p>
        <dl><div><dt>No mês</dt><dd><Ret v={p.month_ret} /></dd></div><div><dt>No torneio</dt><dd><Ret v={p.year_ret} /></dd></div>
          <div><dt>Em ações</dt><dd>{brl(invested)}</dd></div><div><dt>Caixa, rendendo CDI</dt><dd>{brl(p.cash)}</dd></div></dl>
      </section>
      {p.series.length > 1 && <Chart data={p.series} />}

      <section>
        <h2>Ações</h2>
        {p.positions.length ? <ul className="rows">{p.positions.map((x) => {
          const inner = <><span><b>{x.ticker}</b><small>{int(x.qty)} a {brl(x.avg_cost)}</small></span>
            <span className="end">{brl(x.qty * x.price)}<small>{brl(x.price)} às {time(x.market_time)} <Ret v={x.price / x.avg_cost - 1} /></small></span></>
          return <li key={x.ticker}>{mine && boot.me.plays ? <Link to={`/ordem/${x.ticker}`}>{inner}</Link> : <div>{inner}</div>}</li>
        })}</ul> : <p className="muted pad">Nenhuma ação na carteira. {mine && boot.me.plays && <Link to="/ordem">Enviar a primeira ordem</Link>}</p>}
      </section>

      {p.orders.length > 0 && <section>
        <h2>Ordens recentes</h2>
        <ul className="rows">{p.orders.map((o) => <li key={o.id}><div>
          <span><b>{o.side === 'buy' ? 'Compra' : 'Venda'} {int(o.qty)} {o.ticker}</b>
            <small>{o.kind === 'limit' ? `Limite ${brl(o.limit_price)}` : 'A mercado'}, enviada {stamp(o.created_at)}</small></span>
          <span className="end">{o.status !== 'open' ? STATUS[o.status] : o.cancel_requested_at ? 'Cancelando' : o.scheduled ? 'Agendada' : 'Aguardando'}
            <small>{o.scheduled && `para ${stamp(o.valid_from)}${o.note ? '. ' : ' '}`}{o.note && `${o.note} `}{mine && o.status === 'open' && (o.kind === 'limit' || o.scheduled) && !o.cancel_requested_at &&
              <button className="link" disabled={busy} onClick={() => run(async () => { await rpc('cancel_order', { p_id: o.id }); await q.reload() }, o.scheduled ? 'Ordem cancelada.' : 'Cancelamento pedido.')}>Cancelar</button>}</small></span>
        </div></li>)}</ul>
      </section>}

      <section>
        <h2>Extrato</h2>
        <ul className="rows">{p.ledger.map((l) => <li key={l.id}><div>
          <span>{KIND[l.kind]}<small>{day(l.date)}{l.kind !== 'aporte' && l.detail ? `, ${l.detail}` : ''}</small></span><span className="end">{brl(l.amount)}</span></div></li>)}</ul>
      </section>
    </>
  )
}
