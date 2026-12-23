import { useEffect, useState } from 'react'
import { Link } from 'react-router-dom'
import { rpc } from '../lib/api'
import { APP_VERSION } from '../lib/updates'
import { Rehearsal } from '../components/Path'
import { HowItWorks, opensOn, Story } from '../components/Legend'

// Mostrado enquanto as regras reais não chegam do banco.
const RULES = { start_date: '2027-01-01', end_date: '2027-12-31', initial_capital: 100000, monthly_fee: 10, fee_day: 10, monthly_split: [50, 25, 10], annual_split: [50, 20, 15, 10, 5] }

export default function Welcome() {
  const [rules, setRules] = useState(RULES)
  useEffect(() => { rpc('public_info').then(setRules).catch(() => {}) }, [])
  return (
    <main className="home">
      <Story>
        <h1>Torneio Aker</h1>
        <p className="lead">Os Leões do Horizonte</p>
        <p className="motto">Entre o ontem e o amanhã.</p>
        <div className="cta"><Link className="primary" to="/cadastro">Quero participar</Link><Link className="link" to="/entrar">Já tenho cadastro</Link></div>
      </Story>
      {rules.rehearsal && <section className="legend"><Rehearsal /></section>}
      <HowItWorks rules={rules} />
      <section className="legend last"><h2>O horizonte está aberto</h2><p>{rules.rehearsal ? 'O torneio oficial vai de 01/01/2027 a 31/12/2027' : opensOn(rules)}. Faça seu cadastro e o organizador libera a sua entrada.</p>
        <div className="cta"><Link className="primary" to="/cadastro">Quero participar</Link><Link className="link" to="/entrar">Já tenho cadastro</Link></div><p className="version">Versão {APP_VERSION}</p></section>
    </main>
  )
}
