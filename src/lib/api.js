import { useCallback, useEffect, useRef, useState } from 'react'
import { createClient } from '@supabase/supabase-js'
import { SUPABASE_KEY, SUPABASE_URL } from '../supabaseConfig'

export const configured = Boolean(SUPABASE_URL && SUPABASE_KEY)
export const supabase = configured ? createClient(SUPABASE_URL, SUPABASE_KEY) : null

export async function rpc(name, args) {
  const { data, error } = await supabase.rpc(name, args)
  if (error) throw new Error(/fetch/i.test(error.message) ? 'Sem conexão. Tente de novo.' : error.message)
  return data
}

export async function fn(name, body) {
  const { data, error } = await supabase.functions.invoke(name, { body })
  if (error) {
    const detail = await error.context?.json?.().catch(() => null)
    throw new Error(detail?.error || 'Sem conexão. Tente de novo.')
  }
  return data
}

// Lê uma função do banco, atualiza a cada minuto e quando o app volta ao foco.
export function useRpc(name, args) {
  const [state, setState] = useState({ data: null, error: null })
  const key = name + JSON.stringify(args ?? null)
  const current = useRef(key)
  current.current = key
  const reload = useCallback(async () => {
    try {
      const data = await rpc(name, args)
      if (current.current === key) setState({ data, error: null })
    } catch (e) {
      if (current.current === key) setState((s) => ({ ...s, error: e.message }))
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [key])
  useEffect(() => {
    setState({ data: null, error: null })
    reload()
    const tick = () => document.visibilityState === 'visible' && reload()
    const id = setInterval(tick, 60000)
    document.addEventListener('visibilitychange', tick)
    return () => { clearInterval(id); document.removeEventListener('visibilitychange', tick) }
  }, [reload])
  return { ...state, reload }
}
