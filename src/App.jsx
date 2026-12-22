import { useCallback, useEffect, useState } from 'react'
import { Navigate, NavLink, Route, Routes, useLocation } from 'react-router-dom'
import { configured, rpc, supabase } from './lib/api'
import { syncPush } from './lib/push'
import { applyUpdate, ensureLatestVersion } from './lib/updates'
import { Mark, Toaster } from './components/ui'
import InstallPrompt from './components/InstallPrompt'
import Auth, { Waiting } from './pages/Auth'
import Welcome from './pages/Welcome'
import Home from './pages/Home'
import { EditProfile, Profile } from './pages/Profile'
import Portfolio from './pages/Portfolio'
import Order from './pages/Order'
import Ranking from './pages/Ranking'
import Feed from './pages/Feed'
import More from './pages/More'
import Admin from './pages/Admin'

const LINKS = [['/', 'Início'], ['/carteira', 'Carteira'], ['/ordem', 'Ordem'], ['/ranking', 'Ranking'], ['/operacoes', 'Operações'], ['/mais', 'Mais']]

function MarketStatus({ market }) {
  const text = market.open ? `Pregão aberto até ${market.closes_at}` : market.holiday && !market.session ? `Sem pregão: ${market.holiday}` : 'Pregão fechado'
  return <span className="market"><i className={market.open ? 'on' : ''} />{text}</span>
}

export default function App() {
  const [session, setSession] = useState(undefined)
  const [boot, setBoot] = useState(null)
  const [error, setError] = useState(null)
  const [update, setUpdate] = useState(null)
  const { pathname } = useLocation()

  useEffect(() => { window.scrollTo(0, 0) }, [pathname])
  useEffect(() => {
    const check = () => document.visibilityState === 'visible' && ensureLatestVersion(setUpdate)
    check()
    document.addEventListener('visibilitychange', check)
    return () => document.removeEventListener('visibilitychange', check)
  }, [])
  useEffect(() => {
    if (!configured) return
    const { data } = supabase.auth.onAuthStateChange((_e, s) => setSession(s))
    return () => data.subscription.unsubscribe()
  }, [])

  const uid = session?.user?.id
  const reload = useCallback(async () => {
    if (!uid) return
    try { setBoot(await rpc('boot')); setError(null) } catch (e) { setError(e.message) }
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
  else if (boot.me.status !== 'approved') page = <Waiting me={boot.me} onCheck={reload} />
  else page = (
    <div className="shell">
      <header>
        <NavLink to="/" className="brand" aria-label="Torneio Aker, início"><Mark width={58} /><b>Aker</b></NavLink>
        <MarketStatus market={boot.market} />
      </header>
      <nav>{LINKS.map(([to, label]) => <NavLink key={to} to={to} end={to === '/'}>{label}</NavLink>)}</nav>
      <main>
        <Routes>
          <Route path="/" element={<Home boot={boot} />} />
          <Route path="/carteira" element={<Portfolio boot={boot} />} />
          <Route path="/p/:id" element={<Profile key={pathname} boot={boot} />} />
          <Route path="/p/:id/carteira" element={<Portfolio boot={boot} />} />
          <Route path="/perfil" element={<EditProfile boot={boot} />} />
          <Route path="/ordem/:ticker?" element={<Order boot={boot} />} />
          <Route path="/ranking" element={<Ranking boot={boot} />} />
          <Route path="/operacoes" element={<Feed boot={boot} />} />
          <Route path="/mais" element={<More boot={boot} />} />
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
