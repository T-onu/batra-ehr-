-- Step 34: (1) age can combine years + months + weeks + days; (2) new OPD fee slabs.  Run after schema_32.
-- (1) the "only one unit" rule is removed
drop trigger if exists trg_patient_age on patients;
-- Google Sheet "Age" column: "57" for an adult with years only, otherwise e.g. "1 Y 3 M" or "28 D"
do $$ declare v record; def text; nd text; m text[]; pre text; expr text; begin
  for v in select viewname from pg_views where schemaname='export' loop
    def:=rtrim(pg_get_viewdef(('export.'||quote_ident(v.viewname))::regclass,true),';');
    if def like '%concat_ws%' then continue; end if;   -- already converted
    m:=regexp_match(def,'CASE\s+WHEN\s+\(*\s*COALESCE\((\w+\.)?age,\s*0\)[\s\S]*?END AS "Age"');
    if m is not null then
      pre:=coalesce(m[1],'');
      expr:=format('case when coalesce(%1$sage_months,0)+coalesce(%1$sage_weeks,0)+coalesce(%1$sage_days,0)=0 then %1$sage::text else nullif(concat_ws('' '',case when coalesce(%1$sage,0)>0 then %1$sage::text||'' Y'' end,case when %1$sage_months>0 then %1$sage_months::text||'' M'' end,case when %1$sage_weeks>0 then %1$sage_weeks::text||'' W'' end,case when %1$sage_days>0 then %1$sage_days::text||'' D'' end),'''') end AS "Age"',pre);
      nd:=regexp_replace(def,'CASE\s+WHEN\s+\(*\s*COALESCE\((\w+\.)?age,\s*0\)[\s\S]*?END AS "Age"',replace(expr,'\','\\'));
      execute format('drop view export.%I',v.viewname); execute format('create view export.%I as %s',v.viewname,nd);
    end if;
  end loop; end $$;

-- (2) OPD fee (India time):
--   Sunday (all day)                         Rs 500
--   8:30 AM - 4:00 PM                        Rs 100
--   4:00 PM - 6:00 PM                        Rs 200
--   6:00 PM - 8:30 AM (night / early morning) Rs 500
--   under 18 years: Rs 100 at any time except Sunday (unchanged);  free follow-up rules unchanged
drop function if exists public.opd_fee_info(uuid,int,text);
create function public.opd_fee_info(p_patient uuid,p_age int,p_consultant text default null) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare t time:=(now() at time zone 'Asia/Kolkata')::time; d date:=(now() at time zone 'Asia/Kolkata')::date; a int; last date; begin
  a:=coalesce(p_age,(select age from patients where id=p_patient));
  if p_patient is not null then
    select max(v.visit_date) into last from visits v join bills b on b.visit_id=v.id
      where v.patient_id=p_patient and v.kind='OPD' and b.kind='OPD' and b.status='Active' and b.total>0 and v.visit_date<=d
        and (nullif(trim(coalesce(p_consultant,'')),'') is null or v.consultant is null or v.consultant=trim(p_consultant));
    if last is not null and d-last<=10 then return jsonb_build_object('fee',0,'reason','Free follow-up with '||coalesce(nullif(trim(p_consultant),''),'the same consultant')||' (last paid visit '||(d-last)||' day(s) ago)'); end if;
  end if;
  if extract(dow from d)=0 then return jsonb_build_object('fee',500,'reason','Sunday rate: Rs 500'); end if;
  if a is not null and a<18 then return jsonb_build_object('fee',100,'reason','Patient is under 18: Rs 100 at any time'); end if;
  if t>=time '08:30' and t<time '16:01' then return jsonb_build_object('fee',100,'reason','Day rate (8:30 AM to 4:00 PM): Rs 100'); end if;
  if t>=time '16:01' and t<time '18:00' then return jsonb_build_object('fee',200,'reason','Evening rate (4:00 PM to 6:00 PM): Rs 200'); end if;
  return jsonb_build_object('fee',500,'reason','Night rate (6:00 PM to 8:30 AM): Rs 500'); end $$;
revoke all on function public.opd_fee_info(uuid,int,text) from public, anon;
grant execute on function public.opd_fee_info(uuid,int,text) to authenticated, service_role;
notify pgrst, 'reload schema';
