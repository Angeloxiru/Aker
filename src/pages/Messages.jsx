import { useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { useRpc } from '../lib/api'
import { stamp } from '../lib/format'
import { usePhotos } from '../lib/photos'
import { State } from '../components/ui'
import Avatar from '../components/Avatar'
import Chat from '../components/Chat'

const cut = (t) => (t.length > 60 ? t.slice(0, 60) + '…' : t)

export function ChatList() {
  const q = useRpc('chat_list')
  const photos = usePhotos(q.data?.people)
  const d = q.data
  return (
    <section><h1>Chat</h1>
      {!d ? <State q={q} /> : <>
        <ul className="rows"><li><Link to="/chat/sala"><span><b>Todos os leões</b><small>{d.room ? `${d.room.name}: ${cut(d.room.body)}` : 'A sala aberta a todos os participantes'}</small></span>
          <span className="end">{d.room_unread && <b className="new">Novas</b>}{d.room && <small>{stamp(d.room.at)}</small>}</span></Link></li></ul>
        <h2>Conversas privadas</h2>
        <ul className="rows people">{d.people.map((p) => <li key={p.id}><Link to={`/chat/${p.id}`}><Avatar name={p.name} src={photos[p.id]} size={44} />
          <span><b>{p.name}</b><small>{p.body ? `${p.mine ? 'Você: ' : ''}${cut(p.body)}` : p.status === 'pending' ? 'Aguardando liberação' : p.master ? 'Organizador' : 'Iniciar conversa'}</small></span>
          <span className="end">{p.unread > 0 && <b className="new">{p.unread} {p.unread === 1 ? 'nova' : 'novas'}</b>}{p.at && <small>{stamp(p.at)}</small>}</span></Link></li>)}</ul></>}
    </section>
  )
}

export function Thread({ boot, onRead }) {
  const { id } = useParams()
  const room = id === 'sala'
  const [info, setInfo] = useState(null)
  return (
    <section><Link className="link" to="/chat">Todas as conversas</Link>
      <h1>{room ? 'Todos os leões' : info?.name ?? 'Conversa'}</h1>
      <p className="muted small">{room ? 'Todos os participantes leem esta sala. As mensagens somem depois de 90 dias.'
        : info?.status === 'pending' ? <>Ainda não foi liberado. <Link to="/master">Abrir Pessoas</Link></>
          : info?.master ? 'Organizador do torneio. A conversa é privada.' : 'A conversa é privada.'}</p>
      <Chat user={room ? null : id} me={boot.me} settings={boot.settings} onRead={onRead} onInfo={setInfo} /></section>
  )
}
