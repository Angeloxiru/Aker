const initials = (name) => { const p = name.trim().split(/\s+/); return (p[0][0] + (p.length > 1 ? p.at(-1)[0] : '')).toUpperCase() }
export default function Avatar({ name, src, size = 56 }) {
  return <span className="avatar" style={{ width: size, height: size, fontSize: size * 0.36 }}>{src ? <img src={src} alt="" /> : <span aria-hidden="true">{initials(name)}</span>}</span>
}
