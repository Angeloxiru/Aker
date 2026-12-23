import { useEffect, useState } from 'react'
import { Goal, Rehearsal } from '../components/Path'
import { Link } from 'react-router-dom'
import { supabase, useRpc } from '../lib/api'
import { brl, day, stamp } from '../lib/format'
import { State, useAction } from '../components/ui'
import { disablePush, enablePush, pushState } from '../lib/push'
import { APP_BUILD, APP_VERSION } from '../lib/updates'

const PUSH_TEXT = {
  on: 'Ligados neste aparelho.',
  off: 'Receba quando uma ordem executar, quando o mês fechar e quando houver taxa pendente ou mensagem.',
  denied: 'Os avisos estão bloqueados. Libere as notificações do Aker nas configurações do celular ou do navegador.',
  ios: 'No iPhone, primeiro instale o app: no Safari, toque em Compartilhar e em Adicionar à Tela de Início. Depois abra por lá e volte aqui.',
  none: 'Este navegador não oferece avisos. Instale o app pelo Chrome ou pelo Safari.'
}
function Notifications({ boot }) {
  const [state, setState] = useState(null)
  const [busy, run] = useAction()
  const refresh = () => pushState().then(setState)
  useEffect(() => { refresh() }, [])
  const flip = () => run(async () => { try { await (state === 'on' ? disablePush() : enablePush(boot.push_key)) } finally { await refresh() } },
    state === 'on' ? 'Avisos desligados.' : 'Avisos ligados. O primeiro chega em até 5 minutos, entre 8h e 21h.')
  return (
    <section><h1>Avisos no celular</h1>
      <p>{PUSH_TEXT[state]}</p>
      {(state === 'on' || state === 'off') && <button className={state === 'on' ? 'link' : 'primary'} disabled={busy} onClick={flip}>{state === 'on' ? 'Desligar avisos' : 'Ligar avisos'}</button>}</section>
  )
}

const ACTIONS = { ajuste_caixa: 'Ajuste de caixa', operacao_anulada: 'Operação anulada', evento_lancado: 'Provento lançado', evento_desfeito: 'Provento desfeito', regras_alteradas: 'Regras alteradas',
  ativo_alterado: 'Ação liberada ou suspensa', feriado_salvo: 'Dia sem pregão incluído', feriado_removido: 'Dia sem pregão removido', mes_fechado: 'Mês fechado', ano_fechado: 'Ano fechado',
  torneio_reiniciado: 'Torneio reiniciado', copia_restaurada: 'Cópia restaurada', perfil_limpo: 'Perfil limpo', mensagem_apagada: 'Mensagem da sala apagada' }
const FIELDS = { monthly_fee: 'taxa mensal', market_open: 'abertura', market_close: 'fechamento', order_delay_minutes: 'espera da ordem', min_turnover: 'volume mínimo',
  quote_source: 'fonte de cotações', brapi_monthly: 'cota da brapi', payment_info: 'orientação para pagar', pix_key: 'chave Pix', prize_requires_payment: 'prêmio exige taxa', data_ex: 'data ex', periodo: 'período', copia_de: 'cópia de', operacao: 'operação', inicio: 'início', ativo: 'ação', mes: 'mês' }
const plain = (v) => (v === null ? 'vazio' : v === true ? 'sim' : v === false ? 'não' : String(v))
function Decisions() {
  const q = useRpc('audit_log')
  return (
    <section><h1>Decisões do master</h1>
      <p className="muted small">Tudo que o master muda no jogo aparece aqui para todos.</p>
      {q.data?.length ? <ul className="rows">{q.data.map((a) => <li key={a.id}><div><span>{ACTIONS[a.action]}<small>{a.detail && Object.entries(a.detail).map(([k, v]) => `${FIELDS[k] ?? k}: ${plain(v)}`).join(', ')}</small></span>
        <span className="end"><small>{stamp(a.at)}</small></span></div></li>)}</ul> : <State q={q} empty="Nenhuma até agora." />}</section>
  )
}

