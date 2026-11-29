-- Step 22 · ECHS / Insurance number on waived OPD visits, and remarks on investigation / procedure orders.
alter table bills add column if not exists remarks text, add column if not exists waiver_ref text;
drop function if exists public.order_investigations(uuid,text,uuid,jsonb,numeric,text,numeric,text,text);
create function public.order_investigations(p_patient uuid,p_ctx text,p_adm uuid,p_items jsonb,p_discount numeric,p_authority text,p_paid numeric,p_mode text,p_ref text default null,p_remarks text default null)
returns uuid language plpgsql security definer set search_path=public as $$
declare it jsonb; sub numeric:=0; d numeric:=coalesce(p_discount,0); c numeric; b uuid; begin
  if public.my_role() not in ('Doctor','Billing','Admin','Super Admin') then raise exception 'Your role cannot create investigation bills'; end if;
  if public.my_role()='Doctor' and (coalesce(p_paid,0)>0 or coalesce(p_discount,0)>0) then raise exception 'Doctors cannot take payments or give discounts'; end if;
  if p_ctx not in ('OPD','IPD') then raise exception 'Select OPD or IPD'; end if;
  if p_ctx='IPD' and (p_adm is null or not exists(select 1 from admissions where id=p_adm and patient_id=p_patient and status in ('Admitted','Discharged')))
    then raise exception 'Select this patient''s admission for an IPD order'; end if;
  if jsonb_array_length(coalesce(p_items,'[]'::jsonb))=0 then raise exception 'Select at least one item'; end if;
  for it in select value from jsonb_array_elements(p_items) loop
    if coalesce(trim(it->>'name'),'')='' then raise exception 'Item name is required'; end if;
    c:=(it->>'charge')::numeric; if c is null or c<0 then raise exception 'Enter a charge for every item'; end if; sub:=sub+c; end loop;
  if d<0 or d>sub then raise exception 'Invalid discount'; end if;
  if d>0 and coalesce(trim(p_authority),'')='' then raise exception 'The discount authority name is required'; end if;
  if coalesce(p_paid,0)>sub-d then raise exception 'Paid amount exceeds the total'; end if;
  insert into bills(patient_id,kind,items,subtotal,discount,total,mode,discount_authority,remarks)
    values(p_patient,case p_ctx when 'OPD' then 'Investigation' else 'IPD Procedure' end,
      (select jsonb_agg(jsonb_build_object('d',x->>'name','q',1,'r',(x->>'charge')::numeric)) from jsonb_array_elements(p_items) x),
      sub,d,sub-d,coalesce(p_mode,'Cash'),nullif(trim(p_authority),''),nullif(trim(p_remarks),'')) returning id into b;
  insert into investigations(patient_id,context,admission_id,name,category,charge,bill_id)
    select p_patient,p_ctx,case when p_ctx='IPD' then p_adm end,x->>'name',x->>'category',(x->>'charge')::numeric,b from jsonb_array_elements(p_items) x;
  update bills set admission_id=case when p_ctx='IPD' then p_adm end where id=b;
  if coalesce(p_paid,0)>0 then insert into payments(bill_id,amount,mode,txn_ref) values(b,p_paid,coalesce(p_mode,'Cash'),nullif(trim(p_ref),'')); end if;
  return b; end $$;
