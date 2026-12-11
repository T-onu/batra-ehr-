import { createClient } from '@supabase/supabase-js'
const url=import.meta.env.VITE_SUPABASE_URL, key=import.meta.env.VITE_SUPABASE_ANON_KEY
export const configured=Boolean(url&&key)
export const supabase=configured?createClient(url,key):null
export const inr=n=>'₹'+Number(n||0).toLocaleString('en-IN')
export const today=()=>{const d=new Date();return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')}

// Age text: babies under 1 year show months ("6 M"), everyone else years ("57 Y")
// Age is entered as years + months + weeks + days (all optional), e.g. 1 year 3 months. patients.age holds the years.
export const AGE_FIELDS=[['y','Years',120],['m','Months',11],['w','Weeks',51],['d','Days',30]]
export const AGE_COLS={m:'age_months',w:'age_weeks',d:'age_days'}
export const ageParts=p=>({y:Number(p?.age)>0?String(p.age):'',m:Number(p?.age_months)>0?String(p.age_months):'',w:Number(p?.age_weeks)>0?String(p.age_weeks):'',d:Number(p?.age_days)>0?String(p.age_days):''})
// "1 Y 3 M" (long) or "1y 3m" (short)
export const ageTxt=(p,long)=>{if(!p)return '';return [[p.age,'y','Y'],[p.age_months,'m','M'],[p.age_weeks,'w','W'],[p.age_days,'d','D']].filter(x=>Number(x[0])>0).map(x=>long?x[0]+' '+x[2]:x[0]+x[1]).join(' ')}
export const ageAny=a=>!!a&&['y','m','w','d'].some(k=>a[k]!==''&&a[k]!=null)
// Validates the four boxes; returns an error message or ''
export const ageError=a=>{for(const [k,l,max] of AGE_FIELDS){const v=a?.[k];if(v===''||v==null)continue;const n=Number(v);if(!Number.isInteger(n)||n<0)return `${l}: enter a whole number`;if(n>max)return `${l} must be ${max} or less. Use a bigger unit for a larger age.`}return ''}
// Years to use for the fee rule (0 when only months / weeks / days are given, null when nothing is entered)
export const ageYears=a=>ageAny(a)?(Number(a.y)||0):null
// Columns to save. Baby columns are sent only when used or when they need clearing, so an ordinary edit never touches them.
export const agePatch=(a,prev)=>{const o={};for(const [k,c] of Object.entries(AGE_COLS)){const n=Number(a?.[k])||0;if(n>0)o[c]=n;else if(prev?.[c]!=null)o[c]=null}
  if(!ageAny(a))return {age:null,...o};return {age:Number(a.y)||0,...o}}
