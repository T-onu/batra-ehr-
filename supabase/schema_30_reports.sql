-- Step 30: Reports that always reconcile.
-- Money of a CANCELLED bill is never counted. The report shows a reconciliation block so the cash drawer can still be tied.
create or replace function public.report_summary(p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path=public as $$
declare s timestamptz; e timestamptz; r jsonb;
begin
  if auth.uid() is null or public.my_role() is null then raise exception 'Not allowed'; end if;
  if p_from is null or p_to is null or p_to<p_from then raise exception 'Invalid date range'; end if;
  if p_to-p_from>800 then raise exception 'Date range too long'; end if;
  s:=(p_from::text||' 00:00:00+05:30')::timestamptz; e:=((p_to+1)::text||' 00:00:00+05:30')::timestamptz;
  with pay as (
    select x.amount,coalesce(x.mode,'Cash') mode,x.receipt_no,(x.created_at at time zone 'Asia/Kolkata')::date d,b.status bst,b.kind,
      case b.kind when 'OPD' then 'opd' when 'Investigation' then 'inv' when 'IPD Procedure' then 'inv' when 'IPD' then 'ipd' when 'Optical' then 'opt' when 'Pharmacy' then 'ph' else 'oth' end dept
    from payments x join bills b on b.id=x.bill_id where x.created_at>=s and x.created_at<e),
  live as (select * from pay where bst<>'Cancelled'),
  bl as (select * from bills where bill_date between p_from and p_to and status<>'Cancelled'),
  bl_paid as (select b.id,b.total,b.discount,b.kind,b.bill_date,
      coalesce((select sum(x.amount) from payments x where x.bill_id=b.id and x.created_at<e),0) paid from bl b),
  opt as (select b.id,b.bill_no,b.total,b.patient_id,b.bill_date,
      coalesce((select sum(x.amount) from payments x where x.bill_id=b.id and x.created_at<e),0) paid
      from bills b where b.kind='Optical' and b.status<>'Cancelled' and b.bill_date<=p_to),
  vis as (select v.id,v.patient_id,v.visit_date,
      (p.created_at at time zone 'Asia/Kolkata')::date=v.visit_date
        and not exists(select 1 from visits v2 where v2.patient_id=v.patient_id and v2.kind='OPD' and v2.status<>'Cancelled' and (v2.visit_date,v2.created_at)<(v.visit_date,v.created_at)) is_new
      from visits v join patients p on p.id=v.patient_id where v.kind='OPD' and v.status<>'Cancelled' and v.visit_date between p_from and p_to),
  opdb as (select b.* from bl b where b.kind='OPD'),
  days as (select g::date d from generate_series(p_from::timestamp,p_to::timestamp,interval '1 day') g)
  select jsonb_build_object(
    'collected',coalesce((select sum(amount) from live),0),
    'receipts_in',coalesce((select sum(amount) from live where amount>0),0),
    'refunds_out',coalesce((select -sum(amount) from live where amount<0),0),
    'drawer_total',coalesce((select sum(amount) from pay),0),
    'cancelled_money',coalesce((select sum(amount) from pay where bst='Cancelled'),0),
    'cancelled_receipts',coalesce((select sum(amount) from pay where bst='Cancelled' and amount>0),0),
    'cancelled_refunds',coalesce((select -sum(amount) from pay where bst='Cancelled' and amount<0),0),
    'billed',coalesce((select sum(total) from bl),0),
    'discount',coalesce((select sum(discount) from bl),0),
    'due',coalesce((select sum(total-paid) from bl_paid),0),
    'cancelled_bills',(select count(*) from bills where bill_date between p_from and p_to and status='Cancelled'),
    'by_dept',(select jsonb_object_agg(k,jsonb_build_object('cash',coalesce((select sum(amount) from live where dept=k and mode='Cash'),0),'upi',coalesce((select sum(amount) from live where dept=k and mode='UPI'),0),
        'card',coalesce((select sum(amount) from live where dept=k and mode='Card'),0),'total',coalesce((select sum(amount) from live where dept=k),0))) from unnest(array['opd','inv','ipd','opt','ph','oth']) k),
    'by_mode',coalesce((select jsonb_object_agg(mode,t) from (select coalesce(mode,'Cash') mode,sum(amount) t from live group by 1) q),'{}'),
    'gross',coalesce((select sum(total+discount) from bl_paid),0),
    'received_on_bills',coalesce((select sum(paid) from bl_paid),0),
    'by_kind',coalesce((select jsonb_object_agg(kind,jsonb_build_object('gross',g,'discount',dc,'received',rc,'pending',pn,'n',n)) from
        (select kind,sum(total+discount) g,sum(discount) dc,sum(paid) rc,sum(total-paid) pn,count(*) n from bl_paid group by 1) q),'{}'),
    'days',coalesce((select jsonb_agg(jsonb_build_object('d',days.d,
        'col',coalesce((select sum(amount) from live where live.d=days.d),0),
        'billed',coalesce((select sum(total) from bl where bl.bill_date=days.d),0),
        'gross',coalesce((select sum(total+discount) from bl_paid where bl_paid.bill_date=days.d),0),
        'discount',coalesce((select sum(discount) from bl_paid where bl_paid.bill_date=days.d),0),
        'received',coalesce((select sum(paid) from bl_paid where bl_paid.bill_date=days.d),0),
        'pending',coalesce((select sum(total-paid) from bl_paid where bl_paid.bill_date=days.d),0),
        'n',(select count(*) from bl where bl.bill_date=days.d),
        'dept',(select jsonb_object_agg(k,coalesce((select sum(amount) from live where live.d=days.d and dept=k),0)) from unnest(array['opd','inv','ipd','opt','ph','oth']) k),
        'cancelled_money',coalesce((select sum(amount) from pay where pay.d=days.d and bst='Cancelled'),0)) order by days.d)
      from days where exists(select 1 from pay where pay.d=days.d) or exists(select 1 from bl where bl.bill_date=days.d)),'[]'),
    'optical',jsonb_build_object(
      'sales_in_range',(select count(*) from opt where bill_date between p_from and p_to),
      'billed_in_range',coalesce((select sum(total) from opt where bill_date between p_from and p_to),0),
      'pending_orders',(select count(*) from opt where total-paid>0),
      'pending_amount',coalesce((select sum(total-paid) from opt where total-paid>0),0),
      'advance_held',coalesce((select sum(paid) from opt where total-paid>0 and paid>0),0),
      'advance_orders',(select count(*) from opt where total-paid>0 and paid>0),
      'list',coalesce((select jsonb_agg(jsonb_build_object('bill_no',o.bill_no,'date',o.bill_date,'patient',p.name,'uhid',p.uhid,'total',o.total,'received',o.paid,'pending',o.total-o.paid) order by o.bill_date,o.bill_no)
         from opt o join patients p on p.id=o.patient_id where o.total-o.paid>0),'[]')),
    'counts',jsonb_build_object(
      'new_patients',(select count(*) from patients where created_at>=s and created_at<e),
      'opd_visits',(select count(*) from vis),
      'opd_new',(select count(*) from vis where is_new),
      'opd_revisit',(select count(*) from vis where not is_new),
      'free_followup',(select count(*) from opdb where total=0 and coalesce(discount_authority,'') not like 'Waived%' and coalesce(discount_authority,'') not in ('ECHS','Insurance')),
      'opd_echs',(select count(*) from opdb where discount_authority='ECHS'),
      'opd_insurance',(select count(*) from opdb where discount_authority='Insurance'),
      'opd_other_waiver',(select count(*) from opdb where discount_authority like 'Waived%'),
      'inv_echs',(select count(*) from bl where kind in ('Investigation','IPD Procedure') and fee_category='ECHS'),
      'inv_insurance',(select count(*) from bl where kind in ('Investigation','IPD Procedure') and fee_category='Insurance'),
      'adm_new',(select count(*) from admissions where status<>'Cancelled' and cancelled_at is null and created_at>=s and created_at<e),
      'adm_discharged',(select count(*) from admissions where status='Discharged' and discharged_at>=s and discharged_at<e),
      'adm_echs',(select count(*) from admissions where status<>'Cancelled' and cancelled_at is null and created_at>=s and created_at<e and category='ECHS'),
      'adm_insurance',(select count(*) from admissions where status<>'Cancelled' and cancelled_at is null and created_at>=s and created_at<e and category='Insurance'),
      'adm_cash',(select count(*) from admissions where status<>'Cancelled' and cancelled_at is null and created_at>=s and created_at<e and coalesce(category,'Cash')='Cash')))
  into r;
  return r;
end $$;
revoke all on function public.report_summary(date,date) from public, anon;
grant execute on function public.report_summary(date,date) to authenticated, service_role;

-- Sheet "Daily Collection": same definition (cancelled-bill money excluded)
create or replace view export.collection as
select (d.day)::timestamptz as "_ts", d.day::text as "_id", d.day as "Date",
  coalesce(d.opd,0) as "OPD", coalesce(d.inv,0) as "Investigation", coalesce(d.ipd,0) as "IPD", coalesce(d.opt,0) as "Optical", coalesce(d.ph,0) as "Pharmacy", coalesce(d.oth,0) as "Other",
  d.total as "Total", coalesce(d.cash,0) as "Cash", coalesce(d.upi,0) as "UPI", coalesce(d.card,0) as "Card", d.n as "Receipts"
from (select (x.created_at at time zone 'Asia/Kolkata')::date as day,
    sum(x.amount) filter (where b.kind='OPD') opd, sum(x.amount) filter (where b.kind in ('Investigation','IPD Procedure')) inv, sum(x.amount) filter (where b.kind='IPD') ipd,
    sum(x.amount) filter (where b.kind='Optical') opt, sum(x.amount) filter (where b.kind='Pharmacy') ph, sum(x.amount) filter (where b.kind not in ('OPD','Investigation','IPD Procedure','IPD','Optical','Pharmacy')) oth,
    sum(x.amount) total, sum(x.amount) filter (where x.mode='Cash') cash, sum(x.amount) filter (where x.mode='UPI') upi, sum(x.amount) filter (where x.mode='Card') card, count(distinct x.receipt_no) n
  from public.payments x join public.bills b on b.id=x.bill_id where b.status<>'Cancelled' group by 1) d;
