/**
 * Batra Eye Hospital EHR -> Google Sheets (automatic, one-way, read-only copy)
 *
 * Every 10 minutes this script reads the hospital data from Supabase through one read-only
 * function (protected by a secret sync token) and rewrites these tabs:
 *   OPD, OPD Investigations, IPD, Receipts, Patients, Optical, Pharmacy, Daily Collection, Stock
 * A dated .xlsx copy is saved to Google Drive once a day. Editing the sheet never changes the EHR.
 *
 * Script Properties required:  SUPABASE_URL, SUPABASE_ANON_KEY, SYNC_TOKEN
 * Optional:                    XLSX_FOLDER_ID  (Drive folder for daily .xlsx copies)
 */
const SETS = [
  { sheet: 'OPD',                set: 'opd',                text: ['UHID', 'Old UHID', 'Phone', 'OPD No', 'Old OPD No', 'Receipt No', 'Bill No', 'Txn / UTR'] },
  { sheet: 'OPD Investigations', set: 'opd_investigations', text: ['UHID', 'Old UHID', 'Phone', 'OPD No', 'Receipt No', 'Bill No', 'Txn / UTR'] },
  { sheet: 'IPD',                set: 'ipd',                text: ['UHID', 'Old UHID', 'Phone', 'IPD No', 'Old IPD No', 'Receipt No', 'Txn / UTR'] },
  { sheet: 'Receipts',           set: 'receipts',           text: ['UHID', 'Receipt No', 'Bill No', 'OPD / IPD No', 'Txn / UTR'] },
  { sheet: 'Patients',           set: 'patients',           text: ['UHID', 'Old UHID', 'Phone'] },
  { sheet: 'Optical',            set: 'optical',            text: ['UHID', 'Phone', 'Bill No'] },
  { sheet: 'Pharmacy',           set: 'pharmacy',           text: ['UHID', 'Phone', 'Bill No'] },
  { sheet: 'Daily Collection',   set: 'collection',         text: [] },
  { sheet: 'Stock',              set: 'stock',              text: ['Batch'] },
];
const PAGE = 1000;

function prop_(k, required) {
  const v = PropertiesService.getScriptProperties().getProperty(k);
  if (required && !v) throw new Error('Missing script property: ' + k);
  return v;
}

function fetchSet_(set) {
  const rows = [];
  for (let offset = 0; ; offset += PAGE) {
    const res = UrlFetchApp.fetch(prop_('SUPABASE_URL', true) + '/rest/v1/rpc/sync_export', {
      method: 'post', contentType: 'application/json', muteHttpExceptions: true,
      headers: { apikey: prop_('SUPABASE_ANON_KEY', true), Authorization: 'Bearer ' + prop_('SUPABASE_ANON_KEY', true) },
      payload: JSON.stringify({ p_token: prop_('SYNC_TOKEN', true), p_set: set, p_offset: offset, p_limit: PAGE }),
    });
    if (res.getResponseCode() !== 200) throw new Error(set + ': ' + res.getContentText().slice(0, 200));
    const page = JSON.parse(res.getContentText());
    rows.push.apply(rows, page);
    if (page.length < PAGE) return rows;
  }
}

function writeSheet_(def, rows) {
  const ss = SpreadsheetApp.getActiveSpreadsheet();
  const sh = ss.getSheetByName(def.sheet) || ss.insertSheet(def.sheet);
  const existing = Math.max(sh.getLastRow() - 1, 0);
  // Safety brake: never wipe a good copy if the database suddenly returns far fewer rows.
  if (existing > 20 && rows.length < existing * 0.5) {
    throw new Error('Skipped: database returned ' + rows.length + ' rows but the sheet has ' + existing + '. Check manually.');
  }
  if (!rows.length) { sh.clearContents(); sh.getRange(1, 1).setValue('(no rows yet)'); return 0; }
  const header = Object.keys(rows[0]).filter(function (k) { return k.charAt(0) !== '_'; });
  const ordered = rows.slice().reverse();                     // newest first
  const values = [header].concat(ordered.map(function (r) {
    return header.map(function (h) { const v = r[h]; return v === null || v === undefined ? '' : v; });
  }));
  sh.clearContents();
  sh.getRange(1, 1, values.length, header.length).setNumberFormat('General');
  def.text.forEach(function (name) {                           // keep UHID / phone / receipt numbers as text
    const i = header.indexOf(name);
    if (i >= 0) sh.getRange(1, i + 1, values.length, 1).setNumberFormat('@');
  });
  for (let i = 0; i < values.length; i += 5000) {
    const chunk = values.slice(i, i + 5000);
    sh.getRange(i + 1, 1, chunk.length, header.length).setValues(chunk);
  }
  if (sh.getMaxRows() > values.length + 50) sh.deleteRows(values.length + 51, sh.getMaxRows() - values.length - 50);
  sh.setFrozenRows(1);
  sh.getRange(1, 1, 1, header.length).setFontWeight('bold').setBackground('#e8f0fe');
  return rows.length;
}

function syncAll() {
  const lock = LockService.getScriptLock();
  if (!lock.tryLock(30000)) return;
  try {
    const status = [['Sheet', 'Rows', 'Result', 'Last run']];
    SETS.forEach(function (def) {
      try { status.push([def.sheet, writeSheet_(def, fetchSet_(def.set)), 'OK', new Date()]); }
      catch (e) { status.push([def.sheet, '', 'ERROR: ' + String(e).slice(0, 300), new Date()]); }
    });
    const ss = SpreadsheetApp.getActiveSpreadsheet();
    const st = ss.getSheetByName('_Sync status') || ss.insertSheet('_Sync status');
    st.clearContents(); st.getRange(1, 1, status.length, 4).setValues(status);
    saveExcelCopy_();
  } finally { lock.releaseLock(); }
}

/** Saves one dated .xlsx per day (keeps the latest 60). */
function saveExcelCopy_() {
  const folderId = prop_('XLSX_FOLDER_ID');
  if (!folderId) return;
  const name = 'Batra EHR data ' + Utilities.formatDate(new Date(), 'Asia/Kolkata', 'yyyy-MM-dd') + '.xlsx';
  const folder = DriveApp.getFolderById(folderId);
  const old = folder.getFilesByName(name);
  while (old.hasNext()) old.next().setTrashed(true);
  const blob = UrlFetchApp.fetch('https://docs.google.com/spreadsheets/d/' + SpreadsheetApp.getActiveSpreadsheet().getId() + '/export?format=xlsx',
    { headers: { Authorization: 'Bearer ' + ScriptApp.getOAuthToken() } }).getBlob().setName(name);
  folder.createFile(blob);
  const all = [], it = folder.getFiles();
  while (it.hasNext()) { const f = it.next(); if (/^Batra EHR data \d{4}-\d{2}-\d{2}\.xlsx$/.test(f.getName())) all.push(f); }
  all.sort(function (a, b) { return b.getName() < a.getName() ? -1 : 1; });
  all.slice(60).forEach(function (f) { f.setTrashed(true); });
}

/** Run once: checks the settings, does the first sync and schedules a sync every 10 minutes. */
function setup() {
  ['SUPABASE_URL', 'SUPABASE_ANON_KEY', 'SYNC_TOKEN'].forEach(function (k) { prop_(k, true); });
  ScriptApp.getProjectTriggers().forEach(function (t) { if (t.getHandlerFunction() === 'syncAll') ScriptApp.deleteTrigger(t); });
  ScriptApp.newTrigger('syncAll').timeBased().everyMinutes(10).create();
  syncAll();
}
