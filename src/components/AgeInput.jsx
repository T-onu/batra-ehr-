import { AGE_FIELDS } from '../lib/supabase'
// Four small boxes: years, months, weeks, days. Fill only what applies, e.g. 1 year 3 months.
export default function AgeInput({value,onChange}){
  return <div><label className="lbl">Age</label>
    <div className="grid grid-cols-4 gap-2">{AGE_FIELDS.map(([k,l,max])=><div key={k}><input className="inp" type="number" inputMode="numeric" min="0" max={max} placeholder="0" value={value[k]??''} onChange={e=>onChange({...value,[k]:e.target.value})} aria-label={l}/><div className="mt-0.5 text-center text-[10px] font-semibold uppercase tracking-wide text-slate-400">{l}</div></div>)}</div>
    <div className="mt-0.5 text-[11px] text-slate-400">Fill what applies, e.g. 1 year 3 months, or only days for a newborn.</div></div>
}
