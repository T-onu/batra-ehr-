-- Step 31: babies under 1 year — age can be recorded in months (1 to 11).
-- patients.age stays the age in years (0 for a baby under 1 year); patients.age_months holds the months.
alter table patients add column if not exists age_months smallint;
alter table patients drop constraint if exists patients_age_months_chk;
alter table patients add constraint patients_age_months_chk check (age_months is null or age_months between 1 and 11);

create or replace function public.patient_age_guard() returns trigger language plpgsql as $$
begin if coalesce(new.age,0)>0 then new.age_months:=null; end if; return new; end $$;
drop trigger if exists trg_patient_age on patients;
create trigger trg_patient_age before insert or update of age,age_months on patients for each row execute function public.patient_age_guard();

-- Google Sheet: the Age column reads "6 M" for a baby and "57" for an adult
do $$ declare v record; def text; nd text; begin
  for v in select viewname from pg_views where schemaname='export' loop
    def:=rtrim(pg_get_viewdef(('export.'||quote_ident(v.viewname))::regclass,true),';'); nd:=def;
    nd:=replace(nd,'p.age AS "Age"','case when coalesce(p.age,0)=0 and p.age_months>0 then p.age_months::text||'' M'' else p.age::text end AS "Age"');   -- joined views
    nd:=regexp_replace(nd,'(^|[^.a-z_])age AS "Age"','\1case when coalesce(age,0)=0 and age_months>0 then age_months::text||'' M'' else age::text end AS "Age"');   -- the patients view
    if nd<>def then execute format('drop view export.%I',v.viewname); execute format('create view export.%I as %s',v.viewname,nd); end if;
  end loop; end $$;
