import { createClient } from '@supabase/supabase-js'
const url = import.meta.env.VITE_SUPABASE_URL, key = import.meta.env.VITE_SUPABASE_ANON_KEY
export const configured = Boolean(url && key)
export const supabase = configured ? createClient(url, key) : null
export const inr = n => '₹' + Number(n || 0).toLocaleString('en-IN')
export const today = () => { const d = new Date(); return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0') }

// Age text: babies under 1 year show months ("6 M"), everyone else years ("57 Y")
export const AGE_UNITS = { Years: { col: null, min: 0, max: 120, s: 'y', l: ' Y' }, Months: { col: 'age_months', min: 1, max: 11, s: 'm', l: ' M' }, Weeks: { col: 'age_weeks', min: 1, max: 51, s: 'w', l: ' W' }, Days: { col: 'age_days', min: 1, max: 30, s: 'd', l: ' D' } }
// Which unit a patient's age is stored in, and its value
export const ageUnitOf = p => { if (p && !(Number(p.age) > 0)) { for (const [u, c] of Object.entries(AGE_UNITS)) if (c.col && Number(p[c.col]) > 0) return u } return 'Years' }
export const ageValue = p => { if (!p) return ''; const u = ageUnitOf(p); return u === 'Years' ? (p.age ?? '') : p[AGE_UNITS[u].col] }
// Age text: babies show "10 D", "3 W" or "6 M"; everyone else "57 Y"
export const ageTxt = (p, long) => { if (!p) return ''; const u = ageUnitOf(p), v = ageValue(p); if (u === 'Years') return Number(v) > 0 ? v + (long ? ' Y' : 'y') : ''; const c = AGE_UNITS[u]; return v + (long ? c.l : c.s) }
// Validates an age entry; returns an error message or ''
export const ageError = (unit, raw) => {
  if (raw === '' || raw == null) return ''; const n = Number(raw), c = AGE_UNITS[unit]; if (!c) return 'Choose a unit'; if (!Number.isInteger(n) || n < 0) return 'Enter the age as a whole number'
  if (unit === 'Years') return n > 120 ? 'Enter a valid age' : ''; if (n < c.min || n > c.max) return `${unit} must be between ${c.min} and ${c.max}. For a larger age, choose a bigger unit.`; return ''
}
// Columns to save: years in age (0 for a baby), and only the chosen baby unit filled
// Baby-unit columns are sent only when they are used or need clearing, so an ordinary edit never touches them
export const agePatch = (unit, raw, prev) => {
  const o = {}; for (const c of Object.values(AGE_UNITS)) if (c.col && (prev?.[c.col] != null || c.col === AGE_UNITS[unit]?.col)) o[c.col] = null
  if (raw === '' || raw == null) return { age: null, ...o }; const n = Number(raw); if (unit === 'Years') return { age: n, ...o }; return { age: 0, ...o, [AGE_UNITS[unit].col]: n }
}