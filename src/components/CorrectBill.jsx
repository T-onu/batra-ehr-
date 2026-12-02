import { useEffect, useState } from 'react'
import { X } from 'lucide-react'
import { supabase, inr } from '../lib/supabase'
const MODES=['Cash','UPI','Card']
// Admin-only: fix a bill's items, discount and payments while keeping its date, bill number and receipt numbers.
export default function CorrectBill({bill,onClose,onDone}){
  const canItems=['OPD','Investigation'].includes(bill.kind)
  const [items,setItems]=useState((bill.items||[]).map(x=>({...x}))),[disc,setDisc]=useState(String(bill.discount||0)),[pays,setPays]=useState(null),[reason,setReason]=useState(''),[err,setErr]=useState(''),[busy,setBusy]=useState(false)
  useEffect(()=>{supabase.from('payments').select('id,receipt_no,amount,mode,txn_ref,created_at,cancelled_at,reverses').eq('bill_id',bill.id).order('created_at').then(({data})=>setPays((data||[]).filter(p=>!p.cancelled_at&&!p.reverses&&Number(p.amount)>0).map(p=>({...p,amount:String(p.amount),txn_ref:p.txn_ref||''}))))},[bill.id])
  const sub=canItems?items.reduce((a,x)=>a+(+x.q||0)*(+x.r||0),0):Number(bill.subtotal),d=+disc||0,total=sub-d
  const paid=(pays||[]).reduce((a,p)=>a+(+p.amount||0),0)
  const setItem=(i,k,v)=>setItems(items.map((x,j)=>j===i?{...x,[k]:v}:x))
  const setPay=(i,k,v)=>setPays(pays.map((x,j)=>j===i?{...x,[k]:v}:x))
  const save=async()=>{setErr('')
    if(reason.trim().length<3)return setErr('Enter the reason for the correction')
    if(canItems){if(!items.length)return setErr('A bill needs at least one item');for(const x of items){if(!String(x.d||'').trim())return setErr('Every item needs a description');if(!(+x.q>0))return setErr('Quantity must be more than 0');if(!(+x.r>=0)||x.r==='')return setErr('Enter a valid rate')}}
    if(d<0||d>sub)return setErr('Discount must be between 0 and the bill amount')
    for(const p of pays){if(!(+p.amount>0))return setErr(`Enter a valid amount for receipt ${p.receipt_no}`);if(p.mode!=='Cash'&&!String(p.txn_ref).trim())return setErr(`Enter the transaction reference for receipt ${p.receipt_no}`)}
    if(paid>total)return setErr(`Received amount ${inr(paid)} is more than the bill total ${inr(total)}. Reduce the payment amount too.`)
    setBusy(true)
    const {data,error}=await supabase.rpc('correct_bill',{p_bill:bill.id,p_reason:reason.trim(),p_items:canItems?items.map(x=>({...x,q:+x.q,r:+x.r})):null,p_discount:d,p_payments:pays.map(p=>({id:p.id,amount:+p.amount,mode:p.mode,txn_ref:p.txn_ref}))})
    setBusy(false);if(error)return setErr(error.message);onDone(data)}
  return <div className="fixed inset-0 z-40 grid place-items-end bg-slate-900/40 backdrop-blur-sm sm:place-items-center sm:p-4"><div className="card max-h-[92dvh] w-full max-w-xl space-y-4 overflow-y-auto rounded-b-none p-5 sm:rounded-b-2xl">
    <div className="flex items-center justify-between"><h2 className="font-extrabold text-navy">Correct bill {bill.bill_no}</h2><button onClick={onClose} aria-label="Close"><X size={18}/></button></div>
    <p className="rounded-xl bg-blue-50 px-3 py-2 text-xs text-blue-800">The bill date <b>{bill.bill_date}</b>, the bill number and the receipt numbers will not change. Every correction is recorded in the audit log with your reason.</p>
    <div><div className="lbl">Items {!canItems&&<span className="font-normal normal-case text-slate-400">(cannot be changed for a {bill.kind} bill, because stock or the admission depends on them)</span>}</div>
      <div className="space-y-2">{items.map((x,i)=><div key={i} className="grid grid-cols-[1fr_64px_88px] gap-2"><input className="inp" disabled={!canItems} value={x.d||''} onChange={e=>setItem(i,'d',e.target.value)} aria-label="Description"/><input className="inp" type="number" min="1" disabled={!canItems} value={x.q} onChange={e=>setItem(i,'q',e.target.value)} aria-label="Quantity"/><input className="inp" type="number" min="0" disabled={!canItems} value={x.r} onChange={e=>setItem(i,'r',e.target.value)} aria-label="Rate"/></div>)}</div>
      {canItems&&<div className="mt-1 text-[11px] text-slate-400">Description · Quantity · Rate (₹)</div>}</div>
    <div><label className="lbl">Discount (₹)</label><input className="inp" type="number" min="0" value={disc} onChange={e=>setDisc(e.target.value)}/></div>
    <div><div className="lbl">Payments received on this bill</div>
      {pays==null?<p className="text-xs text-slate-400">Loading…</p>:pays.length===0?<p className="text-xs text-slate-400">No live payments on this bill.</p>:<div className="space-y-2">{pays.map((p,i)=><div key={p.id} className="rounded-xl border border-slate-200 p-3"><div className="mb-2 text-xs font-bold text-slate-500">Receipt {p.receipt_no} · {new Date(p.created_at).toLocaleDateString('en-GB')}</div>
        <div className="grid grid-cols-2 gap-2"><div><label className="lbl">Amount (₹)</label><input className="inp" type="number" min="1" value={p.amount} onChange={e=>setPay(i,'amount',e.target.value)}/></div><div><label className="lbl">Mode</label><select className="inp" value={p.mode} onChange={e=>setPay(i,'mode',e.target.value)}>{[...new Set([...MODES,p.mode])].map(m=><option key={m}>{m}</option>)}</select></div></div>
        {p.mode!=='Cash'&&<div className="mt-2"><label className="lbl">{p.mode==='UPI'?'UPI Txn / UTR number *':'Card slip no. or last 4 digits *'}</label><input className="inp" value={p.txn_ref} onChange={e=>setPay(i,'txn_ref',e.target.value)}/></div>}</div>)}</div>}</div>
    <div className="grid grid-cols-3 gap-2 rounded-xl bg-slate-50 p-3 text-center text-sm"><div><div className="text-[11px] text-slate-500">Bill total</div><b>{inr(total)}</b></div><div><div className="text-[11px] text-slate-500">Received</div><b>{inr(paid)}</b></div><div><div className="text-[11px] text-slate-500">Due</div><b className={total-paid>0?'text-red-600':'text-emerald-600'}>{inr(Math.max(total-paid,0))}</b></div></div>
    <div><label className="lbl">Reason for the correction *</label><input className="inp" value={reason} onChange={e=>setReason(e.target.value)} placeholder="e.g. Wrong rate entered, patient paid by UPI"/></div>
    {err&&<p className="rounded-xl bg-red-50 px-3 py-2 text-sm text-red-600">{err}</p>}
    <div className="flex gap-2"><button className="btn flex-1" disabled={busy||pays==null} onClick={save}>{busy?'Saving…':'Save correction'}</button><button className="rounded-xl border border-slate-200 px-4 text-sm font-semibold text-slate-600" onClick={onClose}>Cancel</button></div>
  </div></div>}
