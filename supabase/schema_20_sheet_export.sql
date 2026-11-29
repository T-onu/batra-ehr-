-- Step 20 · automatic copy of the hospital data into Google Sheets / Excel (read-only).
-- Readable "export" views live in a private schema that the public API cannot see. A Google Apps Script reads them
-- through one function that needs a secret sync token. The token can only read, never change anything, and can be switched off at any time.
create schema if not exists export;
revoke all on schema export from public, anon, authenticated;

create table if not exists sync_tokens(id uuid primary key default gen_random_uuid(), name text not null, token_hash text not null unique,
  active boolean not null default true, created_at timestamptz not null default now(), last_used_at timestamptz);
alter table sync_tokens enable row level security;            -- no policy: the API can never read this table
revoke all on sync_tokens from anon, authenticated;

create or replace view export.patients as
select p.created_at as "_ts", p.id::text as "_id",
  p.uhid as "UHID", p.legacy_uhid as "Old UHID", p.name as "Patient", nullif(trim(coalesce(p.relation,'')||' '||coalesce(p.father_name,'')),'') as "Father / Husband",
  p.age as "Age", p.sex as "Sex", p.phone as "Phone", p.address as "Address", (p.created_at at time zone 'Asia/Kolkata')::date as "Registered on"
from public.patients p;

create or replace view export.opd as
select v.created_at as "_ts", v.id::text as "_id",
  (v.created_at at time zone 'Asia/Kolkata')::date as "Date", to_char(v.created_at at time zone 'Asia/Kolkata','HH24:MI') as "Time",
  v.visit_no as "OPD No", v.legacy_no as "Old OPD No", p.uhid as "UHID", p.legacy_uhid as "Old UHID", p.name as "Patient", p.age as "Age", p.sex as "Sex", p.phone as "Phone",
  nullif(trim(coalesce(p.relation,'')||' '||coalesce(p.father_name,'')),'') as "Father / Husband", p.address as "Address", v.consultant as "Consultant",
  coalesce(b.subtotal,v.fee) as "Fee", coalesce(b.discount,v.discount) as "Discount", coalesce(b.total,v.fee-v.discount) as "Net amount",
  coalesce(b.paid,v.paid) as "Paid", coalesce(b.total-b.paid,0) as "Balance", pay.modes as "Payment mode", pay.utrs as "Txn / UTR", pay.receipts as "Receipt No", b.bill_no as "Bill No",
  b.issued_by as "Created by", case when b.status='Cancelled' then 'Cancelled' else v.status end as "Status"
from public.visits v join public.patients p on p.id=v.patient_id
left join lateral (select * from public.bills where visit_id=v.id and kind='OPD' order by created_at limit 1) b on true
left join lateral (select string_agg(distinct x.mode,', ') modes, string_agg(distinct nullif(x.txn_ref,''),', ') utrs, string_agg(distinct x.receipt_no,', ') receipts
  from public.payments x where x.bill_id=b.id and x.amount>0) pay on true
where v.kind='OPD';

create or replace view export.opd_investigations as
select b.created_at as "_ts", b.id::text as "_id",
  b.bill_date as "Date", to_char(b.created_at at time zone 'Asia/Kolkata','HH24:MI') as "Time", p.uhid as "UHID", p.legacy_uhid as "Old UHID", p.name as "Patient", p.age as "Age", p.sex as "Sex", p.phone as "Phone",
  v.visit_no as "OPD No", (select string_agg(x->>'d',' + ') from jsonb_array_elements(b.items) x) as "Investigation / Procedure",
  b.subtotal as "Charge", b.discount as "Discount", b.total as "Net amount", b.paid as "Paid", b.total-b.paid as "Balance",
  pay.modes as "Payment mode", pay.utrs as "Txn / UTR", pay.receipts as "Receipt No", b.bill_no as "Bill No", b.issued_by as "Created by", b.status as "Status"
from public.bills b join public.patients p on p.id=b.patient_id left join public.visits v on v.id=b.visit_id
left join lateral (select string_agg(distinct x.mode,', ') modes, string_agg(distinct nullif(x.txn_ref,''),', ') utrs, string_agg(distinct x.receipt_no,', ') receipts
  from public.payments x where x.bill_id=b.id and x.amount>0) pay on true
where b.kind='Investigation';

