-- Step 32: babies can also be recorded in weeks (1-51) or days (1-30). Run after schema_31.
-- patients.age = years (0 for a baby under 1 year); only ONE of age_months / age_weeks / age_days is filled.
alter table patients add column if not exists age_weeks smallint;
alter table patients add column if not exists age_days smallint;
alter table patients drop constraint if exists patients_age_weeks_chk;
alter table patients add constraint patients_age_weeks_chk check (age_weeks is null or age_weeks between 1 and 51);
alter table patients drop constraint if exists patients_age_days_chk;
alter table patients add constraint patients_age_days_chk check (age_days is null or age_days between 1 and 30);

create or replace function public.patient_age_guard() returns trigger language plpgsql as $$
begin
  if coalesce(new.age,0)>0 then new.age_months:=null; new.age_weeks:=null; new.age_days:=null; end if;
  if (new.age_months is not null)::int+(new.age_weeks is not null)::int+(new.age_days is not null)::int>1 then
    raise exception 'Enter the age in only one unit: days, weeks or months'; end if;
  return new; end $$;
drop trigger if exists trg_patient_age on patients;
create trigger trg_patient_age before insert or update of age,age_months,age_weeks,age_days on patients for each row execute function public.patient_age_guard();

-- Google Sheet "Age" column: "57" for adults, "6 M", "3 W" or "10 D" for babies
do $$ declare v record; def text; nd text; m text[]; pre text; expr text; begin
  for v in select viewname from pg_views where schemaname='export' loop
    def:=rtrim(pg_get_viewdef(('export.'||quote_ident(v.viewname))::regclass,true),';');
    m:=regexp_match(def,'CASE\s+WHEN\s+\(*\s*COALESCE\((\w+\.)?age,\s*0\)[\s\S]*?END AS "Age"');
    if m is not null then
      pre:=coalesce(m[1],'');
      expr:=format('case when coalesce(%1$sage,0)>0 then %1$sage::text when %1$sage_months>0 then %1$sage_months::text||'' M'' when %1$sage_weeks>0 then %1$sage_weeks::text||'' W'' when %1$sage_days>0 then %1$sage_days::text||'' D'' else %1$sage::text end AS "Age"',pre);
      nd:=regexp_replace(def,'CASE\s+WHEN\s+\(*\s*COALESCE\((\w+\.)?age,\s*0\)[\s\S]*?END AS "Age"',replace(expr,'\','\\'));
      execute format('drop view export.%I',v.viewname); execute format('create view export.%I as %s',v.viewname,nd);
    end if;
  end loop; end $$;

-- make the API see the new columns straight away
notify pgrst, 'reload schema';
