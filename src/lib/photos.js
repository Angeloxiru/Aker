import { useEffect, useState } from 'react'
import { rpc } from './api'

// Fotos guardadas no aparelho: { id: { mark, src } }. As listas trazem só a marca (photo),
// e a foto é baixada quando a marca muda.
const KEY = 'aker-photos'
let cache = {}
try { cache = JSON.parse(localStorage.getItem(KEY)) ?? {} } catch { /* sem armazenamento */ }

export function usePhotos(people) {
  const [, redraw] = useState(0)
  const marks = (people ?? []).filter((p) => p.photo).map((p) => `${p.id}:${p.photo}`).join()
  useEffect(() => {
    const need = marks.split(',').filter(Boolean).map((x) => x.split(':')).filter(([id, mark]) => cache[id]?.mark !== mark)
    if (!need.length) return
    rpc('avatars', { p_ids: need.map(([id]) => id) }).then((got) => {
      for (const [id, mark] of need) if (got[id]) cache[id] = { mark, src: got[id] }
      try { localStorage.setItem(KEY, JSON.stringify(cache)) } catch { /* cheio: fica só na memória */ }
      redraw((n) => n + 1)
    }).catch(() => {})
  }, [marks])
  return Object.fromEntries((people ?? []).filter((p) => p.photo && cache[p.id]).map((p) => [p.id, cache[p.id].src]))
}
