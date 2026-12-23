import { useState } from 'react'
import { Link } from 'react-router-dom'
import { rpc } from '../lib/api'
import { addMonths, brl, dayShort, dueOf, monthName, monthOf } from '../lib/format'
import { toast, useAction } from './ui'

const copy = (t) => navigator.clipboard.writeText(t).then(() => toast('Chave Pix copiada.'), () => toast('Não consegui copiar. Segure o dedo sobre a chave.', true))

export const Rehearsal = () => <p className="notice"><b>Isto é um ensaio.</b> Até 31/12/2026, use à vontade: ninguém é cobrado e não há prêmio. No dia 31 tudo é zerado, e o torneio oficial começa em 01/01/2027.</p>

// Só na virada do ensaio: levar as ações para janeiro.
export function Carry({ boot, onChange }) {
  const [busy, run] = useAction()
  const set = (on) => run(async () => { await rpc('set_carry', { p_on: on }); await onChange() }, on ? 'Combinado. Sua carteira vai com você.' : 'Combinado. Você começa só com o dinheiro.')
  return (
    <div className="carry"><label className="check"><span><b>Começar janeiro com esta carteira</b></span>
      <input type="checkbox" checked={Boolean(boot.me.carry)} disabled={busy} onChange={(e) => set(e.target.checked)} /></label>
      <p className="muted small">Todos recomeçam com {brl(boot.settings.initial_capital)}. Marcando, as ações que você tiver no dia 31 são compradas de novo no primeiro pregão de janeiro, ao preço da abertura. Se passarem do valor, todas diminuem na mesma proporção.</p></div>
  )
}

// Concorrer aos prêmios ou só treinar.
export function Goal({ boot, onChange, onDone }) {
  const s = boot.settings, goal = boot.me.goal
  const [busy, run] = useAction()
  const pick = (g, text) => run(async () => { await rpc('set_goal', { p_goal: g }); await onChange(); onDone?.() }, text)
  const months = `${s.start_date.slice(8, 10) === '01' && !boot.rehearsal ? 'os 12 meses' : 'todos os meses'}`
  return (
    <div className="paths">
      <div className={goal === 'premio' ? 'on' : ''}><h3>Concorrer aos prêmios</h3>
        <p>Custa {brl(s.monthly_fee)} por mês, por Pix. Você entra na classificação e disputa os prêmios do mês e do ano.</p>
        <p className="muted small">Pague até o dia {s.fee_day} de cada mês. Depois disso, só disputa o prêmio do mês seguinte. O prêmio do ano exige {months} pagos, inclusive os anteriores à sua entrada.</p>
        <button className="primary" disabled={busy || goal === 'premio'} onClick={() => pick('premio', 'Você está na disputa.')}>{goal === 'premio' ? 'Sua escolha atual' : 'Quero concorrer'}</button></div>
      <div className={goal === 'treino' ? 'on' : ''}><h3>Só treinar</h3>
        <p>É grátis. Você tem os mesmos {brl(s.initial_capital)} fictícios, as mesmas cotações, o chat e o perfil.</p>
        <p className="muted small">Você não concorre a prêmio e fica fora da classificação. Seu resultado aparece à parte, como treino. Um mês que já esteja pago continua valendo.</p>
        <button className="primary" disabled={busy || goal === 'treino'} onClick={() => pick('treino', 'Modo treino ligado.')}>{goal === 'treino' ? 'Sua escolha atual' : 'Quero só treinar'}</button></div>
    </div>
  )
}

function Pay({ boot, owed }) {
  const s = boot.settings, due = dueOf(boot.today, s), late = boot.today > due
  return (
    <>
      <p>Falta {owed.map(monthName).join(', ')}: <b>{brl(s.monthly_fee * owed.length)}</b>.</p>
      <p>{late ? `O prazo deste mês era ${dayShort(due)}. Pagando agora, você segue na disputa do ano. Para o próximo mês, pague até ${dayShort(dueOf(addMonths(monthOf(boot.today), 1), s))}.` : <>Pague até <b>{dayShort(due)}</b> para concorrer neste mês.</>}</p>
      {s.pix_key ? <p className="pix"><span><small>Chave Pix</small><b>{s.pix_key}</b></span><button className="link" onClick={() => copy(s.pix_key)}>Copiar</button></p> : !s.payment_info && <p className="muted small">{boot.me.is_master ? 'Cadastre sua chave Pix em Painel do master, Ajustes.' : 'O organizador ainda não cadastrou a chave Pix. Peça a ele pela conversa.'}</p>}
      {s.payment_info && <p className="muted small">{s.payment_info}</p>}
      <p className="muted small">Depois de pagar, avise o organizador. Ele confere e marca o mês como pago. Você pode operar normalmente enquanto isso.</p>
      <Link className="link" to={boot.me.is_master ? '/master' : `/chat/${boot.organizer}`}>{boot.me.is_master ? 'Abrir o painel' : 'Avisar que paguei'}</Link>
    </>
  )
}

// Passos de quem está chegando. Cada um some quando é cumprido.
export default function FirstSteps({ boot, d, onChange }) {
  const [open, setOpen] = useState(false)
  if (!boot.me.plays) return null
  const { goal } = boot.me, steps = []
  if (goal !== 'premio' && goal !== 'treino') steps.push(['Escolha como quer jogar', <Goal key="g" boot={boot} onChange={onChange} />])
  if (goal === 'premio' && d.owed.length) steps.push(['Pague a taxa para concorrer', <Pay key="p" boot={boot} owed={d.owed} />])
  if (!d.started) steps.push([goal === 'treino' ? 'Faça sua primeira compra de treino' : 'Faça sua primeira compra', <div key="c">
    <ol className="how">
      <li><b>Escolha uma empresa que você entende.</b> Procure pelo nome ou pelo código, como PETR4.</li>
      <li><b>Comece com uma parte.</b> Não precisa usar os {brl(boot.settings.initial_capital)} de uma vez. O que ficar parado rende CDI.</li>
      <li><b>Escolha o tipo.</b> A mercado, você aceita o preço que a bolsa formar. Com limite, diz o máximo que aceita pagar.</li>
      <li><b>Espere o preço.</b> Ele aparece cerca de {boot.settings.order_delay_minutes} a 20 minutos depois, para ninguém usar o atraso das cotações. Com a bolsa fechada, a ordem fica para a próxima abertura.</li>
      <li><b>Acompanhe em Carteira.</b> Lá ficam suas ações, o caixa e a comparação com CDI e Ibovespa.</li>
    </ol>
    <Link className="primary" to="/ordem">Escolher uma ação</Link></div>])
  if (!steps.length) return null
  const show = open || steps.length === 1 ? steps : steps.slice(0, 1)
  return (
    <section className="first"><h2>{steps.length === 1 ? 'Falta 1 passo' : `Faltam ${steps.length} passos`}</h2>
      {show.map(([title, body], i) => <div className="step" key={title}><h3><i>{i + 1}</i>{title}</h3>{body}</div>)}
      {show.length < steps.length && <button className="link" onClick={() => setOpen(true)}>Ver o próximo: {steps[1][0].toLowerCase()}</button>}
    </section>
  )
}
