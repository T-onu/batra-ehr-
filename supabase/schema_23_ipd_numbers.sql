-- Step 23 · IPD numbers continue the old hospital series: IP + DDMMYY + serial (e.g. IP191026063).
-- The serial restarts each month, exactly as in the old software. New admissions continue from the last old number
-- (if the last old number of the month is IP191026063, the next is IP__1026064, with today's date).
create or replace function public.next_adm_no(p_day date) returns text language plpgsql security definer set search_path=public as $$
declare n int; begin
  perform pg_advisory_xact_lock(hashtext('adm_no'));
  select coalesce(max(substring(adm_no from 9 for 3)::int),0) into n from admissions where adm_no ~ '^IP[0-9]{9}$' and substring(adm_no from 5 for 4)=to_char(p_day,'MMYY');
  return 'IP'||to_char(p_day,'DDMMYY')||lpad((n+1)::text,3,'0'); end $$;

create or replace function public.admission_guard() returns trigger language plpgsql security definer set search_path=public as $$
declare m boolean; begin
  if tg_op='INSERT' then new.adm_no:=public.next_adm_no((now() at time zone 'Asia/Kolkata')::date); end if;
  if new.status='Admitted' then
    if new.bed_id is null then raise exception 'A bed is required to admit a patient'; end if;
    if new.admitted_at is null then new.admitted_at:=now(); end if;
    select multi into m from beds where id=new.bed_id;
    if not m and exists(select 1 from admissions where bed_id=new.bed_id and status='Admitted' and id<>new.id) then
      raise exception 'This bed is already occupied'; end if; end if;
  return new; end $$;

-- 1) Existing admissions that came from the old software keep their old number as the main IPD number
update admissions set adm_no=legacy_no where legacy_no ~ '^IP[0-9]{9}$' and adm_no is distinct from legacy_no;
-- 2) Every other admission (surgery bookings, anything created after the move) is renumbered in the same style, in order
do $$ declare r record; begin
  for r in select id,created_at from admissions where adm_no !~ '^IP[0-9]{9}$' order by created_at,id loop
    update admissions set adm_no=public.next_adm_no((r.created_at at time zone 'Asia/Kolkata')::date) where id=r.id; end loop; end $$;
