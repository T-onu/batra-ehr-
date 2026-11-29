import { createClient } from '@supabase/supabase-js'
const url=import.meta.env.VITE_SUPABASE_URL, key=import.meta.env.VITE_SUPABASE_ANON_KEY
export const configured=Boolean(url&&key)
export const supabase=configured?createClient(url,key):null
export const inr=n=>'₹'+Number(n||0).toLocaleString('en-IN')
export const today=()=>{const d=new Date();return d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0')}

// Age text: babies under 1 year show months ("6 M"), everyone else years ("57 Y")
export const ageTxt=(p,long)=>{if(!p)return '';const y=Number(p.age||0),m=Number(p.age_months||0);if(y>0)return y+(long?' Y':'y');if(m>0)return m+(long?' M':'m');return ''}
