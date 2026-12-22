import { Link } from 'react-router-dom'
import { useRpc } from '../lib/api'
import { brl, monthName } from '../lib/format'
import { titleOf } from '../lib/aker'
import { Ret, State } from '../components/ui'
import Avatar from '../components/Avatar'
import { usePhotos } from '../lib/photos'
import { HowItWorks, Story } from '../components/Legend'

const daysTo = (from, to) => Math.round((Date.parse(to) - Date.parse(from)) / 864e5)

export default function Home({ boot }) {
  const q = useRpc('home')
  const { me, settings: s, today } = boot
  const d = q.data
  const photos = usePhotos(d?.players)
  const wait = daysTo(today, s.start_date)
  const first = me.name.split(' ')[0]
  return (
    <div className="home inside">
      <section>
        <h1>Olá, {first}</h1>
        {boot.pending > 0 && <Link className="notice call" to="/master">{boot.pending === 1 ? '1 cadastro aguarda' : `${boot.pending} cadastros aguardam`} sua liberação</Link>}
        {boot.unread > 0 && <Link className="notice call" to="/chat">{boot.unread === 1 ? '1 mensagem nova' : `${boot.unread} mensagens novas`}</Link>}
        {!d ? <State q={q} /> : <>
          {wait > 0 ? <p className="now">O sol nasce em <b>{wait} {wait === 1 ? 'dia' : 'dias'}</b>. Aproveite para preparar seu perfil.</p>
            : d.mine ? <p className="now">Você está em <b>{d.mine.position}º de {d.mine.players}</b> na travessia de {monthName(today)}, com <Ret v={d.mine.ret} /> e {brl(d.mine.equity)}.</p>
              : today > s.end_date ? <p className="now">A travessia terminou. Veja quem chegou ao Grande Horizonte.</p> : <p className="now">Acompanhe a travessia de {monthName(today)}.</p>}
          <div className="cta row">{me.plays && <Link className="primary" to="/carteira">Minha carteira</Link>}<Link className="primary" to={d.has_bio ? `/p/${me.id}` : '/perfil'}>{d.has_bio ? 'Meu perfil' : 'Criar meu perfil'}</Link></div>
        </>}
      </section>
      {d?.winners.length > 0 && <section><h2>Travessia de {monthName(d.last_month)}</h2>
        <ul className="rows">{d.winners.map((w) => <li key={w.id}><Link to={`/p/${w.id}`}><span><b>{w.name}</b><small>{titleOf('month', w.place)}</small></span><span className="end">{w.place}º</span></Link></li>)}</ul></section>}
      {d && <section><h2>Os leões</h2>
        <ul className="pride">{d.players.map((p) => <li key={p.id}><Link to={`/p/${p.id}`}><Avatar name={p.name} src={photos[p.id]} size={64} /><b>{p.name}</b>{p.motto && <small>{p.motto}</small>}</Link></li>)}</ul></section>}
      <Story><h2>A lenda de Aker</h2><p className="motto">Entre o ontem e o amanhã.</p></Story>
      <HowItWorks rules={s} />
    </div>
  )
}