drop function if exists public.register_opd(uuid,text,int,text,text,text,text,numeric,text,numeric,text,text,text,text,text);
create function public.register_opd(p_patient uuid,p_name text,p_age int,p_sex text,p_phone text,p_address text,p_consultant text,p_discount numeric,p_authority text,p_paid numeric,p_mode text,p_father text default null,p_relation text default 'S/O',p_ref text default null,p_category text default null,p_waiver_ref text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare pid uuid:=p_patient; u text; v visits%rowtype; info jsonb; fee numeric; d numeric:=coalesce(p_discount,0); b uuid; today date:=(now() at time zone 'Asia/Kolkata')::date;
  cat text:=nullif(trim(coalesce(p_category,'')),''); auth text:=nullif(trim(p_authority),''); paid numeric:=coalesce(p_paid,0); begin
  if public.my_role() not in ('Reception','Billing','Admin','Super Admin') then raise exception 'Your role cannot register patients'; end if;
  if pid is not null and not exists(select 1 from patients where id=pid) then raise exception 'Patient not found'; end if;
  if cat is not null and cat not in ('ECHS','Insurance','Other') then raise exception 'Unknown fee category'; end if;
  info:=public.opd_fee_info(pid,p_age,p_consultant); fee:=(info->>'fee')::numeric;
  if cat is not null then                      -- ECHS / Insurance / Other: the consultation fee is fully waived
    if cat='Other' and auth is null then raise exception 'Enter the reason / authority for the waiver'; end if;
    if cat in ('ECHS','Insurance') and nullif(trim(coalesce(p_waiver_ref,'')),'') is null then raise exception '% number is required',case when cat='ECHS' then 'ECHS card / reference' else 'Insurance policy / claim' end; end if;
    d:=fee; paid:=0; auth:=case when cat='Other' then 'Waived - '||auth else cat end; end if;
  if pid is null then
    if coalesce(trim(p_name),'')='' then raise exception 'Patient name is required'; end if;
    insert into patients(name,age,sex,phone,address,father_name,relation) values(trim(p_name),p_age,p_sex,nullif(trim(p_phone),''),nullif(trim(p_address),''),nullif(trim(p_father),''),coalesce(nullif(trim(p_relation),''),'S/O')) returning id,uhid into pid,u;
  else select uhid into u from patients where id=pid; end if;
  if d<0 or d>fee then raise exception 'Invalid discount'; end if;
  if d>0 and auth is null then raise exception 'The discount authority name is required'; end if;
  if paid<0 or paid>fee-d then raise exception 'Paid amount exceeds the fee'; end if;
  insert into visits(patient_id,kind,consultant,visit_date) values(pid,'OPD',nullif(trim(p_consultant),''),today) returning * into v;
  insert into bills(patient_id,visit_id,kind,items,subtotal,discount,total,mode,discount_authority,bill_date,waiver_ref)
    values(pid,v.id,'OPD',jsonb_build_array(jsonb_build_object('d',case when cat is not null then 'OPD Consultation ('||cat||' - fee waived)' when fee=0 then 'OPD Consultation (free follow-up)' else 'OPD Consultation' end,'q',1,'r',fee)),fee,d,fee-d,coalesce(p_mode,'Cash'),auth,today,case when cat is not null then nullif(trim(p_waiver_ref),'') end) returning id into b;
  if paid>0 then insert into payments(bill_id,amount,mode,txn_ref) values(b,paid,coalesce(p_mode,'Cash'),nullif(trim(p_ref),'')); end if;
  return jsonb_build_object('patient_id',pid,'uhid',u,'visit_id',v.id,'visit_no',v.visit_no,'bill_id',b,'fee',fee,'reason',info->>'reason'); end $$;


-- keep the Google Sheet copy in step (new columns are added at the end)
create or replace view export.opd as
select v.created_at as "_ts", v.id::text as "_id",
  (v.created_at at time zone 'Asia/Kolkata')::date as "Date", to_char(v.created_at at time zone 'Asia/Kolkata','HH24:MI') as "Time",
  v.visit_no as "OPD No", v.legacy_no as "Old OPD No", p.uhid as "UHID", p.legacy_uhid as "Old UHID", p.name as "Patient", p.age as "Age", p.sex as "Sex", p.phone as "Phone",
  nullif(trim(coalesce(p.relation,'')||' '||coalesce(p.father_name,'')),'') as "Father / Husband", p.address as "Address", v.consultant as "Consultant",
  coalesce(b.subtotal,v.fee) as "Fee", coalesce(b.discount,v.discount) as "Discount", coalesce(b.total,v.fee-v.discount) as "Net amount",
  coalesce(b.paid,v.paid) as "Paid", coalesce(b.total-b.paid,0) as "Balance", pay.modes as "Payment mode", pay.utrs as "Txn / UTR", pay.receipts as "Receipt No", b.bill_no as "Bill No",
  b.issued_by as "Created by", case when b.status='Cancelled' then 'Cancelled' else v.status end as "Status",
  case when b.waiver_ref is not null or b.discount_authority like 'Waived%' then b.discount_authority end as "Fee category", b.waiver_ref as "ECHS / Insurance No"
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
  pay.modes as "Payment mode", pay.utrs as "Txn / UTR", pay.receipts as "Receipt No", b.bill_no as "Bill No", b.issued_by as "Created by", b.status as "Status", b.remarks as "Remarks"
from public.bills b join public.patients p on p.id=b.patient_id left join public.visits v on v.id=b.visit_id
left join lateral (select string_agg(distinct x.mode,', ') modes, string_agg(distinct nullif(x.txn_ref,''),', ') utrs, string_agg(distinct x.receipt_no,', ') receipts
  from public.payments x where x.bill_id=b.id and x.amount>0) pay on true
where b.kind='Investigation';
