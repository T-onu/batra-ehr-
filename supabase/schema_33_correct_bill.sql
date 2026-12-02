-- Step 33: Admin-only "Correct bill". Fixes a wrong item, rate, discount, payment amount or payment mode
-- WITHOUT changing the bill date, bill number or receipt numbers, so reports of that old date become correct.
-- Every correction is written to the audit log with the reason, the old values and the new values.
alter table bills add column if not exists corrected_at timestamptz, add column if not exists correction_reason text;

create or replace function public.correct_bill(p_bill uuid, p_reason text, p_items jsonb default null, p_discount numeric default null, p_payments jsonb default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare b bills%rowtype; it jsonb; pm jsonb; pr payments%rowtype; sub numeric; disc numeric; tot numeric; newpaid numeric;
  before_j jsonb; after_j jsonb; pay_before jsonb:='[]'; pay_after jsonb:='[]'; nm text; nt text;
begin
  if not public.is_admin() then raise exception 'Only an Admin can correct a bill'; end if;
  if p_reason is null or length(trim(p_reason))<3 then raise exception 'Enter the reason for the correction'; end if;
  select * into b from bills where id=p_bill for update;
  if not found then raise exception 'Bill not found'; end if;
  if b.status='Cancelled' then raise exception 'A cancelled bill cannot be corrected'; end if;
  if b.finalized_at is not null then raise exception 'A finalised IPD bill cannot be corrected here. Cancel it and finalise again.'; end if;
  if coalesce(b.returned,0)<>0 then raise exception 'This bill has a return / credit note, so it cannot be corrected here'; end if;
  before_j:=jsonb_build_object('items',b.items,'subtotal',b.subtotal,'discount',b.discount,'total',b.total,'paid',b.paid);
  sub:=b.subtotal; disc:=b.discount;
  if p_items is not null then
    if b.kind not in ('OPD','Investigation') then raise exception 'Items of a % bill cannot be changed here (stock or the admission depends on them). You can correct the discount and the payments.',b.kind; end if;
    if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)=0 then raise exception 'A bill needs at least one item'; end if;
    sub:=0;
    for it in select * from jsonb_array_elements(p_items) loop
      if coalesce(trim(it->>'d'),'')='' then raise exception 'Every item needs a description'; end if;
      if coalesce((it->>'q')::numeric,0)<=0 then raise exception 'Quantity must be more than 0'; end if;
      if coalesce((it->>'r')::numeric,-1)<0 then raise exception 'Rate cannot be negative'; end if;
      sub:=sub+(it->>'q')::numeric*(it->>'r')::numeric;
    end loop;
  end if;
  if p_discount is not null then disc:=p_discount; end if;
  if disc<0 then raise exception 'Discount cannot be negative'; end if;
  if disc>sub then raise exception 'Discount cannot be more than the bill amount'; end if;
  tot:=sub-disc;
  -- payments: change amount / mode in place (receipt number and date stay as they are)
  if p_payments is not null then
    for pm in select * from jsonb_array_elements(p_payments) loop
      select * into pr from payments where id=(pm->>'id')::uuid and bill_id=p_bill for update;
      if not found then raise exception 'Payment not found on this bill'; end if;
      if pr.cancelled_at is not null or pr.reverses is not null or pr.amount<=0 then raise exception 'Only a live receipt can be corrected (receipt %)',pr.receipt_no; end if;
      if coalesce((pm->>'amount')::numeric,0)<=0 then raise exception 'Payment amount must be more than 0'; end if;
      nm:=coalesce(nullif(pm->>'mode',''),pr.mode);
      nt:=case when pm ? 'txn_ref' then nullif(pm->>'txn_ref','') else pr.txn_ref end;
      pay_before:=pay_before||jsonb_build_array(jsonb_build_object('receipt',pr.receipt_no,'amount',pr.amount,'mode',pr.mode,'txn_ref',pr.txn_ref));
      if nm in ('UPI','Card') and coalesce(trim(nt),'')='' then raise exception 'A transaction reference is required for UPI and Card payments'; end if;
      update payments set amount=(pm->>'amount')::numeric, mode=nm, txn_ref=nt where id=pr.id;
      pay_after:=pay_after||jsonb_build_array(jsonb_build_object('receipt',pr.receipt_no,'amount',(pm->>'amount')::numeric,'mode',nm,'txn_ref',nt));
    end loop;
  end if;
  select coalesce(sum(amount),0) into newpaid from payments where bill_id=p_bill;
  if newpaid>tot then raise exception 'Received amount (%) would be more than the bill total (%). Reduce the payment amount too, or issue a refund.',newpaid,tot; end if;
  update bills set items=coalesce(p_items,items), subtotal=sub, discount=disc, total=tot, paid=newpaid,
      corrected_at=now(), correction_reason=trim(p_reason) where id=p_bill;
  after_j:=jsonb_build_object('items',coalesce(p_items,b.items),'subtotal',sub,'discount',disc,'total',tot,'paid',newpaid);
  insert into audit_log(user_id,user_email,action,table_name,record_id,changes)
    values(auth.uid(),(select email from profiles where id=auth.uid()),'CORRECT','bills',p_bill::text,
      jsonb_build_object('reason',trim(p_reason),'bill_no',b.bill_no,'bill_date',b.bill_date,'before',before_j,'after',after_j,'payments_before',pay_before,'payments_after',pay_after));
  return jsonb_build_object('bill_no',b.bill_no,'bill_date',b.bill_date,'total',tot,'paid',newpaid,'due',tot-newpaid);
end $$;
revoke all on function public.correct_bill(uuid,text,jsonb,numeric,jsonb) from public, anon;
grant execute on function public.correct_bill(uuid,text,jsonb,numeric,jsonb) to authenticated, service_role;
