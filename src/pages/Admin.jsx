import { useState } from 'react'
import { Link } from 'react-router-dom'
import { fn, rpc, useRpc } from '../lib/api'
import { addMonths, brl, clampMonth, day, dayShort, monthName, monthOf, num, stamp } from '../lib/format'
import { Segments, State, toast, useAction } from '../components/ui'

const TABS = [['people', 'Pessoas'], ['money', 'Taxas'], ['events', 'Proventos'], ['rules', 'Ajustes'], ['log', 'Registro']]

// Baixa todos os dados do torneio num arquivo. Contém e-mails: guarde em lugar seguro.
async function download(today) {
  const blob = new Blob([JSON.stringify(await rpc('admin_backup'))], { type: 'application/json' })
  const a = Object.assign(document.createElement('a'), { href: URL.createObjectURL(blob), download: `aker-${today}.json` })
  a.click()
  setTimeout(() => URL.revokeObjectURL(a.href), 60000)
}

const valid = (ok, text) => { if (!ok) toast(text, true); return Boolean(ok) }
const eventText = (kind, t, date, v) => (kind === 'split'
  ? `${t}: quem tinha 100 ações na véspera de ${day(date)} passa a ter ${Math.floor(100 * v)}. Confirma?`
  : `${t}: quem tinha 100 ações na véspera de ${day(date)} recebe ${brl(100 * v)}. Confirma?`)

