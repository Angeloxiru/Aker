import { useCallback, useEffect, useState } from 'react'
import { Navigate, NavLink, Route, Routes, useLocation } from 'react-router-dom'
import { configured, rpc, supabase } from './lib/api'
import { syncPush } from './lib/push'
import { APP_VERSION, applyUpdate, justUpdated, routeChanged, watchUpdates } from './lib/updates'
import { Mark, toast, Toaster } from './components/ui'
import InstallPrompt from './components/InstallPrompt'
import Auth, { Waiting } from './pages/Auth'
import Welcome from './pages/Welcome'
import Home, { Lore } from './pages/Home'
import { EditProfile, Profile } from './pages/Profile'
import Portfolio from './pages/Portfolio'
import Order from './pages/Order'
import Ranking from './pages/Ranking'
import { day, stamp } from './lib/format'
import Feed from './pages/Feed'
import More from './pages/More'
import Admin from './pages/Admin'
import { ChatList, Thread } from './pages/Messages'

const LINKS = [['/', 'Início'], ['/carteira', 'Carteira'], ['/ordem', 'Ordem'], ['/ranking', 'Ranking'], ['/operacoes', 'Operações'], ['/chat', 'Chat'], ['/mais', 'Mais']]

function MarketStatus({ market, start, today }) {
  const text = today < start ? `Começa em ${day(start)}` : market.open ? `Pregão aberto até ${market.closes_at}` : market.next_open ? `Abre ${stamp(market.next_open)}` : 'Pregão fechado'
  return <span className="market"><i className={market.open ? 'on' : ''} />{text}</span>
}

export default function App() {
  const [session, setSession] = useState(undefined)
  const [boot, setBoot] = useState(null)
  const [error, setError] = useState(null)
  const [update, setUpdate] = useState(null)
  const { pathname } = useLocation()

  useEffect(() => { window.scrollTo(0, 0); routeChanged() }, [pathname])
  useEffect(() => {
    const v = justUpdated()
    if (v) toast(`Aker atualizado para a versão ${v}.`)
    return watchUpdates(setUpdate)
  }, [])
  useEffect(() => {
    if (!configured) return
    const { data } = supabase.auth.onAuthStateChange((_e, s) => setSession(s))
    return () => data.subscription.unsubscribe()
  }, [])

  const uid = session?.user?.id
  const reload = useCallback(async () => {
    if (!uid) return
    try { const b = await rpc('boot'); setBoot(b); setError(null); return b } catch (e) { setError(e.message) }
  }, [uid])
  useEffect(() => {
    setBoot(null)
    reload()
    const id = setInterval(() => document.visibilityState === 'visible' && reload(), 60000)
    return () => clearInterval(id)
  }, [reload])

  const approved = boot?.me.status === 'approved'
  useEffect(() => { if (approved) syncPush().catch(() => {}) }, [approved, uid])

  let page
  if (!configured) page = <Center title="Quase lá">O app ainda não foi ligado ao banco de dados. Siga o passo a passo do README.</Center>
  else if (session === undefined) page = <Center />
  else if (!session) page = (
    <Routes>
      <Route path="/entrar" element={<Auth key="in" />} />
      <Route path="/cadastro" element={<Auth key="up" signup />} />
      <Route path="*" element={<Welcome />} />
    </Routes>
  )
  else if (!boot) page = <Center title={error && 'Não foi possível carregar'}>{error && <>{error} <button className="link" onClick={reload}>Tentar de novo</button></>}</Center>
  else if (boot.me.status !== 'approved') page = <Waiting me={boot.me} organizer={boot.organizer} onCheck={async () => { const b = await reload(); toast(!b ? 'Sem conexão. Tente de novo.' : b.me.status === 'pending' ? 'Ainda não foi liberado. O organizador já recebeu seu pedido.' : 'Cadastro liberado. Boa travessia!', !b) }} />
  else page = (
    <div className="shell">
      <header>
        <NavLink to="/" className="brand" aria-label="Torneio Aker, início"><Mark width={58} /><b>Aker</b><small className="version">v{APP_VERSION}</small></NavLink>
        <MarketStatus market={boot.market} start={boot.settings.start_date} today={boot.today} />
      </header>
      <nav>{LINKS.map(([to, label]) => <NavLink key={to} to={to} end={to === '/'}>{label}{(to === '/chat' ? boot.unread > 0 || boot.room : to === '/mais' && boot.pending > 0) && <i className="dot" role="img" aria-label="há novidades" />}</NavLink>)}</nav>
      <main>
        <Routes>
          <Route path="/" element={<Home boot={boot} onChange={reload} />} />
          <Route path="/carteira" element={<Portfolio boot={boot} />} />
          <Route path="/p/:id" element={<Profile key={pathname} boot={boot} />} />
          <Route path="/p/:id/carteira" element={<Portfolio boot={boot} />} />
          <Route path="/perfil" element={<EditProfile boot={boot} />} />
          <Route path="/ordem/:ticker?" element={<Order boot={boot} />} />
          <Route path="/ranking" element={<Ranking boot={boot} />} />
          <Route path="/operacoes" element={<Feed boot={boot} />} />
          <Route path="/chat" element={<ChatList />} />
          <Route path="/chat/:id" element={<Thread key={pathname} boot={boot} onRead={reload} />} />
          <Route path="/lenda" element={<Lore boot={boot} />} />
          <Route path="/mais" element={<More boot={boot} onChange={reload} />} />
          {boot.me.is_master && <Route path="/master" element={<Admin boot={boot} onChange={reload} />} />}
          <Route path="*" element={<Navigate to="/" replace />} />
        </Routes>
      </main>
    </div>
  )
  return (
    <>
      {update && <div className="update">Nova versão disponível <button className="link" onClick={() => applyUpdate()}>Atualizar</button></div>}
      {page}
      <InstallPrompt />
      <Toaster />
    </>
  )
}

const Center = ({ title, children }) => <div className="gate"><Mark width={150} />{title && <h1>{title}</h1>}<p>{children}</p></div>
