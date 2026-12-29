import { useEffect, useRef, useState } from 'react'
import { brl, day, dayShort } from '../lib/format'

const ALL = [['equity', 'Carteira', 'var(--sun)'], ['cdi', 'CDI', 'var(--sky)'], ['ibov', 'Ibovespa', 'var(--ibov)']]
const H = 190, TOP = 12, BOTTOM = 24, LEFT = 54

const LABEL = 'Evolução da carteira comparada ao CDI e ao Ibovespa.'

export default function Chart({ data, lines = ALL, label = LABEL, axis = (v) => Math.round(v).toLocaleString('pt-BR') }) {
  const box = useRef(null)
  const [w, setW] = useState(600)
  const [i, setI] = useState(null)
  useEffect(() => {
    const ro = new ResizeObserver(([e]) => setW(e.contentRect.width))
    ro.observe(box.current)
    return () => ro.disconnect()
  }, [])
  const LINES = lines.filter(([k]) => data.every((d) => d[k] != null))
  const all = data.flatMap((d) => LINES.map(([k]) => d[k]))
  const lo = Math.min(...all), hi = Math.max(...all), pad = (hi - lo || hi * 0.01) * 0.12
  const min = lo - pad, max = hi + pad
  const x = (k) => LEFT + (k / (data.length - 1)) * (w - LEFT - 5)
  const y = (v) => TOP + (1 - (v - min) / (max - min)) * (H - TOP - BOTTOM)
  const move = (e) => {
    const r = box.current.getBoundingClientRect()
    setI(Math.max(0, Math.min(data.length - 1, Math.round(((e.clientX - r.left - LEFT) / (r.width - LEFT - 5)) * (data.length - 1)))))
  }
  const key = (e) => {
    const step = { ArrowLeft: -1, ArrowRight: 1 }[e.key]
    if (step) { e.preventDefault(); setI((k) => Math.max(0, Math.min(data.length - 1, (k ?? data.length - 1) + step))) }
  }
  const d = i == null ? null : data[i]
  const edge = data[0].date.slice(0, 4) === data.at(-1).date.slice(0, 4) ? dayShort : day
  return (
    <figure className="chart">
      {LINES.length > 1 && <figcaption>{LINES.map(([k, t, c]) => <span key={k}><i style={{ background: c }} />{t}</span>)}</figcaption>}
      <div ref={box} className="plot" tabIndex={0} role="img" aria-label={`${label} Use as setas para ver cada dia.`}
        onPointerMove={move} onPointerDown={move} onPointerLeave={() => setI(null)} onKeyDown={key} onBlur={() => setI(null)}>
        <svg width={w} height={H}>
          {[hi, (hi + lo) / 2, lo].map((v, k) => <g key={k}><line className="grid" x1={LEFT} x2={w} y1={y(v)} y2={y(v)} />
            <text x="0" y={y(v) + 4}>{axis(v)}</text></g>)}
          <text x={LEFT} y={H - 4}>{edge(data[0].date)}</text>
          <text x={w} y={H - 4} textAnchor="end">{edge(data.at(-1).date)}</text>
          {LINES.map(([k, , c]) => <polyline key={k} points={data.map((p, n) => `${x(n)},${y(p[k])}`).join(' ')} stroke={c} />)}
          {d && <><line className="cross" x1={x(i)} x2={x(i)} y1={TOP} y2={H - BOTTOM} />
            {LINES.map(([k, , c]) => <circle key={k} cx={x(i)} cy={y(d[k])} r="4" fill={c} />)}</>}
        </svg>
        {d && <div className="tip" style={x(i) > w / 2 ? { right: w - x(i) + 10 } : { left: x(i) + 10 }}>
          <small>{day(d.date)}</small>{LINES.map(([k, t, c]) => <p key={k}><i style={{ background: c }} /><b>{brl(d[k])}</b> {t}</p>)}</div>}
      </div>
      <details><summary>Ver em tabela</summary><div className="scroll"><table><thead><tr><th>Data</th>{LINES.map(([k, t]) => <th key={k}>{t}</th>)}</tr></thead>
        <tbody>{[...data].reverse().map((p) => <tr key={p.date}><td>{day(p.date)}</td>{LINES.map(([k]) => <td key={k}>{brl(p[k])}</td>)}</tr>)}</tbody></table></div></details>
    </figure>
  )
}
