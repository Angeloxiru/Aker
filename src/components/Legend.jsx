import { useEffect, useRef, useState } from 'react'
import { markPaths } from './mark'
import { brl, day } from '../lib/format'
import { MONTH_TITLES, YEAR_TITLES } from '../lib/aker'

// O caminho do sol é um gráfico: vem de ontem, cai abaixo do horizonte, atravessa a noite e renasce.
const PATH = 'M-6 40L18 30L36 38L58 6L78 16L100 -6L122 6L140 2L156 34L168 30L177 66L188 112L200 106L214 134L230 121L246 140L262 118L274 124L292 94L305 97L318 62L333 68L350 30L366 12'
const GROUND = 78
const STARS = [[40, 118], [72, 140], [104, 112], [128, 150], [168, 158], [206, 164], [246, 152], [276, 128], [300, 146], [334, 116], [22, 150], [352, 148]]

// "at" vai de 0 a 3: o dia, a noite e a manhã, cada um com o seu trecho do caminho.
function Scene({ at }) {
  const line = useRef(null)
  const [way, setWay] = useState(null)
  useEffect(() => {
    const p = line.current, len = p.getTotalLength(), under = []
    for (let i = 0; i <= 400; i++) if (p.getPointAtLength(len * i / 400).y > GROUND) under.push(i / 400)
    setWay({ len, stops: [0.1, under[0], under.at(-1), 0.97] })
  }, [])
  const k = Math.min(2, Math.floor(at)), stops = way?.stops ?? [0, 0, 0, 0]
  const progress = stops[k] + (stops[k + 1] - stops[k]) * (at - k)
  const sun = way ? line.current.getPointAtLength(way.len * progress) : { x: 30, y: 35 }
  const len = way?.len ?? 1
  return (
    <svg className="scene" viewBox="0 -24 360 200" aria-hidden="true">
      <g className="stars">{STARS.map(([x, y], i) => <circle key={i} cx={x} cy={y} r={i % 3 ? 0.8 : 1.3} />)}</g>
      <path className="way" d={PATH} />
      <path className="walked" ref={line} d={PATH} style={{ strokeDasharray: len, strokeDashoffset: len * (1 - progress) }} />
      <path className="ground" d="M-2000 78H2360" />
      <g className="lions" transform="translate(180 6.4) scale(1.63)" dangerouslySetInnerHTML={{ __html: markPaths.replace(/<circle[^>]*>/, '').replace(/<path d="M-70[^>]*>/, '') }} />
      <text x="4" y="94">Ontem</text><text x="356" y="94" textAnchor="end">Amanhã</text>
      <circle className="halo" cx={sun.x} cy={sun.y} r="14" /><circle className="sun" cx={sun.x} cy={sun.y} r="7" />
    </svg>
  )
}

const CHAPTERS = [
  ['O sol se põe', 'No Egito antigo, todo fim de tarde deixava uma pergunta. O sol sumia no horizonte e ninguém via o que acontecia depois.'],
  ['Dois leões guardam a passagem', 'Aker é um dos deuses mais antigos do Egito: dois leões de costas um para o outro, cada um vigiando um horizonte. Em alguns textos, eles têm nome. Um é o Ontem. O outro é o Amanhã.'],
  ['A travessia', 'Toda noite, o sol passa por entre os dois, entra na escuridão e segue sem que ninguém o veja.'],
  ['O escuro também é do mercado', 'Você já esteve aqui. A carteira cai, as notícias pioram e é preciso decidir sem enxergar o outro lado. O Ontem guarda todos os dados. O Amanhã não conta nada a ninguém.'],
  ['E então amanhece', 'O sol sempre renasce, mas só vê a manhã quem fez a travessia. Este torneio é sobre isso: investir entre o ontem e o amanhã, com calma no escuro.']
]

export function Story({ children }) {
  const box = useRef(null)
  const [at, setAt] = useState(0)
  useEffect(() => {
    let frame = 0
    const update = () => {
      frame = 0
      const el = box.current
      if (!el) return
      const c = el.querySelectorAll('.chapter'), y = -el.getBoundingClientRect().top
      // a noite cai quando "A travessia" entra na tela, e amanhece no último capítulo
      const marks = [0, c[3].offsetTop - innerHeight * 0.7, c[5].offsetTop - innerHeight * 0.7, el.offsetHeight - innerHeight]
      for (let i = 1; i < 4; i++) marks[i] = Math.max(marks[i], marks[i - 1] + 1)
      const k = y >= marks[2] ? 2 : y >= marks[1] ? 1 : 0
      setAt(Math.max(0, Math.min(3, k + (y - marks[k]) / (marks[k + 1] - marks[k]))))
    }
    const on = () => { frame ||= requestAnimationFrame(update) }
    update()
    addEventListener('scroll', on, { passive: true }); addEventListener('resize', on)
    return () => { removeEventListener('scroll', on); removeEventListener('resize', on); cancelAnimationFrame(frame) }
  }, [])
  return (
    <div ref={box} className={'story' + (at >= 1 && at < 2 ? ' night' : '')}>
      <div className="sky"><Scene at={at} /></div>
      <section className="chapter opening">{children}</section>
      {CHAPTERS.map(([title, text]) => <section className="chapter" key={title}><h2>{title}</h2><p>{text}</p></section>)}
    </div>
  )
}

export function HowItWorks({ rules: s }) {
  const reserve = 100 - s.monthly_split.reduce((a, b) => a + b, 0)
  const year = Math.max(2027, +s.start_date.slice(0, 4)) // no ensaio de 2026, já fala do torneio oficial
  return (
    <div className="legend">
      <section>
        <h2>Doze travessias, um horizonte</h2>
        <ol className="steps">
          <li><b>Você entra com {brl(s.initial_capital)} fictícios</b><p>Uma vez só. A carteira é a mesma até o fim do ano. Só ações da B3, com cotações de verdade. O dinheiro parado rende CDI.</p></li>
          <li><b>Cada mês é uma travessia</b><p>Sua carteira continua, só a disputa recomeça. Vale quanto ela rendeu em cada mês.</p></li>
          <li><b>Em dezembro, o Grande Horizonte</b><p>Os doze meses juntos decidem quem chegou mais longe em {year}. A contagem é desde a entrada de cada um.</p></li>
        </ol>
      </section>
      <section>
        <h2>Prêmio da Travessia</h2>
        <p>Todo mês, {100 - reserve}% do arrecadado vai para os três primeiros. Os outros {reserve}% seguem para o fim do ano.</p>
        <Prizes titles={MONTH_TITLES} split={s.monthly_split} />
      </section>
      <section>
        <h2>O Grande Horizonte</h2>
        <p>No fim do ano, tudo que foi guardado em cada travessia é dividido entre cinco.</p>
        <Prizes titles={YEAR_TITLES} split={s.annual_split} />
      </section>
      <section>
        <h2>As leis de Aker</h2>
        <dl className="laws">
          <div><dt>Ninguém compra o passado</dt><dd>A ordem sai pelo primeiro preço formado na bolsa depois do envio. Ver a alta antes não ajuda.</dd></div>
          <div><dt>Tudo às claras</dt><dd>Carteiras, operações e decisões do organizador ficam visíveis para todos.</dd></div>
          <div><dt>Quem atravessa, contribui</dt><dd>{brl(s.monthly_fee)} por mês, até o dia {s.fee_day ?? 10}. Quem perde o prazo só disputa o mês seguinte. Quem entra depois paga também os meses anteriores.</dd></div>
          <div><dt>Treinar é de graça</dt><dd>Quem não quer disputar prêmio usa o app sem pagar, fora da classificação.</dd></div>
        </dl>
      </section>
    </div>
  )
}
const Prizes = ({ titles, split }) => <ol className="prizes">{split.map((v, i) => <li key={i}><span className="share">{v}%</span><b>{titles[i]}</b><small>{i + 1}º lugar</small></li>)}</ol>
export const opensOn = (s) => `De ${day(s.start_date)} a ${day(s.end_date)}`
