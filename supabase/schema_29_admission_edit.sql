-- Step 29 · Correct an admission instead of creating a new one.
-- (1) Changing the procedure of an admitted patient updates the unfinalized IPD bill (old procedure charge out, new charge in).
-- (2) cancel_admission: for a wrong entry. Unpaid bills of the admission are cancelled; a bill holding an advance stays active,
--     so it moves to the new admission if the patient is added again the same day (see step 28).
create or replace function public.admission_procedure_change() returns trigger language plpgsql security definer set search_path=public as $$
declare b bills%rowtype; r numeric; gone numeric; kept jsonb; begin
  if new.status<>'Admitted' then return new; end if;
  select * into b from bills where admission_id=new.id and kind='IPD' and status='Active' and finalized_at is null order by created_at limit 1 for update;
  if not found then return new; end if;
  select coalesce(sum((x->>'q')::numeric*(x->>'r')::numeric),0) into gone from jsonb_array_elements(b.items) x where lower(x->>'d')=lower(trim(coalesce(old.procedure,''))) and coalesce(x->>'c','')='Procedure';
  select coalesce(jsonb_agg(x),'[]'::jsonb) into kept from jsonb_array_elements(b.items) x where not (lower(x->>'d')=lower(trim(coalesce(old.procedure,''))) and coalesce(x->>'c','')='Procedure');
  select rate into r from catalog_items where kind='ipd_procedure' and lower(name)=lower(trim(new.procedure)) and rate is not null limit 1;
  if r is not null and r>0 and not exists(select 1 from jsonb_array_elements(kept) x where lower(x->>'d')=lower(trim(new.procedure))) then
    kept:=kept||jsonb_build_array(jsonb_build_object('d',trim(new.procedure),'q',1,'r',r,'c','Procedure')); gone:=gone-r; end if;
  update bills set items=kept,subtotal=subtotal-gone,discount=least(discount,subtotal-gone),total=subtotal-gone-least(discount,subtotal-gone) where id=b.id;
  return new; end $$;
drop trigger if exists trg_adm_procedure_change on admissions;
create trigger trg_adm_procedure_change after update of procedure on admissions for each row when (old.procedure is distinct from new.procedure) execute function public.admission_procedure_change();

create or replace function public.cancel_admission(p_adm uuid,p_reason text) returns jsonb language plpgsql security definer set search_path=public as $$
declare a admissions%rowtype; adv numeric; n int; begin
  if public.my_role() not in ('Doctor','Admin','Super Admin') then raise exception 'Your role cannot cancel an admission'; end if;
  if coalesce(trim(p_reason),'')='' then raise exception 'A reason is required'; end if;
  select * into a from admissions where id=p_adm for update; if not found then raise exception 'Admission not found'; end if;
  if a.status not in ('Booked','Admitted') then raise exception 'Only a booked or admitted patient can be cancelled'; end if;
  if exists(select 1 from bills where admission_id=p_adm and finalized_at is not null and status='Active') then raise exception 'This admission has a finalized bill. Cancel that bill first.'; end if;
  update bills set status='Cancelled',cancel_reason='Admission cancelled: '||trim(p_reason),cancelled_at=now(),cancelled_by=auth.uid() where admission_id=p_adm and status='Active' and paid=0;
  get diagnostics n=row_count;
  select coalesce(sum(paid),0) into adv from bills where admission_id=p_adm and status='Active';
  update admissions set status='Cancelled',bed_id=null where id=p_adm;
  return jsonb_build_object('advance',adv,'bills_cancelled',n); end $$;

revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
grant execute on function public.sync_export(text,text,int,int) to anon;
