-- Step 26 · (1) discount while receiving a payment, (2) remarks on the IPD final bill,
-- (3) cancelling a bill now refunds its receipts so the money reports always agree.
alter table bills add column if not exists remarks text;

-- (1) Money Receipt: give a discount on a pending bill while receiving the payment
drop function if exists public.receive_payment(uuid,uuid,numeric,text,text,text);
create function public.receive_payment(p_patient uuid,p_bill uuid,p_amount numeric,p_mode text,p_remarks text,p_ref text default null,p_discount numeric default 0,p_authority text default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare rno text; amt numeric:=coalesce(p_amount,0); remain numeric; b record; bl bills%rowtype; take numeric; cnt int:=0; d numeric:=coalesce(p_discount,0); auth text:=nullif(trim(coalesce(p_authority,'')),''); begin
  if public.my_role() not in ('Billing','Admin','Super Admin') then raise exception 'Your role cannot receive payments'; end if;
  if d<0 or amt<0 then raise exception 'Invalid amount'; end if;
  if d=0 and amt<=0 then raise exception 'Enter an amount greater than 0'; end if;
  remain:=amt;
  if d>0 then
    if p_bill is null then raise exception 'Select a specific bill to give a discount'; end if;
    select * into bl from bills where id=p_bill and patient_id=p_patient for update;
    if not found then raise exception 'Bill not found for this patient'; end if;
    if bl.status<>'Active' then raise exception 'A discount cannot be given on a cancelled bill'; end if;
    if bl.kind='IPD' then raise exception 'Give the discount for an IPD bill in IPD Final Bill'; end if;
    if auth is null then raise exception 'The discount authority name is required'; end if;
    if d>bl.total-bl.paid then raise exception 'Discount is more than the pending balance'; end if;
    update bills set discount=discount+d,total=total-d,discount_authority=case when coalesce(discount_authority,'')='' then auth else discount_authority||', '||auth end where id=p_bill; end if;
  if amt>0 then
    rno:=public.next_receipt_no('RV');
    if p_bill is not null then
      if not exists(select 1 from bills where id=p_bill and patient_id=p_patient) then raise exception 'Bill not found for this patient'; end if;
      insert into payments(bill_id,amount,mode,remarks,receipt_no,txn_ref) values(p_bill,amt,coalesce(p_mode,'Cash'),nullif(trim(p_remarks),''),rno,nullif(trim(p_ref),'')); cnt:=1;
    else
      for b in select id,total-paid as due from bills where patient_id=p_patient and status='Active' and total-paid>0 order by created_at,id loop
        exit when remain<=0; take:=least(b.due,remain);
        insert into payments(bill_id,amount,mode,remarks,receipt_no,txn_ref) values(b.id,take,coalesce(p_mode,'Cash'),nullif(trim(p_remarks),''),rno,nullif(trim(p_ref),'')); remain:=remain-take; cnt:=cnt+1; end loop;
      if remain>0 then raise exception 'Amount exceeds the total pending dues'; end if;
    end if; end if;
  return jsonb_build_object('receipt_no',rno,'amount',amt,'discount',d,'rows',cnt); end $$;

-- (2) IPD final bill with remarks
drop function if exists public.ipd_finalize(uuid,numeric,text,numeric,text,text,text);
create function public.ipd_finalize(p_adm uuid,p_discount numeric,p_authority text,p_paid numeric,p_mode text,p_ref text,p_status text,p_remarks text default null) returns uuid language plpgsql security definer set search_path=public as $$
declare ib uuid; rno text; remain numeric:=coalesce(p_paid,0); r record; take numeric; due numeric; who text; begin
  if public.my_role() not in ('Billing','Admin','Super Admin') then raise exception 'Your role cannot finalize an IPD bill'; end if;
  if (select status from admissions where id=p_adm) not in ('Admitted','Discharged') then raise exception 'Only an admitted or discharged patient can be finalized'; end if;
  if exists(select 1 from bills where admission_id=p_adm and finalized_at is not null) then raise exception 'This IPD bill is already finalized'; end if;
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

-- (3) Cancelling a bill: refund its receipts first (one refund receipt), then cancel
create or replace function public.cancel_bill(p_bill uuid,p_reason text) returns jsonb language plpgsql security definer set search_path=public as $$
declare b bills%rowtype; r record; rno text; remaining numeric; take numeric; tot numeric:=0; begin
  if not public.is_admin() then raise exception 'Only an Admin can cancel a bill'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'A reason is required to cancel a bill'; end if;
  select * into b from bills where id=p_bill for update;
  if not found then raise exception 'Bill not found'; end if;
  if b.status='Cancelled' then raise exception 'This bill is already cancelled'; end if;
  remaining:=greatest(b.paid,0);
  if remaining>0 then
    rno:=public.next_receipt_no('RF');
    for r in select * from payments where bill_id=p_bill and amount>0 and cancelled_at is null order by created_at desc,id loop
      exit when remaining<=0; take:=least(r.amount,remaining);
      if take=r.amount then update payments set cancelled_at=now(),cancelled_by=auth.uid(),cancel_reason='Bill cancelled: '||trim(p_reason) where id=r.id; end if;
      insert into payments(bill_id,amount,mode,remarks,receipt_no,reverses) values(p_bill,-take,r.mode,'Bill '||b.bill_no||' cancelled: '||trim(p_reason),rno,r.id);
      remaining:=remaining-take; tot:=tot+take; end loop; end if;
  update bills set status='Cancelled',cancel_reason=trim(p_reason),cancelled_at=now(),cancelled_by=auth.uid() where id=p_bill;
  return jsonb_build_object('refund_no',rno,'refunded',tot); end $$;

-- a bill that still holds money cannot be cancelled any other way
create or replace function public.bill_cancel_guard() returns trigger language plpgsql security definer set search_path=public as $$
begin if new.paid<>0 then raise exception 'This bill has payments. Use Cancel bill, which refunds the receipts first.'; end if; return new; end $$;
drop trigger if exists trg_bill_cancel_guard on bills;
create trigger trg_bill_cancel_guard before update of status on bills for each row when (new.status='Cancelled' and old.status is distinct from 'Cancelled') execute function public.bill_cancel_guard();

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
grant execute on function public.sync_export(text,text,int,int) to anon;