create or replace view export.ipd as
select coalesce(a.admitted_at,a.created_at) as "_ts", a.id::text as "_id",
  a.adm_no as "IPD No", a.legacy_no as "Old IPD No", a.status as "Status", p.uhid as "UHID", p.legacy_uhid as "Old UHID", p.name as "Patient", p.age as "Age", p.sex as "Sex", p.phone as "Phone",
  nullif(trim(coalesce(p.relation,'')||' '||coalesce(p.father_name,'')),'') as "Father / Husband", a.procedure as "Procedure", a.side as "Eye", a.surgeon as "Surgeon", bd.bed_no as "Bed",
  (a.admitted_at at time zone 'Asia/Kolkata')::date as "Admission date", to_char(a.admitted_at at time zone 'Asia/Kolkata','HH24:MI') as "Admission time", a.planned_date as "Planned date",
  (a.discharged_at at time zone 'Asia/Kolkata')::date as "Discharge date", to_char(a.discharged_at at time zone 'Asia/Kolkata','HH24:MI') as "Discharge time", a.discharge_status as "Patient status",
  coalesce(bl.gross,0) as "Total bill", coalesce(bl.disc,0) as "Discount", coalesce(bl.net,0) as "Net bill",
  coalesce(pm.adv,0) as "Advance / other payments", coalesce(pm.fin,0) as "Final payment", coalesce(pm.tot,0) as "Total received", coalesce(bl.net,0)-coalesce(pm.tot,0) as "Balance",
  case when bl.done then 'Yes' else 'No' end as "Final bill done", bl.finalized_by as "Finalized by", bl.issued_by as "Created by", pm.modes as "Payment mode", pm.utrs as "Txn / UTR", pm.receipts as "Receipt No"
from public.admissions a join public.patients p on p.id=a.patient_id left join public.beds bd on bd.id=a.bed_id
left join lateral (select sum(subtotal) gross, sum(discount) disc, sum(total) net, coalesce(bool_or(finalized_at is not null),false) done, max(finalized_by) finalized_by, max(issued_by) issued_by
  from public.bills where admission_id=a.id and status='Active') bl on true
left join lateral (select sum(x.amount) filter (where not x.is_final) adv, sum(x.amount) filter (where x.is_final) fin, sum(x.amount) tot,
    string_agg(distinct x.mode,', ') filter (where x.amount>0) modes, string_agg(distinct nullif(x.txn_ref,''),', ') utrs, string_agg(distinct x.receipt_no,', ') filter (where x.amount>0) receipts
  from public.payments x join public.bills b2 on b2.id=x.bill_id where b2.admission_id=a.id) pm on true
where a.status in ('Booked','Admitted','Discharged');

create or replace view export.receipts as
select x.created_at as "_ts", x.id::text as "_id",
  x.receipt_no as "Receipt No", (x.created_at at time zone 'Asia/Kolkata')::date as "Date", to_char(x.created_at at time zone 'Asia/Kolkata','HH24:MI') as "Time",
  p.uhid as "UHID", p.name as "Patient", b.bill_no as "Bill No", b.kind as "Bill type", coalesce(v.visit_no,a.adm_no) as "OPD / IPD No",
  x.amount as "Amount", x.mode as "Payment mode", x.txn_ref as "Txn / UTR", x.remarks as "Remarks", x.issued_by as "Issued by",
  case when x.amount<0 then 'Refund / reversal' when x.cancelled_at is not null then 'Cancelled' else 'OK' end as "Status"
from public.payments x join public.bills b on b.id=x.bill_id join public.patients p on p.id=b.patient_id
left join public.visits v on v.id=b.visit_id left join public.admissions a on a.id=b.admission_id;

create or replace view export.optical as
select b.created_at as "_ts", b.id::text as "_id",
  b.bill_date as "Date", to_char(b.created_at at time zone 'Asia/Kolkata','HH24:MI') as "Time", b.bill_no as "Bill No", p.uhid as "UHID", p.name as "Patient", p.phone as "Phone",
  (select string_agg((x->>'d')||' x'||(x->>'q'),', ') from jsonb_array_elements(b.items) x) as "Items", b.subtotal as "Total", b.discount as "Discount", b.returned as "Returned",
  b.total as "Net amount", b.paid as "Paid", b.total-b.paid as "Balance", b.delivery_date as "Delivery date", b.mode as "Payment mode", b.issued_by as "Created by", b.status as "Status"
