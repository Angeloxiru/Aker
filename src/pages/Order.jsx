import { useRef, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import { fn, rpc, useRpc } from '../lib/api'
import { brl, int, num, stamp } from '../lib/format'
import { Ret, Segments, State, toast, useAction } from '../components/ui'
import StockInfo from '../components/StockInfo'

export default function Order({ boot }) {
  const { ticker } = useParams()
  const go = useNavigate()
  const list = useRpc('list_assets')
  const mine = useRpc('portfolio', { p_user: boot.me.id })
  const [search, setSearch] = useState('')
  const [side, setSide] = useState('buy')
  const [kind, setKind] = useState('market')
  const [qty, setQty] = useState('')
  const [limit, setLimit] = useState('')
  const [busy, run] = useAction()
  const form = useRef(null)

  const open = async (t) => {
    const ok = await run(async () => { await fn('cotacao', { ticker: t }); await list.reload() })
    if (ok || list.data?.find((x) => x.ticker === t)?.price) go(`/ordem/${t}`)
  }

  if (!boot.me.plays) return <p className="muted pad">Sua conta é só de administração e não envia ordens.</p>
  if (!list.data) return <State q={list} />

  if (!ticker) {
    const s = search.trim().toUpperCase()
    const plain = (t) => t.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toUpperCase()
    const found = list.data.filter((a) => a.ticker.includes(s) || plain(a.name).includes(plain(s)))
    const exact = found.some((a) => a.ticker === s)
    return (
      <section>
        <h1>Escolha a ação</h1>
        <form onSubmit={(e) => { e.preventDefault(); if (s) open(exact || found.length !== 1 ? s : found[0].ticker) }}>
          <label>Código ou nome<input value={search} onChange={(e) => setSearch(e.target.value)} placeholder="PETR4" autoCapitalize="characters" autoComplete="off" /></label>
          {s.length >= 5 && !exact && <button className="primary" disabled={busy}>Buscar {s} na B3</button>}
        </form>
        {!found.length && <p className="muted pad">Nenhuma ação encontrada na lista. Digite o código completo, como PETR4, para buscar na B3.</p>}
        <ul className="rows">{found.map((a) => <li key={a.ticker}><button disabled={busy} onClick={() => open(a.ticker)}>
          <span><b>{a.ticker}</b><small>{a.name}</small></span>
          <span className="end">{a.price && <>{brl(a.price)}<small>{a.prev_close && <Ret v={a.price / a.prev_close - 1} />}</small></>}</span></button></li>)}</ul>
      </section>
    )
  }

  const a = list.data.find((x) => x.ticker === ticker)
  if (!a?.price) return <p className="muted pad">Sem cotação para {ticker}. <button className="link" onClick={() => go('/ordem')}>Escolher outra</button></p>
  const opens = !boot.market.open && boot.market.next_open
  const blocked = a.blocked && side === 'buy'
  const have = mine.data?.positions.find((x) => x.ticker === ticker)?.qty ?? 0
  const n = num(qty), px = kind === 'limit' ? num(limit) : a.price
  const total = n > 0 && px > 0 ? n * px : 0
  const submit = async (e) => {
    e.preventDefault()
    if (!Number.isInteger(n) || n < 1) return toast('Informe uma quantidade inteira.', true)
    if (kind === 'limit' && !(px > 0)) return toast('Informe o preço limite.', true)
    const ok = await run(() => rpc('place_order', { p_ticker: ticker, p_side: side, p_kind: kind, p_qty: n, p_limit: kind === 'limit' ? px : null }),
      opens ? `Ordem agendada para ${stamp(opens)}.` : 'Ordem enviada. O preço será o que a bolsa formar a partir de agora.')
    if (ok) go('/carteira')
  }
  return (
    <section>
      <button className="link" onClick={() => go('/ordem')}>Trocar ação</button>
      <div className="hero"><h1>{a.ticker} <small>{a.name}</small></h1><p className="figure">{brl(a.price)}</p>
        <p className="muted small">Preço de {stamp(a.market_time)}{a.prev_close && <>, <Ret v={a.price / a.prev_close - 1} /> no dia</>}. Já pode ter mudado.</p>
        <button type="button" className="link" onClick={() => form.current.scrollIntoView({ behavior: 'smooth' })}>Ir para a ordem</button></div>
      <StockInfo ticker={ticker} price={a.price} today={boot.today} />
      <form ref={form} onSubmit={submit}>
        <Segments label="Compra ou venda" value={side} onChange={setSide} options={[['buy', 'Comprar'], ['sell', 'Vender']]} />
        <Segments label="Tipo de ordem" value={kind} onChange={setKind} options={[['market', 'A mercado'], ['limit', 'Com limite']]} />
        <label>Quantidade<input inputMode="numeric" value={qty} onChange={(e) => setQty(e.target.value)} placeholder="0" />
          <small>{side === 'buy' ? `Caixa: ${mine.data ? brl(mine.data.cash) : '…'}` : `Você tem ${int(have)}`}</small></label>
        {kind === 'limit' && <label>{side === 'buy' ? 'Pagar no máximo' : 'Receber no mínimo'}<input inputMode="decimal" value={limit} onChange={(e) => setLimit(e.target.value)} placeholder="0,00" /></label>}
        <p className="total"><span>Total estimado</span><b>{brl(total)}</b></p>
        {blocked && <p className="notice">{a.suspended ? `${ticker} foi suspensa para compra. Quem já tem pode vender.` : `${ticker} negocia menos de ${brl(boot.settings.min_turnover)} por dia e não está liberada para compra.`}</p>}
        <button className="primary" disabled={busy || blocked || !(boot.market.open || opens)}>{boot.market.open ? 'Enviar' : opens ? 'Agendar' : 'Torneio sem mais pregões para'} {side === 'buy' ? 'compra' : 'venda'}</button>
        {opens && <p className="notice">O pregão está fechado. A ordem fica salva e entra na abertura, {stamp(opens)}. Você pode cancelar até lá.</p>}
        <p className="muted small">{opens ? 'O preço será o primeiro que a bolsa formar depois da abertura e pode ser bem diferente do mostrado acima. Se o caixa não bastar, compra o que couber.' + (kind === 'limit' ? ' Com limite, vale até executar ou ser cancelada.' : '')
          : kind === 'market'
          ? `A ordem espera ${boot.settings.order_delay_minutes} minutos ou um pouco mais e sai pelo primeiro preço que a bolsa formar depois do envio, não pelo preço acima. Não pode ser cancelada.`
          : `Vale até executar ou ser cancelada. Só considera preços formados depois do envio, com espera mínima de ${boot.settings.order_delay_minutes} minutos.`}</p>
      </form>
    </section>
  )
}
