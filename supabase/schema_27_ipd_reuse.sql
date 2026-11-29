-- Step 27 · (1) discount on a running IPD bill from Money Receipt, (2) a cancelled admission that is added again keeps its IPD number.
drop function if exists public.receive_payment(uuid,uuid,numeric,text,text,text,numeric,text);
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
    if bl.finalized_at is not null then raise exception 'This bill is already finalized'; end if;
    if auth is null then raise exception 'The discount authority name is required'; end if;
    if bl.kind='IPD' then if d>bl.total then raise exception 'Discount is more than the billed amount'; end if;   -- running IPD bill: the advance may exceed the charges
    elsif d>bl.total-bl.paid then raise exception 'Discount is more than the pending balance'; end if;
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

create or replace function public.admission_guard() returns trigger language plpgsql security definer set search_path=public as $$
declare m boolean; prev record; begin
  if tg_op='INSERT' then
    -- If this patient's admission was cancelled recently, the new admission takes the same IPD number back
    select id,adm_no into prev from admissions where patient_id=new.patient_id and status='Cancelled' and adm_no ~ '^IP[0-9]{9}$' and created_at>now()-interval '30 days' order by created_at desc limit 1;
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
  return new; end $$;


revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
grant execute on function public.sync_export(text,text,int,int) to anon;
