-- Step 21 · OPD rules: the fee and the 10-day free follow-up are per consultant, and ECHS / Insurance / Other waivers.
-- A patient who sees Dr. Batra and then Dr. Sunanda on the same day pays for both consultations.
-- The 10-day free follow-up applies only with the same consultant whose paid visit it follows.
drop function if exists public.opd_fee_info(uuid,int);
create function public.opd_fee_info(p_patient uuid,p_age int,p_consultant text default null) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare t time:=(now() at time zone 'Asia/Kolkata')::time; d date:=(now() at time zone 'Asia/Kolkata')::date; a int; last date; begin
  a:=coalesce(p_age,(select age from patients where id=p_patient));
  if p_patient is not null then
    select max(v.visit_date) into last from visits v join bills b on b.visit_id=v.id
      where v.patient_id=p_patient and v.kind='OPD' and b.kind='OPD' and b.status='Active' and b.total>0 and v.visit_date<=d
        and (nullif(trim(coalesce(p_consultant,'')),'') is null or v.consultant is null or v.consultant=trim(p_consultant));
    if last is not null and d-last<=10 then return jsonb_build_object('fee',0,'reason','Free follow-up with '||coalesce(nullif(trim(p_consultant),''),'the same consultant')||' (last paid visit '||(d-last)||' day(s) ago)'); end if;
  end if;
  if a is not null and a<18 then return jsonb_build_object('fee',100,'reason','Patient is under 18: Rs 100 at any time'); end if;
  if t>=time '08:30' and t<time '16:01' then return jsonb_build_object('fee',100,'reason','Day rate (8:30 AM to 4:00 PM)'); end if;
  return jsonb_build_object('fee',200,'reason','After-hours rate'); end $$;

drop function if exists public.register_opd(uuid,text,int,text,text,text,text,numeric,text,numeric,text,text,text,text);
create function public.register_opd(p_patient uuid,p_name text,p_age int,p_sex text,p_phone text,p_address text,p_consultant text,p_discount numeric,p_authority text,p_paid numeric,p_mode text,p_father text default null,p_relation text default 'S/O',p_ref text default null,p_category text default null)
returns jsonb language plpgsql security definer set search_path=public as $$
declare pid uuid:=p_patient; u text; v visits%rowtype; info jsonb; fee numeric; d numeric:=coalesce(p_discount,0); b uuid; today date:=(now() at time zone 'Asia/Kolkata')::date;
  cat text:=nullif(trim(coalesce(p_category,'')),''); auth text:=nullif(trim(p_authority),''); paid numeric:=coalesce(p_paid,0); begin
  if public.my_role() not in ('Reception','Billing','Admin','Super Admin') then raise exception 'Your role cannot register patients'; end if;
  if pid is not null and not exists(select 1 from patients where id=pid) then raise exception 'Patient not found'; end if;
  if cat is not null and cat not in ('ECHS','Insurance','Other') then raise exception 'Unknown fee category'; end if;
  info:=public.opd_fee_info(pid,p_age,p_consultant); fee:=(info->>'fee')::numeric;
  if cat is not null then                      -- ECHS / Insurance / Other: the consultation fee is fully waived
    if cat='Other' and auth is null then raise exception 'Enter the reason / authority for the waiver'; end if;
    d:=fee; paid:=0; auth:=case when cat='Other' then 'Waived - '||auth else cat end; end if;
  if pid is null then
    if coalesce(trim(p_name),'')='' then raise exception 'Patient name is required'; end if;
    insert into patients(name,age,sex,phone,address,father_name,relation) values(trim(p_name),p_age,p_sex,nullif(trim(p_phone),''),nullif(trim(p_address),''),nullif(trim(p_father),''),coalesce(nullif(trim(p_relation),''),'S/O')) returning id,uhid into pid,u;
  else select uhid into u from patients where id=pid; end if;
  if d<0 or d>fee then raise exception 'Invalid discount'; end if;
  if d>0 and auth is null then raise exception 'The discount authority name is required'; end if;
  if paid<0 or paid>fee-d then raise exception 'Paid amount exceeds the fee'; end if;
  insert into visits(patient_id,kind,consultant,visit_date) values(pid,'OPD',nullif(trim(p_consultant),''),today) returning * into v;
  insert into bills(patient_id,visit_id,kind,items,subtotal,discount,total,mode,discount_authority,bill_date)
    values(pid,v.id,'OPD',jsonb_build_array(jsonb_build_object('d',case when cat is not null then 'OPD Consultation ('||cat||' - fee waived)' when fee=0 then 'OPD Consultation (free follow-up)' else 'OPD Consultation' end,'q',1,'r',fee)),fee,d,fee-d,coalesce(p_mode,'Cash'),auth,today) returning id into b;
  if paid>0 then insert into payments(bill_id,amount,mode,txn_ref) values(b,paid,coalesce(p_mode,'Cash'),nullif(trim(p_ref),'')); end if;
  return jsonb_build_object('patient_id',pid,'uhid',u,'visit_id',v.id,'visit_no',v.visit_no,'bill_id',b,'fee',fee,'reason',info->>'reason'); end $$;
