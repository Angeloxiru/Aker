import { Link } from 'react-router-dom'
import { supabase } from '../lib/api'
import { brl, day } from '../lib/format'
import { useAction } from '../components/ui'
import { APP_VERSION } from '../lib/updates'

export default function More({ boot }) {
  const { settings: s, market: m, me } = boot
  const [busy, run] = useAction()
  const reserve = 100 - s.monthly_split.reduce((a, b) => a + b, 0)
  const change = (e) => {
    e.preventDefault()
    const form = e.target
    run(async () => {
      const { error } = await supabase.auth.updateUser({ password: form.password.value })
      if (error) throw new Error('Não foi possível trocar a senha: ' + error.message)
      form.reset()
    }, 'Senha alterada.')
  }
  return (
    <>
      {me.is_master && <section><h1>Organização</h1><Link className="primary" to="/master">Abrir painel do master</Link></section>}
      <section className="prose">
        <h1>Regras</h1>
        <h2>O torneio</h2>
        <p>De {day(s.start_date)} a {day(s.end_date)}. Cada participante começa com {brl(s.initial_capital)} fictícios, mesmo quem entra depois. O dinheiro parado rende CDI.</p>
        <h2>O que dá para operar</h2>
        <p>Só ações da B3, incluindo units. Lote de uma ação, sem corretagem. Ordens das {m.opens_at} às {m.closes_at}, em dias de pregão.</p>
        <h2>Ninguém compra o passado</h2>
        <p>As cotações do app chegam com atraso. Por isso a ordem nunca usa o preço da tela: ela sai pelo primeiro preço que a bolsa formar depois do envio. Se a ação já subiu na bolsa, você compra pelo preço que já subiu.</p>
        <p>Ordem a mercado não pode ser cancelada. Ordem com limite pode, mas o cancelamento não desfaz um preço que já tinha sido atingido.</p>
        <h2>Prêmios</h2>
        <p>A taxa é de {brl(s.monthly_fee)} por mês. Do arrecadado no mês, {s.monthly_split.map((v, i) => `${v}% vão para o ${i + 1}º`).join(', ')} e {reserve}% ficam para o fim do ano. Conta só a rentabilidade do mês.</p>
        <p>O acumulado do ano é dividido assim: {s.annual_split.map((v, i) => `${v}% para o ${i + 1}º`).join(', ')}. Conta a rentabilidade desde a entrada.</p>
        <p>Só recebe o prêmio do mês quem pagou a taxa daquele mês. O prêmio do ano exige os 12 meses pagos.</p>
        <p>Quem entra no meio do ano paga também os meses anteriores, desde o início. Sem isso, não concorre a prêmio. O valor de meses já fechados vai para o acumulado do ano.</p>
        <p>Em caso de empate, os prêmios das posições empatadas são somados e divididos.</p>
        <h2>Transparência</h2>
        <p>Todos podem ver as carteiras e as operações de todos.</p>
      </section>
      <section className="prose">
        <h1>A lenda</h1>
        <p>Aker é um dos deuses mais antigos do Egito: dois leões de costas um para o outro, guardando os dois horizontes. Em alguns textos eles se chamam Ontem e Amanhã. O sol passa entre eles toda noite, atravessa a escuridão e renasce de manhã.</p>
      </section>
      <section><h1>Minha conta</h1>
        <form onSubmit={change}><label>Nova senha<input name="password" type="password" minLength={8} required autoComplete="new-password" /></label>
          <button className="primary" disabled={busy}>Trocar senha</button></form>
        <button className="link" onClick={() => supabase.auth.signOut()}>Sair</button>
        <p className="muted small">Versão {APP_VERSION}</p></section>
    </>
  )
}