export default function Admin({ boot, onChange }) {
  const s = boot.settings
  const [tab, setTab] = useState('people')
  const [month, setMonth] = useState(() => clampMonth(boot.today, s))
  const q = useRpc('admin_overview', { p_month: month })
  const [busy, run] = useAction()
  const d = q.data
  const act = (name, args, ok) => run(async () => { await rpc(name, args); await q.reload(); onChange() }, ok)
  const [ask, setAsk] = useState(null)
  const pay = async (id, paid, on = null) => { await act('admin_set_payment', { p_user: id, p_month: month, p_paid: paid, p_paid_on: on }); setAsk(null) }
  const form = (handler) => async (e) => { e.preventDefault(); const f = e.target; if (await handler(Object.fromEntries(new FormData(f)))) f.reset() }

  return (
    <section>
      <h1>Painel do master</h1>
      <Segments label="Seção" value={tab} onChange={setTab} options={TABS} />
      {!d ? <State q={q} /> : <>
        {!d.robot.configured && <p className="notice">O robô de cotações ainda não foi ligado. Veja o passo a passo no README.</p>}

        {tab === 'people' && <ul className="rows">{d.users.map((u) => <li key={u.id}><div>
          <span><b>{u.name}</b><small>{u.email}</small>{u.invited_by && <small>Convite de {u.invited_by}</small>}<small>{u.is_master ? 'Master' : u.status === 'pending' ? 'Aguardando liberação' : u.status === 'blocked' ? 'Bloqueado' : `Desde ${day(u.joined_on)}`}{!u.plays && ', não compete'}</small></span>
          <span className="end actions">
            {!u.is_master && u.status !== 'blocked' && <Link className="link" to={`/chat/${u.id}`}>Conversar</Link>}
            {u.status !== 'approved' && <button className="link" disabled={busy} onClick={() => act('admin_set_status', { p_user: u.id, p_status: 'approved' }, `Cadastro de ${u.name} liberado.`)}>Liberar</button>}
            {u.status !== 'blocked' && !u.is_master && <button className="link quiet" disabled={busy} onClick={() => confirm(`Bloquear ${u.name}?`) && act('admin_set_status', { p_user: u.id, p_status: 'blocked' }, 'Acesso bloqueado.')}>Bloquear</button>}
            {!u.is_master && <button className="link quiet" disabled={busy} onClick={() => { const p = prompt(`Senha provisória para ${u.name} (8 caracteres ou mais):`); if (p) run(() => fn('senha', { user_id: u.id, password: p }), 'Senha definida. Avise a pessoa.') }}>Nova senha</button>}
          </span></div></li>)}</ul>}

        {tab === 'money' && <>
          <div className="stepper"><button className="link" disabled={month <= monthOf(s.start_date)} onClick={() => setMonth(addMonths(month, -1))}>Anterior</button>
            <span>{monthName(month)}</span><button className="link" disabled={month >= monthOf(s.end_date)} onClick={() => setMonth(addMonths(month, 1))}>Próximo</button></div>
          <p className="total"><span>Arrecadado no mês</span><b>{brl(d.month_pool)}</b></p>
          <p className="total"><span>Acumulado para o ano</span><b>{brl(d.year_pool)}</b></p>
          {!boot.rehearsal && <p className="muted small">Vence em {day(d.deadline)}. {boot.today > d.deadline ? 'O que chegar agora conta como atrasado e vai para o acumulado do ano.' : 'Quem não pagar até lá fica fora da disputa do mês.'}</p>}
          <ul className="rows">{d.users.filter((u) => u.status === 'approved' && u.plays).map((u) => <li key={u.id}><label className="check">
            <span><b>{u.name}</b><small>{u.paid ? (u.late ? 'Paga com atraso' : 'Taxa recebida') : u.goal === 'treino' ? 'Só treinando' : 'Taxa pendente'}{u.goal !== 'treino' && u.owed > 0 && `, deve ${u.owed} ${u.owed > 1 ? 'meses' : 'mês'} até hoje`}</small></span>
            <input type="checkbox" checked={u.paid} disabled={busy || u.locked || d.year_closed} onChange={(e) => (e.target.checked && !boot.rehearsal && boot.today > d.deadline ? setAsk(u.id) : pay(u.id, e.target.checked))} /></label>
            {ask === u.id && !u.paid && <div className="ask"><span>Quando {u.name.split(' ')[0]} pagou?</span><button className="link" disabled={busy} onClick={() => pay(u.id, true, d.deadline)}>Até {dayShort(d.deadline)}</button><button className="link" disabled={busy} onClick={() => pay(u.id, true)}>Depois, com atraso</button><button className="link quiet" onClick={() => setAsk(null)}>Cancelar</button></div>}</li>)}</ul>
          {d.month_closed ? <p className="muted small">Mês fechado. Taxas atrasadas ainda podem ser marcadas e vão inteiras para o acumulado do ano. <Link className="link" to="/ranking">Ver prêmios</Link></p>
            : d.close_blocker ? <p className="muted small">O mês fecha sozinho quando sair o CDI do último dia. {d.close_blocker}</p>
              : <button className="primary" disabled={busy} onClick={() => confirm(`Fechar ${monthName(month)}? O resultado fica definitivo.`) && act('admin_close', { p_kind: 'month', p_month: month }, 'Mês fechado.')}>Fechar o mês agora</button>}
          {month === monthOf(s.end_date) && d.month_closed && !d.year_closed &&
            <button className="primary" disabled={busy} onClick={() => confirm('Fechar o ano? O resultado fica definitivo.') && act('admin_close', { p_kind: 'year', p_month: month }, 'Ano fechado.')}>Fechar o ano</button>}
        </>}

        {tab === 'events' && <>
          <p className="muted small">O robô busca proventos e desdobramentos das ações em carteira. Use o formulário para corrigir ou completar.</p>
          <form onSubmit={form((f) => { const t = f.ticker.trim().toUpperCase(), v = num(f.value); return valid(v > 0, 'Informe um valor em número, como 0,50.') && confirm(eventText(f.kind, t, f.date, v)) && act('admin_event', { p_ticker: t, p_ex_date: f.date, p_kind: f.kind, p_value: v }, 'Lançamento salvo.') })}>
            <label>Ação<input name="ticker" required placeholder="PETR4" autoCapitalize="characters" /></label>
            <label>Tipo<select name="kind"><option value="provento">Dividendo ou JCP</option><option value="split">Desdobramento ou grupamento</option></select></label>
            <label>Data ex<input name="date" type="date" required /></label>
            <label>Valor<input name="value" inputMode="decimal" required placeholder="0,50" /><small>Em provento, reais por ação. Em desdobramento, o fator: 2 para 1 por 2, 0,1 para grupamento de 10 em 1.</small></label>
            <button className="primary" disabled={busy}>Lançar</button></form>
          <ul className="rows">{d.events.map((e) => <li key={e.id}><div><span><b>{e.ticker}</b><small>{e.kind === 'split' ? 'Desdobramento' : 'Provento'}, data ex {day(e.ex_date)}, {e.source}</small></span>
            <span className="end">{e.kind === 'split' ? `fator ${Number(e.value).toLocaleString('pt-BR')}` : `R$ ${Number(e.value).toLocaleString('pt-BR', { maximumFractionDigits: 6 })}`}<small>{e.ignored ? 'Desfeito' : <button className="link" disabled={busy} onClick={() => confirm(`Desfazer ${e.kind === 'split' ? 'o desdobramento' : 'o provento'} de ${e.ticker}? Vale para todos que tinham a ação.`) && act('admin_ignore_event', { p_id: e.id }, 'Lançamento desfeito.')}>Desfazer</button>}</small></span></div></li>)}</ul>
        </>}

        {tab === 'rules' && <>
          <h2>Regras</h2>
          <form key={JSON.stringify(s)} onSubmit={(e) => { e.preventDefault(); const f = Object.fromEntries(new FormData(e.target))
            if (!valid([f.fee, f.delay, f.turnover, f.brapi].every((x) => x.trim() && num(x) >= 0), 'Confira os números: há um campo vazio, com letras ou negativo.')) return
            act('admin_settings', { p: { monthly_fee: num(f.fee), fee_day: num(f.feeday), market_open: f.open, market_close: f.close, order_delay_minutes: num(f.delay), min_turnover: num(f.turnover), payment_info: f.pay, pix_key: f.pix, quote_source: f.source, brapi_monthly: num(f.brapi), prize_requires_payment: f.req === 'on' } }, 'Regras salvas.') }}>
            <label>Taxa mensal<input name="fee" inputMode="decimal" required defaultValue={String(s.monthly_fee).replace('.', ',')} /></label>
            <label>Dia do vencimento<input name="feeday" type="number" min="1" max="28" required defaultValue={s.fee_day} /></label>
            <label>Chave Pix<input name="pix" maxLength={100} defaultValue={s.pix_key ?? ''} autoComplete="off" /><small>Só a chave, para a pessoa copiar. Só quem foi liberado vê.</small></label>
            <label>Orientação para pagar<input name="pay" maxLength={200} defaultValue={s.payment_info ?? ''} placeholder="Em nome de quem está a conta" /><small>Aparece junto da chave.</small></label>
            <label>Abertura do pregão<input name="open" type="time" required defaultValue={s.market_open.slice(0, 5)} /></label>
            <label>Fim do pregão<input name="close" type="time" required defaultValue={s.market_close.slice(0, 5)} /><small>Muda com o horário de verão dos Estados Unidos.</small></label>
            <label>Espera mínima da ordem, em minutos<input name="delay" type="number" min="0" max="120" required defaultValue={s.order_delay_minutes} /></label>
            <label>Volume mínimo por dia<input name="turnover" inputMode="decimal" required defaultValue={String(s.min_turnover).replace('.', ',')} /><small>Em reais. Vale para comprar ações fora da lista liberada. Com 0, todas são liberadas.</small></label>
            <label>Fonte principal de cotações<select name="source" defaultValue={s.quote_source}><option value="yahoo">Yahoo</option><option value="brapi">brapi</option></select><small>A outra entra sozinha se a principal falhar. A brapi exige token.</small></label>
            <label>Consultas da brapi por mês<input name="brapi" type="number" min="0" required defaultValue={s.brapi_monthly} /><small>Usadas neste mês: {d.robot.brapi_month}. Copie o limite do seu plano.</small></label>
            <label className="check"><span>Só quem pagou a taxa recebe prêmio</span><input name="req" type="checkbox" defaultChecked={s.prize_requires_payment} /></label>
            <button className="primary" disabled={busy}>Salvar regras</button></form>
          <h2>Dias sem pregão</h2>
          <form onSubmit={form((f) => act('admin_holiday', { p_date: f.date, p_name: f.name, p_open_at: f.open || null }, 'Data salva.'))}>
            <label>Data<input name="date" type="date" required /></label><label>Motivo<input name="name" required /></label>
            <label>Abre mais tarde às<input name="open" type="time" /><small>Deixe vazio se não houver pregão.</small></label><button className="primary" disabled={busy}>Adicionar data</button></form>
          <ul className="rows">{d.holidays.map((h) => <li key={h.date}><div><span>{h.name}<small>{day(h.date)}{h.open_at && `, abre às ${h.open_at.slice(0, 5)}`}</small></span>
            <button className="link quiet" disabled={busy} onClick={() => confirm(`Remover ${h.name}?`) && act('admin_holiday', { p_date: h.date, p_name: h.name, p_remove: true }, 'Data removida.')}>Remover</button></div></li>)}</ul>
          <h2>Liberar ou suspender ação</h2>
          <form onSubmit={form((f) => act('admin_asset', { p_ticker: f.ticker, p_name: f.name, p_active: f.active === '1' }, 'Ação atualizada.'))}>
            <label>Código<input name="ticker" required autoCapitalize="characters" /><small>Units novas (final 11) precisam ser liberadas aqui.</small></label><label>Nome<input name="name" /></label>
            <label>Situação<select name="active"><option value="1">Liberada</option><option value="0">Suspensa</option></select><small>Suspensa não pode ser comprada. Quem já tem pode vender.</small></label><button className="primary" disabled={busy}>Salvar ação</button></form>
          <h2>Ajustar caixa</h2>
          <form onSubmit={form((f) => { const v = num(f.amount); return valid(v, 'Informe um valor em número, como 100,00 ou -100,00.') && confirm(`${v > 0 ? 'Colocar' : 'Tirar'} ${brl(Math.abs(v))} ${v > 0 ? 'no' : 'do'} caixa de ${d.users.find((u) => u.id === f.user).name}?`) && act('admin_adjust', { p_user: f.user, p_amount: v, p_reason: f.reason }, 'Caixa ajustado.') })}>
            <label>Participante<select name="user" required>{d.users.filter((u) => u.joined_on).map((u) => <option key={u.id} value={u.id}>{u.name}</option>)}</select></label>
            <label>Valor<input name="amount" inputMode="decimal" required placeholder="-100,00" /><small>Aparece no extrato e altera a rentabilidade.</small></label><label>Motivo<input name="reason" required minLength={3} /></label>
            <button className="primary" disabled={busy}>Lançar ajuste</button></form>
        </>}

        {tab === 'log' && <>
          <h2>Cópia de segurança</h2>
          <p className="muted small">{d.robot.backup_at ? `Última cópia automática: ${stamp(d.robot.backup_at)}.` : 'A primeira cópia automática ainda não foi feita.'} Ela fica no próprio banco. Baixe uma por semana para guardar fora. {d.robot.backup_downloaded_at ? `Última baixada: ${stamp(d.robot.backup_downloaded_at)}.` : 'Nenhuma baixada ainda.'}</p>
          <button className="primary" disabled={busy} onClick={() => run(async () => { await download(boot.today); await q.reload() }, 'Cópia baixada. O arquivo tem e-mails: guarde em lugar seguro.')}>Baixar cópia</button>
          <h2>Registro</h2>
          <p className="muted small">Robô: {d.robot.last_run_at ? `última execução ${stamp(d.robot.last_run_at)}` : 'ainda não executou'}. {d.robot.note && `Avisos: ${d.robot.note}`} {d.last_cdi && `CDI até ${day(d.last_cdi)}.`}</p>
          <ul className="rows">{d.audit.map((a) => <li key={a.id}><div><span>{a.action.replaceAll('_', ' ')}<small>{a.detail && Object.values(a.detail).join(', ')}</small></span>
            <span className="end"><small>{stamp(a.at)}</small></span></div></li>)}</ul></>}
      </>}
    </section>
  )
}
