# Automatic Google Sheet copy of the EHR data

Every 10 minutes the sheet is refreshed from Supabase. Tabs: OPD, OPD Investigations, IPD, Receipts, Patients, Optical, Pharmacy, Daily Collection, Stock, plus `_Sync status`. A dated .xlsx backup is saved to Drive daily. The sheet is read-only in effect: editing it never changes the EHR (and edits are overwritten at the next sync).

## 1. Database (Supabase, once)
1. SQL Editor → run `supabase/schema_20_sheet_export.sql`.
2. Make a long random token (for example 40+ random letters/digits). Run, replacing `YOUR_LONG_RANDOM_TOKEN`:
```sql
insert into sync_tokens(name, token_hash)
values ('Google Sheet', encode(sha256(convert_to('YOUR_LONG_RANDOM_TOKEN','utf8')),'hex'));
```
Keep the token only for step 3. The database stores just its hash. To switch syncing off any time: `update sync_tokens set active=false;`

## 2. Google Sheet
1. Create a new Google Sheet (e.g. "Batra EHR Data") with the hospital Google account. Do not share it widely: it contains patient data.
2. Extensions → Apps Script. Delete the sample code and paste all of `Code.gs`. Save.

## 3. Settings
Apps Script → Project Settings (gear) → Script Properties → add:
- `SUPABASE_URL` = your project URL
- `SUPABASE_ANON_KEY` = the anon (public) key
- `SYNC_TOKEN` = the token from step 1
- `XLSX_FOLDER_ID` (optional) = ID of a Drive folder for daily .xlsx copies (the part after `/folders/` in its URL)

## 4. Start
Select function `setup` → Run → allow permissions. The first sync fills the tabs and sets the 10-minute schedule. Check `_Sync status` (all rows should say OK).

Notes
- Safety brake: if the database ever returns less than half of the rows already in a tab, that tab is not overwritten and an error shows in `_Sync status`.
- Payments are shown as they are in the database: a cancelled receipt is marked Cancelled and its refund entry shows as Refund / reversal.
- Use sheet sharing carefully; turn on 2-step verification on the Google account.
