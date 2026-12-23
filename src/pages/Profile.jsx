import { useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { rpc, useRpc } from '../lib/api'
import { day, int, monthName } from '../lib/format'
import { MAX, QUESTIONS, size, titleOf } from '../lib/aker'
import { Ret, State, useAction } from '../components/ui'
import Avatar from '../components/Avatar'

const place = (x) => (x.position == null ? 'Fora da disputa' : `${x.position}º`)

export function Profile({ boot }) {
  const { id } = useParams()
  const q = useRpc('profile', { p_user: id })
  const [busy, run] = useAction()
  const p = q.data
  if (!p) return <State q={q} />
  const mine = p.id === boot.me.id, a = p.answers
  const answered = QUESTIONS.filter(([k]) => a[k])
  const clear = () => confirm(`Apagar a foto e as respostas de ${p.name}?`) && run(async () => { await rpc('admin_clear_bio', { p_user: p.id }); await q.reload() }, 'Perfil limpo.')
  return (
    <article className="profile">
      <div className="card"><Avatar name={p.name} src={p.avatar} size={96} />
        <div><h1>{p.name}</h1><p className="muted small">{[a.estilo, a.desde && `investe desde ${a.desde}`, p.is_master && 'organiza o torneio'].filter(Boolean).join(', ') || `No torneio desde ${day(p.joined_on)}`}</p></div></div>
      {a.lema && <blockquote>{a.lema}</blockquote>}
      {p.plays && <dl><div><dt>No mês</dt><dd>{p.month ? <>{place(p.month)}, <Ret v={p.month.ret} /></> : 'Ainda não começou'}</dd></div>
        <div><dt>No torneio</dt><dd>{p.year ? <>{place(p.year)}, <Ret v={p.year.ret} /></> : 'Ainda não começou'}</dd></div>
        <div><dt>Operações</dt><dd>{int(p.trades)}</dd></div><div><dt>Ação do coração</dt><dd>{a.acao || 'Não contou'}</dd></div></dl>}
      <div className="cta row">{mine && <Link className="primary" to="/perfil">{answered.length ? 'Editar perfil' : 'Contar minha história'}</Link>}
        {p.plays && <Link className="primary" to={mine ? '/carteira' : `/p/${p.id}/carteira`}>Ver carteira</Link>}
        {!mine && <Link className="primary" to={`/chat/${p.id}`}>Conversar</Link>}</div>
      {p.trophies.length > 0 && <section><h2>Conquistas</h2><ul className="rows">{p.trophies.map((t) => <li key={t.kind + t.period}><div>
        <span><b>{titleOf(t.kind, t.place)}</b><small>{t.kind === 'year' ? `Grande Horizonte de ${t.period.slice(0, 4)}` : `Travessia de ${monthName(t.period)}`}</small></span><span className="end">{t.place}º</span></div></li>)}</ul></section>}
      {answered.length ? <section className="answers">{answered.map(([k, t]) => <div key={k}><h2>{t}</h2><p>{a[k]}</p></div>)}</section>
        : <p className="muted pad">{mine ? 'Seu perfil ainda está em branco. Responda às perguntas para os outros leões conhecerem você.' : `${p.name} ainda não respondeu às perguntas.`}</p>}
      {boot.me.is_master && !mine && (answered.length > 0 || p.avatar || a.lema) && <button className="link quiet" disabled={busy} onClick={clear}>Limpar este perfil</button>}
    </article>
  )
}

// Recorta no centro e reduz no próprio aparelho. Redesenhar a imagem também descarta local e outros dados da foto.
async function shrink(file) {
  const url = URL.createObjectURL(file)
  try {
    const img = new Image()
    img.src = url
    await img.decode().catch(() => { throw new Error('Não consegui abrir essa imagem. Tente outra foto.') })
    const c = document.createElement('canvas'), n = Math.min(img.naturalWidth, img.naturalHeight)
    c.width = c.height = 224
    const x = c.getContext('2d')
    x.fillStyle = '#fff'; x.fillRect(0, 0, 224, 224)
    x.drawImage(img, (img.naturalWidth - n) / 2, (img.naturalHeight - n) / 2, n, n, 0, 0, 224, 224)
    for (const quality of [0.82, 0.65, 0.45]) { const out = c.toDataURL('image/jpeg', quality); if (out.length <= 40000) return out }
    throw new Error('Não consegui reduzir essa imagem. Tente outra foto.')
  } finally { URL.revokeObjectURL(url) }
}

export function EditProfile({ boot }) {
  const q = useRpc('profile', { p_user: boot.me.id })
  return q.data ? <Form key={boot.me.id} p={q.data} boot={boot} /> : <State q={q} />
}

function Form({ p, boot }) {
  const go = useNavigate()
  const [a, setA] = useState(p.answers)
  const [avatar, setAvatar] = useState(p.avatar)
  const [busy, run] = useAction()
  const set = (k) => (e) => setA({ ...a, [k]: e.target.value })
  const photo = (e) => { const f = e.target.files[0]; e.target.value = ''; if (f) run(async () => { const src = await shrink(f); await rpc('save_avatar', { p_avatar: src }); setAvatar(src) }, 'Foto salva.') }
  const save = async (e) => { e.preventDefault(); if (await run(() => rpc('save_profile', { p_answers: a }), 'Perfil salvo.')) go(`/p/${p.id}`) }
  const over = Object.values(a).some((v) => size(v) > MAX)
  return (
    <section className="profile">
      <h1>Meu perfil</h1>
      <p className="muted">Todos os participantes podem ver. Responda só o que quiser, em até {MAX} caracteres.</p>
      <div className="card"><Avatar name={p.name} src={avatar} size={96} />
        <div className="actions"><label className="link file">{avatar ? 'Trocar foto' : 'Escolher foto'}<input type="file" accept="image/*" onChange={photo} disabled={busy} /></label>
          {avatar && <button className="link quiet" disabled={busy} onClick={() => run(async () => { await rpc('save_avatar', { p_avatar: null }); setAvatar(null) }, 'Foto removida.')}>Remover</button>}</div></div>
      <form onSubmit={save}>
        <Answer label="Seu lema de investidor" hint="A frase que aparece abaixo do seu nome" value={a.lema} onChange={set('lema')} />
        <div className="pair">
          <label>Seu perfil<select value={a.estilo ?? ''} onChange={set('estilo')}><option value="">Prefiro não dizer</option><option>Conservador</option><option>Moderado</option><option>Arrojado</option></select></label>
          <label>Investe desde<input inputMode="numeric" pattern="\d{4}" maxLength={4} placeholder="Ano" value={a.desde ?? ''} onChange={set('desde')} /></label></div>
        <label>Ação do coração<input value={a.acao ?? ''} onChange={set('acao')} placeholder="WEGE3" maxLength={6} autoCapitalize="characters" autoComplete="off" /></label>
        {QUESTIONS.map(([k, t, hint]) => <Answer key={k} label={t} hint={hint} value={a[k]} onChange={set(k)} />)}
        <button className="primary" disabled={busy || over}>Salvar perfil</button>
      </form>
    </section>
  )
}
function Answer({ label, hint, value, onChange }) {
  const n = size(value)
  return <label className="answer">{label}<textarea rows={2} value={value ?? ''} onChange={onChange} placeholder={hint} /><small className={n > MAX ? 'down' : ''}>{n > MAX ? `${n - MAX} a mais` : `${n} de ${MAX}`}</small></label>
}