export default function More({ boot, onChange }) {
  const { settings: s, market: m, me } = boot
  const [busy, run] = useAction()
  const reserve = 100 - s.monthly_split.reduce((a, b) => a + b, 0)
  const leave = async () => { await disablePush().catch(() => {}); supabase.auth.signOut() }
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
      <section><h1>{me.name}</h1>
        <div className="cta row"><Link className="primary" to="/perfil">Editar perfil</Link><button className="primary" onClick={leave}>Sair da conta</button></div></section>
      {!me.is_master && boot.organizer && <section><h1>Organizador</h1><p>Tire dúvidas e avise quando pagar a taxa.</p><Link className="primary" to={`/chat/${boot.organizer}`}>Falar com o organizador</Link></section>}
      {me.is_master && <section><h1>Organização</h1><Link className="primary" to="/master">Abrir painel do master{boot.pending > 0 && ` (${boot.pending})`}</Link></section>}
      {me.plays && <section><h1>Como você joga</h1>{boot.rehearsal && <Rehearsal />}<Goal boot={boot} onChange={onChange} /></section>}
      <Notifications boot={boot} />
      <section><h1>A lenda</h1><Link className="primary" to="/lenda">Ler a lenda de Aker</Link></section>
      <section className="prose">
        <h1>Regras</h1>
        <h2>O torneio</h2>
        <p>De {boot.rehearsal ? '01/01/2027 a 31/12/2027' : `${day(s.start_date)} a ${day(s.end_date)}`}. Cada participante começa com {brl(s.initial_capital)} fictícios, mesmo quem entra depois. O dinheiro parado rende CDI. Dividendos e JCP entram sozinhos no caixa.</p>
        <h2>O que dá para operar</h2>
        <p>Só ações da B3, incluindo units. Lote de uma ação, sem corretagem. O pregão vai das {m.opens_at} às {m.closes_at}, em dias úteis da bolsa. Fora desse horário, a ordem fica agendada para a próxima abertura.{s.min_turnover > 0 && ` Ações fora da lista inicial precisam negociar pelo menos ${brl(s.min_turnover)} por dia para serem compradas.`}</p>
        <h2>Ninguém compra o passado</h2>
        <p>As cotações do app chegam com atraso. Por isso a ordem nunca usa o preço da tela: ela sai pelo primeiro preço que a bolsa formar depois do envio. Se a ação já subiu na bolsa, você compra pelo preço que já subiu.</p>
        <p>Ordem agendada pode ser cancelada até a abertura. Durante o pregão, ordem a mercado não pode ser cancelada. Ordem com limite pode, mas o cancelamento não desfaz um preço que já tinha sido atingido.</p>
        <h2>Concorrer ou treinar</h2>
        <p>Quem paga a taxa concorre aos prêmios. Quem quer só treinar usa o app de graça, com as mesmas regras, mas fica fora da classificação e não recebe prêmio. Dá para mudar quando quiser.</p>
        <h2>Prêmios</h2>
        <p>A taxa é de {brl(s.monthly_fee)} por mês, paga até o dia {s.fee_day}. Do arrecadado no mês, {s.monthly_split.map((v, i) => `${v}% vão para o ${i + 1}º`).join(', ')} e {reserve}% ficam para o fim do ano. Conta só quanto a carteira rendeu no mês. Ela segue de um mês para o outro, sem voltar ao valor inicial.</p>
        <p>O acumulado do ano é dividido assim: {s.annual_split.map((v, i) => `${v}% para o ${i + 1}º`).join(', ')}. Conta a rentabilidade desde a entrada.</p>
        <p>Quem paga no prazo disputa o mês. Quem atrasa, ou entra depois do vencimento, disputa a partir do mês seguinte. O prêmio do ano exige os 12 meses pagos, mesmo com atraso.</p>
        <p>Quem entra no meio do ano paga também os meses anteriores, desde o início. Sem isso, não concorre a prêmio. O valor pago com atraso vai para o acumulado do ano. O mês fecha sozinho depois do último dia.</p>
        <p>Em caso de empate, os prêmios das posições empatadas são somados e divididos.</p>
        <h2>Transparência</h2>
        <p>Todos podem ver as carteiras, as operações de todos e as decisões do master. No chat, a sala é de todos e as conversas são privadas entre as duas pessoas.</p>
      </section>
      <Decisions />
      <section><h1>Senha</h1>
        <form onSubmit={change}><label>Nova senha<input name="password" type="password" minLength={8} required autoComplete="new-password" /></label>
          <button className="primary" disabled={busy}>Trocar senha</button></form>
        <p className="muted small">Versão {APP_VERSION} ({APP_BUILD})</p></section>
    </>
  )
}
