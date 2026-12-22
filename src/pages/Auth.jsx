import { useState } from 'react'
import { Link } from 'react-router-dom'
import { supabase } from '../lib/api'
import { Mark, useAction } from '../components/ui'
import Chat from '../components/Chat'

const ERRORS = {
  'Invalid login credentials': 'E-mail ou senha incorretos.',
  'User already registered': 'Este e-mail já tem cadastro. Use Entrar.',
  'Email not confirmed': 'Confirme seu e-mail pelo link que você recebeu.'
}
const check = ({ data, error }) => { if (error) throw new Error(ERRORS[error.message] || error.message); return data }

export default function Auth({ signup = false }) {
  const [sent, setSent] = useState(false)
  const [busy, run] = useAction()
  const submit = (e) => {
    e.preventDefault()
    const f = Object.fromEntries(new FormData(e.target))
    run(async () => {
      if (!signup) return check(await supabase.auth.signInWithPassword({ email: f.email, password: f.password }))
      const data = check(await supabase.auth.signUp({ email: f.email, password: f.password, options: { data: { name: f.name.trim(), invited_by: f.invited_by.trim() } } }))
      if (!data.session) setSent(true)
    })
  }
  return (
    <div className="gate">
      <Link to="/" aria-label="Conhecer o torneio"><Mark width={210} /></Link>
      <h1>{signup ? 'Entre para o torneio' : 'Torneio Aker'}</h1>
      <p className="motto">Entre o ontem e o amanhã.</p>
      {sent ? <p>Enviamos um link para o seu e-mail. Confirme e volte para entrar.</p> : (
        <form onSubmit={submit}>
          {signup && <label>Nome<input name="name" required minLength={2} maxLength={40} autoComplete="name" /></label>}
          {signup && <label>Quem te convidou?<input name="invited_by" required minLength={2} maxLength={60} autoComplete="off" /></label>}
          <label>E-mail<input name="email" type="email" required autoComplete="email" /></label>
          <label>Senha<input name="password" type="password" required minLength={signup ? 8 : 1} autoComplete={signup ? 'new-password' : 'current-password'} />
            {signup && <small>Pelo menos 8 caracteres.</small>}</label>
          <button className="primary" disabled={busy}>{signup ? 'Criar cadastro' : 'Entrar'}</button>
        </form>
      )}
      <Link className="link" to={signup ? '/entrar' : '/cadastro'}>{signup ? 'Já tenho cadastro' : 'Quero participar'}</Link>
      {!signup && <p className="muted small">Esqueceu a senha? Peça uma nova ao organizador.</p>}
    </div>
  )
}

export const Waiting = ({ me, organizer, onCheck }) => (
  <div className="gate">
    <Mark width={210} />
    <h1>{me.status === 'blocked' ? 'Acesso bloqueado' : `Olá, ${me.name}`}</h1>
    <p>{me.status === 'blocked' ? 'Sua entrada no torneio foi bloqueada pelo organizador.' : 'Seu cadastro foi recebido. O organizador vai liberar sua entrada.'}</p>
    {me.status === 'pending' && <button className="primary" onClick={onCheck}>Verificar liberação</button>}
    {me.status === 'pending' && organizer && <div className="talk"><h2>Fale com o organizador</h2><p className="muted small">Conte quem você é. A resposta aparece aqui.</p><Chat user={organizer} /></div>}
    <button className="link" onClick={() => supabase.auth.signOut()}>Sair</button>
  </div>
)
