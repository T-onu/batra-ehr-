-- Read-only checks for IPD numbers. Run each query separately in the Supabase SQL Editor.
-- 1) Cancelled admissions followed by a new admission of the same patient within 3 days
select p.uhid, p.name, c.adm_no as cancelled_no, c.created_at at time zone 'Asia/Kolkata' as cancelled_created, n.adm_no as new_no, n.created_at at time zone 'Asia/Kolkata' as new_created
from admissions c join patients p on p.id=c.patient_id
join admissions n on n.patient_id=c.patient_id and n.id<>c.id and n.status<>'Cancelled' and n.created_at>=c.created_at and n.created_at<c.created_at+interval '3 days'
where c.status='Cancelled' order by n.created_at;

-- 2) Missing numbers in each month's IPD series (a gap means a number was used and then cancelled / removed)
with s as (select substring(adm_no from 5 for 4) mmyy, substring(adm_no from 9 for 3)::int n from admissions where adm_no ~ '^IP[0-9]{9}$'),
     r as (select mmyy, max(n) mx from s group by 1)
select r.mmyy as month_year, g as missing_serial from r, generate_series(1,r.mx) g
where not exists(select 1 from s where s.mmyy=r.mmyy and s.n=g) order by 1,2;

-- 3) Admissions that are still cancelled, with their numbers
select a.adm_no, p.uhid, p.name, a.created_at at time zone 'Asia/Kolkata' as created from admissions a join patients p on p.id=a.patient_id where a.status='Cancelled' order by a.created_at desc;
