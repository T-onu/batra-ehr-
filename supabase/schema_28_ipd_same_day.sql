-- Step 28 · Cancel and add again on the same day keeps the same IPD number and carries the bill / advance over.
-- A patient who comes back a day or more later gets a new number, as before.
-- Also: after an IPD final bill is cancelled, the same admission can be finalized again.
alter table admissions add column if not exists cancelled_at timestamptz;
create or replace function public.admission_guard() returns trigger language plpgsql security definer set search_path=public as $$
declare m boolean; prev record; begin
  if tg_op='INSERT' then
    -- If this patient's admission was cancelled TODAY and the patient is added again, the new admission keeps the same IPD number
    select id,adm_no into prev from admissions where patient_id=new.patient_id and status='Cancelled' and adm_no ~ '^IP[0-9]{9}$' and (cancelled_at at time zone 'Asia/Kolkata')::date=(now() at time zone 'Asia/Kolkata')::date order by cancelled_at desc limit 1;
    if found then
      update admissions set adm_no=prev.adm_no||'-C'||(select count(*)+1 from admissions where adm_no like prev.adm_no||'-C%') where id=prev.id;
      new.adm_no:=prev.adm_no;
    else new.adm_no:=public.next_adm_no((now() at time zone 'Asia/Kolkata')::date); end if; end if;
  if new.status='Admitted' then
    if new.bed_id is null then raise exception 'A bed is required to admit a patient'; end if;
    if new.admitted_at is null then new.admitted_at:=now(); end if;
    select multi into m from beds where id=new.bed_id;
    if not m and exists(select 1 from admissions where bed_id=new.bed_id and status='Admitted' and id<>new.id) then
      raise exception 'This bed is already occupied'; end if; end if;
  if tg_op='UPDATE' and new.status='Cancelled' and old.status is distinct from 'Cancelled' then new.cancelled_at:=now(); end if;
  return new; end $$;



create or replace function public.admission_carry_over() returns trigger language plpgsql security definer set search_path=public as $$
declare prev uuid; begin
  select id into prev from admissions where patient_id=new.patient_id and status='Cancelled' and adm_no like new.adm_no||'-C%' order by cancelled_at desc nulls last limit 1;
  if prev is not null then update bills set admission_id=new.id where admission_id=prev and status='Active'; end if;
  return new; end $$;
drop trigger if exists trg_a_carry on admissions;
create trigger trg_a_carry after insert on admissions for each row execute function public.admission_carry_over();

drop function if exists public.ipd_finalize(uuid,numeric,text,numeric,text,text,text,text);
create function public.ipd_finalize(p_adm uuid,p_discount numeric,p_authority text,p_paid numeric,p_mode text,p_ref text,p_status text,p_remarks text default null) returns uuid language plpgsql security definer set search_path=public as $$
declare ib uuid; rno text; remain numeric:=coalesce(p_paid,0); r record; take numeric; due numeric; who text; begin
  if public.my_role() not in ('Billing','Admin','Super Admin') then raise exception 'Your role cannot finalize an IPD bill'; end if;
  if (select status from admissions where id=p_adm) not in ('Admitted','Discharged') then raise exception 'Only an admitted or discharged patient can be finalized'; end if;
  if exists(select 1 from bills where admission_id=p_adm and finalized_at is not null and status='Active') then raise exception 'This IPD bill is already finalized'; end if;
  ib:=public.ipd_add_service(p_adm,'[]'::jsonb,p_discount,p_authority);
  if nullif(trim(coalesce(p_remarks,'')),'') is not null then update bills set remarks=trim(p_remarks) where id=ib; end if;
  if remain>0 then
    rno:=public.next_receipt_no('RV');
    for r in select id,total-paid as due from bills where admission_id=p_adm and status='Active' and total-paid>0 order by created_at,id loop
      exit when remain<=0; take:=least(r.due,remain);
      insert into payments(bill_id,amount,mode,remarks,receipt_no,txn_ref,is_final) values(r.id,take,coalesce(p_mode,'Cash'),'Final payment',rno,nullif(trim(p_ref),''),true); remain:=remain-take; end loop;
    if remain>0 then raise exception 'Payment is more than the balance'; end if;
  end if;
  select coalesce(sum(total-paid),0) into due from bills where admission_id=p_adm and status='Active';
  if due<>0 then raise exception 'The balance must be zero to finalize (current balance: %). Collect the payment or refund the advance first.',due; end if;
  select case when name is null or name=email then email else name||' ('||email||')' end into who from profiles where id=auth.uid();
  update admissions set status='Discharged',discharged_at=coalesce(discharged_at,now()),discharge_status=coalesce(nullif(trim(p_status),''),discharge_status,'Discharged to Home') where id=p_adm;
  update bills set finalized_at=now(),finalized_by=who where admission_id=p_adm and status='Active';
  return ib; end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
grant execute on function public.sync_export(text,text,int,int) to anon;
