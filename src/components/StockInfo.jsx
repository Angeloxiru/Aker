import { useEffect, useState } from 'react'
import { fn } from '../lib/api'
import { brl, day } from '../lib/format'
import Chart from './Chart'
import { Ret, Segments } from './ui'

const PERIODS = [['1', '1 mês'], ['6', '6 meses'], ['12', '1 ano'], ['60', '5 anos']]
const LINE = [['price', 'Fechamento', 'var(--sun)']]
const dec = (v, n = 2) => v.toLocaleString('pt-BR', { minimumFractionDigits: n, maximumFractionDigits: n })
const back = (iso, months) => { const d = new Date(iso + 'T12:00:00Z'); d.setUTCMonth(d.getUTCMonth() - months); return d.toISOString().slice(0, 10) }
const perc = (v) => (v == null ? null : `${dec(v * 100, 1)}%`)

export default function StockInfo({ ticker, price, today }) {
  const [state, setState] = useState({})
  const [period, setPeriod] = useState('12')
  useEffect(() => {
    let on = true
    setState({})
    fn('ficha', { ticker }).then((d) => on && setState({ d }), (e) => on && setState({ error: e.message }))
    return () => { on = false }
  }, [ticker])
  const { d, error } = state
  if (error) return <p className="muted small info">{error}</p>
  if (!d) return <p className="muted small info">Buscando os indicadores…</p>

  // o último ponto é sempre o preço que aparece na tela
  const all = [...d.hist.filter(([x]) => x < today), [today, price]].map(([date, p]) => ({ date, price: p }))
  const options = PERIODS.filter(([m], i) => i === 0 || all[0].date <= back(today, PERIODS[i - 1][0]))
  const chosen = options.some(([m]) => m === period) ? period : options.at(-1)[0]
  const from = back(today, Number(chosen))
  // em 5 anos, um ponto por semana do começo ao fim: misturar dias e semanas esticaria o último ano
  const daily = d.hist.length - 252
  const data = all.filter((x, i) => x.date >= from && (chosen !== '60' || i < daily || i === all.length - 1 || (i - daily) % 5 === 0))
  const rows = [
    ['DY', 'Dividendos em 12 meses', perc(d.div12 / price)],
    ['P/L', 'Preço / lucro', d.eps == null ? null : d.eps > 0 ? dec(price / d.eps, 1) : 'Prejuízo'],
    ['P/VP', 'Preço / patrimônio', d.bvps == null ? null : d.bvps > 0 ? dec(price / d.bvps) : 'Negativo'],
    ['Dív. líq./EBITDA', d.debt < 0 ? 'Mais caixa que dívida' : 'Anos para quitar', d.debt == null ? null : dec(d.debt, 1)],
    ['Margem bruta', 'Sobra após os custos', perc(d.gross)],
    ['Margem líquida', 'Lucro sobre a receita', perc(d.net)]
  ]
  return (
    <div className="info">
      {data.length > 1 && <>
        <Segments label="Período do gráfico" value={chosen} onChange={setPeriod} options={options} />
        <p className="muted small">No período: <Ret v={price / data[0].price - 1} /></p>
        <Chart data={data} lines={LINE} label={`Preço de ${ticker}.`} axis={(v) => dec(v)} /></>}
      <dl className="facts">{rows.map(([k, about, v]) => <div key={k}><dt>{k}</dt><dd>{v ?? <span className="muted">Sem dados</span>}</dd><small>{about}</small></div>)}</dl>
      <details className="small"><summary>Como ler estes números</summary>
        <p>{d.ref ? `Balanço de ${day(d.ref)}, somando os últimos 12 meses. ` : ''}Dividendos sem descontar imposto: {brl(d.div12)} por ação. O gráfico não inclui dividendos.</p>
        {d.usd && <p>A fonte informa o balanço desta empresa em dólar. P/L e P/VP foram convertidos, e a dívida pode usar parte do balanço anual. Os três são aproximados.</p>}
        <p>A dívida não inclui aluguéis. Bancos e seguradoras não têm margem bruta nem EBITDA. Fonte: Yahoo Finance. Outros sites podem fazer a conta de outro jeito. Não é recomendação de compra.</p></details>
    </div>
  )
}