from public.bills b join public.patients p on p.id=b.patient_id where b.kind='Optical';

create or replace view export.pharmacy as
select b.created_at as "_ts", b.id::text as "_id",
  b.bill_date as "Date", to_char(b.created_at at time zone 'Asia/Kolkata','HH24:MI') as "Time", b.bill_no as "Bill No", p.uhid as "UHID", p.name as "Patient", p.phone as "Phone",
  (select string_agg((x->>'d')||' x'||(x->>'q'),', ') from jsonb_array_elements(b.items) x) as "Items", b.subtotal as "Total", b.discount as "Discount", b.returned as "Returned",
  b.total as "Net amount", b.paid as "Paid", b.total-b.paid as "Balance", b.mode as "Payment mode", b.issued_by as "Created by", b.status as "Status"
from public.bills b join public.patients p on p.id=b.patient_id where b.kind='Pharmacy';

create or replace view export.collection as
select (d.day)::timestamptz as "_ts", d.day::text as "_id", d.day as "Date",
  coalesce(d.opd,0) as "OPD", coalesce(d.inv,0) as "Investigation", coalesce(d.ipd,0) as "IPD", coalesce(d.opt,0) as "Optical", coalesce(d.ph,0) as "Pharmacy", coalesce(d.oth,0) as "Other",
  d.total as "Total", coalesce(d.cash,0) as "Cash", coalesce(d.upi,0) as "UPI", coalesce(d.card,0) as "Card", d.n as "Receipts"
from (select (x.created_at at time zone 'Asia/Kolkata')::date as day,
    sum(x.amount) filter (where b.kind='OPD') opd, sum(x.amount) filter (where b.kind in ('Investigation','IPD Procedure')) inv, sum(x.amount) filter (where b.kind='IPD') ipd,
    sum(x.amount) filter (where b.kind='Optical') opt, sum(x.amount) filter (where b.kind='Pharmacy') ph, sum(x.amount) filter (where b.kind not in ('OPD','Investigation','IPD Procedure','IPD','Optical','Pharmacy')) oth,
    sum(x.amount) total, sum(x.amount) filter (where x.mode='Cash') cash, sum(x.amount) filter (where x.mode='UPI') upi, sum(x.amount) filter (where x.mode='Card') card, count(distinct x.receipt_no) n
  from public.payments x join public.bills b on b.id=x.bill_id group by 1) d;

create or replace view export.stock as
select s.created_at as "_ts", s.id::text as "_id",
  initcap(s.module) as "Module", s.product as "Product", s.generic as "Generic", s.salt as "Salt", s.batch_no as "Batch", s.expiry as "Expiry", s.qty_on_hand as "Quantity",
  s.purchase_price as "Purchase price", s.mrp as "MRP", s.qty_on_hand*s.purchase_price as "Value at cost", s.qty_on_hand*s.mrp as "Value at MRP",
  s.vendor as "Vendor", s.frame_size as "Frame size", s.glass_type as "Glass type", s.purchase_date as "Purchase date"
from public.stock_items s;

revoke all on all tables in schema export from public, anon, authenticated;

create or replace function public.sync_export(p_token text,p_set text,p_offset int default 0,p_limit int default 1000) returns json
language plpgsql security definer set search_path=public as $$
declare t sync_tokens%rowtype; res json; begin
  select * into t from sync_tokens where active and token_hash=encode(sha256(convert_to(coalesce(p_token,''),'utf8')),'hex');
  if not found then raise exception 'Invalid sync token'; end if;
  if p_set not in ('patients','opd','opd_investigations','ipd','receipts','optical','pharmacy','collection','stock') then raise exception 'Unknown data set'; end if;
  if p_limit is null or p_limit<1 or p_limit>5000 then p_limit:=1000; end if;
  update sync_tokens set last_used_at=now() where id=t.id;
  execute format('select coalesce(json_agg(to_json(x)),''[]''::json) from (select * from export.%I order by 1,2 offset %s limit %s) x',p_set,greatest(coalesce(p_offset,0),0),p_limit) into res;
  return res; end $$;
revoke all on function public.sync_export(text,text,int,int) from public;
grant execute on function public.sync_export(text,text,int,int) to anon, authenticated;
