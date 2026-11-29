-- Step 24 · Lock the database API down to signed-in staff.
-- Before sign-in (the public "anon" key is visible in any browser) nothing in the hospital database can be read or called,
-- except the read-only Google Sheet export, which still needs its secret sync token.
revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated, service_role;
grant execute on function public.sync_export(text,text,int,int) to anon;

-- the same rule for everything created in future
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
alter default privileges in schema public revoke execute on functions from public, anon;
alter default privileges in schema public grant execute on functions to authenticated, service_role;
