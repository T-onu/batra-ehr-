-- Read-only security check. Run it in the Supabase SQL Editor any time; every query should return NO rows
-- (the last one lists the buckets, which must all be private).
-- 1) tables where row level security is OFF
select schemaname, tablename from pg_tables where schemaname='public' and not rowsecurity;
-- 2) tables the signed-out (anon) role can read or write
select table_name, privilege_type from information_schema.role_table_grants where table_schema='public' and grantee='anon';
-- 3) functions the signed-out (anon) role may call (only sync_export is allowed)
select routine_name from information_schema.routine_privileges where routine_schema='public' and grantee in ('anon','PUBLIC') and routine_name<>'sync_export';
-- 4) storage buckets (public must be false)
select id, public from storage.buckets;
-- 5) staff accounts: roles and who is active
select email, name, role, active from public.profiles order by role, email;
