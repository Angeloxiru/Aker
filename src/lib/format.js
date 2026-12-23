const nf = (o) => new Intl.NumberFormat('pt-BR', o)
const money = nf({ style: 'currency', currency: 'BRL' })
const percent = nf({ style: 'percent', minimumFractionDigits: 2, maximumFractionDigits: 2, signDisplay: 'exceptZero' })
export const brl = (v) => (v == null ? 'sem preço' : money.format(v))
export const pct = (v) => percent.format(v ?? 0)
export const int = (v) => nf({}).format(v)
const TZ = 'America/Sao_Paulo'
// vencimento da taxa do mês que contém a data
export const dueOf = (iso, s) => `${iso.slice(0, 7)}-${String(s.fee_day ?? 10).padStart(2, '0')}`
export const day = (iso) => (iso ? iso.slice(0, 10).split('-').reverse().join('/') : '')
export const dayShort = (iso) => day(iso).slice(0, 5)
export const time = (ts) => new Date(ts).toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit', timeZone: TZ })
export const stamp = (ts) => new Date(ts).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit', timeZone: TZ })
export const monthName = (iso) =>
  new Date(iso + 'T12:00:00').toLocaleDateString('pt-BR', { month: 'long', year: 'numeric' })
export const addMonths = (iso, n) => {
  const [y, m] = iso.split('-').map(Number)
  return new Date(Date.UTC(y, m - 1 + n, 1)).toISOString().slice(0, 10)
}
export const monthOf = (iso) => iso.slice(0, 8) + '01'
export const clampMonth = (iso, s) =>
  monthOf(iso) < monthOf(s.start_date) ? monthOf(s.start_date) : monthOf(iso) > monthOf(s.end_date) ? monthOf(s.end_date) : monthOf(iso)
// Aceita "12,50" e "12.50"
export const num = (s) => { const v = Number(String(s).trim().replace(/\.(?=\d{3}(\D|$))/g, '').replace(',', '.')); return Number.isFinite(v) ? v : NaN }
