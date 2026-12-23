import { Link } from 'react-router-dom'
import { useRpc } from '../lib/api'
import { brl, dayShort, int, monthName, stamp } from '../lib/format'
import { titleOf } from '../lib/aker'
import { Ret, State } from '../components/ui'
import Avatar from '../components/Avatar'
import { usePhotos } from '../lib/photos'
import FirstSteps, { Carry, Rehearsal } from '../components/Path'
import { HowItWorks, Story } from '../components/Legend'

const daysTo = (from, to) => Math.round((Date.parse(to) - Date.parse(from)) / 864e5)

// diferença entre rentabilidades, em pontos percentuais
const pp = (v) => `${Math.max(0.01, v * 100).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })} p.p.`

export default function Home({ boot, onChange }) {
  const q = useRpc('home')
  const { me, settings: s, today } = boot
  const d = q.data
  const photos = usePhotos(d?.players)
  const wait = daysTo(today, s.start_date)
  const m = d?.mine, near = d?.near
  const left = daysTo(today, new Date(Date.UTC(+today.slice(0, 4), +today.slice(5, 7), 0)).toISOString().slice(0, 10))
  const when = d?.day && (d.day.date === today ? 'Hoje' : `Pregão de ${dayShort(d.day.date)}`)
  const own = d?.day?.rows.find((x) => x.id === me.id)
  const rivals = d?.day?.rows.filter((x) => !x.training) ?? []
  const up = rivals.filter((x) => x.ret > 0.00005).slice(0, 3), down = rivals.filter((x) => x.ret < -0.00005).slice(-3)
  const first = me.name.split(' ')[0]
  return (
    <div className="home inside">
      <section>
        <h1>Olá, {first}</h1>
        {boot.pending > 0 && <Link className="notice call" to="/master">{boot.pending === 1 ? '1 cadastro aguarda' : `${boot.pending} cadastros aguardam`} sua liberação</Link>}
        {boot.unread > 0 && <Link className="notice call" to="/chat">{boot.unread === 1 ? '1 mensagem nova' : `${boot.unread} mensagens novas`}</Link>}
        {boot.rehearsal && <Rehearsal />}
        {boot.rehearsal && me.plays && <Carry boot={boot} onChange={onChange} />}
        {!d ? <State q={q} /> : <>
          {wait > 0 ? <p className="now">O sol nasce em <b>{wait} {wait === 1 ? 'dia' : 'dias'}</b>. Aproveite para preparar seu perfil.</p>
            : m ? <p className="now">{m.position ? <>Você está em <b>{m.position}º de {m.players}</b> na travessia de {monthName(today)}</> : <>Você está <b>{me.goal === 'treino' ? 'em modo treino' : 'fora da disputa'}</b> na travessia de {monthName(today)}</>}, com <Ret v={m.ret} /> e {brl(m.equity)}.</p>
              : today > s.end_date ? <p className="now">A travessia terminou. Veja quem chegou ao Grande Horizonte.</p> : <p className="now">Acompanhe a travessia de {monthName(today)}.</p>}
          {near && <p>{near.ahead ? <>Faltam <b>{pp(near.gap)}</b> para alcançar <Link to={`/p/${near.id}`}>{near.name}</Link>.</> : <>Você lidera. <Link to={`/p/${near.id}`}>{near.name}</Link> está <b>{pp(near.gap)}</b> atrás.</>}</p>}
          {m && <dl className="today">
            <div><dt>Ibovespa no mês</dt><dd>{d.bench?.ibov != null ? <Ret v={d.bench.ibov} /> : 'Sem dados'}</dd></div><div><dt>CDI no mês</dt><dd>{d.bench?.cdi != null ? <Ret v={d.bench.cdi} /> : 'Sem dados'}</dd></div>
            <div><dt>Fim da travessia</dt><dd>{left === 0 ? 'Hoje' : left === 1 ? 'Amanhã' : `Em ${left} dias`}</dd></div>{own && <div><dt>{when}, você</dt><dd><Ret v={own.ret} /></dd></div>}</dl>}
          <div className="cta row">{me.plays && <Link className="primary" to="/carteira">Minha carteira</Link>}<Link className="primary" to={d.has_bio ? `/p/${me.id}` : '/perfil'}>{d.has_bio ? 'Meu perfil' : 'Criar meu perfil'}</Link></div>
        </>}
      </section>
      {d && <FirstSteps boot={boot} d={d} onChange={async () => { await onChange(); await q.reload() }} />}
      {d?.day && <section><h2>{when} na disputa</h2>
        {up.length + down.length ? <ul className="rows">{[...up, ...down].map((x) => <li key={x.id}><Link to={`/p/${x.id}`}><span><b>{x.name}</b><small>{x === up[0] ? 'Maior alta' : x === down.at(-1) ? 'Maior queda' : x.ret > 0 ? 'Subiu' : 'Caiu'}</small></span><span className="end"><Ret v={x.ret} /></span></Link></li>)}</ul>
          : <p className="muted">Ninguém subiu nem caiu até agora.</p>}
        <Link className="link" to="/ranking">Ver o ranking</Link></section>}
      {d?.trades.length > 0 && <section><h2>Últimas operações</h2>
        <ul className="rows">{d.trades.map((t) => <li key={t.id}><Link to={`/p/${t.user_id}`}><span><b>{t.name}</b><small>{t.side === 'buy' ? 'comprou' : 'vendeu'} {int(t.qty)} {t.ticker} a {brl(t.price)}</small></span><span className="end"><small>{stamp(t.traded_at)}</small></span></Link></li>)}</ul>
        <Link className="link" to="/operacoes">Ver todas</Link></section>}
      {d?.winners.length > 0 && <section><h2>Travessia de {monthName(d.last_month)}</h2>
        <ul className="rows">{d.winners.map((w) => <li key={w.id}><Link to={`/p/${w.id}`}><span><b>{w.name}</b><small>{titleOf('month', w.place)}</small></span><span className="end">{w.place}º</span></Link></li>)}</ul></section>}
      {d && <section><h2>Os leões</h2>
        <ul className="pride">{d.players.map((p) => <li key={p.id}><Link to={`/p/${p.id}`}><Avatar name={p.name} src={photos[p.id]} size={64} /><b>{p.name}</b>{p.motto && <small>{p.motto}</small>}</Link></li>)}</ul></section>}
      <section><Link className="link" to="/lenda">Reler a lenda de Aker e como funciona o torneio</Link></section>
    </div>
  )
}

export const Lore = ({ boot }) => (
  <div className="home inside">
    <Story><h1>A lenda de Aker</h1><p className="motto">Entre o ontem e o amanhã.</p></Story>
    <HowItWorks rules={boot.settings} />
  </div>
)
