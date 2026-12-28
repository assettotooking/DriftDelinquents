/*
  DD LEADERBOARD  -  keeps the scores of dd_drift_counter.lua in a Google Sheet.

  SETUP (once)
  1. Make a new Google Sheet (sheets.new) and call it "DD Leaderboard".
  2. Go to script.google.com with the same Google account > New project. Delete what is
     there, paste this whole file, put the link of your sheet in SHEET_LINK below, save.
     (Extensions > Apps Script in the sheet works too, then SHEET_LINK can stay empty.)
     "Unable to open the file"? You are signed in to more than one Google account: use a
     private browser window with only one account.
  3. Deploy > New deployment > gear icon > Web app.
       Execute as:      Me
       Who has access:  Anyone       (not "Anyone with Google account")
     Deploy, allow access, and copy the Web app URL (it ends in /exec).
  4. Put that URL behind leaderboardUrl in cfg/csp_extra_options.ini.
  Test: open the URL in a private browser window. It should show {"ok":true,...}.

  After changing this file: Deploy > Manage deployments > pencil > Version: New version.
  A "New deployment" would give you a different URL.

  RUNNING IT
  - One row per player per track. Sort, filter and edit it as you like, but keep the
    header row and the order of the columns.
  - To take somebody off the board, type x in their Hide column. Don't delete the row:
    their game still has the score and would send it again.

  LEADERBOARD ON DISCORD (optional)
  One message in your channel that is updated every 24 hours.
  1. Discord: channel settings > Integrations > Webhooks > New Webhook > Copy Webhook URL.
  2. Apps Script: Project Settings (gear on the left) > Script properties > Add:
       Property: DISCORD_WEBHOOK     Value: the webhook URL
     Keep that URL out of this file and off GitHub: anyone who has it can post in your channel.
  3. Editor: pick postToDiscord next to the Run button and press Run. Allow access.
     It posts right away. Running it again updates that message.
  4. Pick startDailyUpdate and press Run. From then on it updates by itself every day.
     Run it again after changing POST_HOUR. stopDailyUpdate turns it off.
  Deleted the message on Discord? The next update posts a new one.
*/

const SHEET_LINK = ''; // https://docs.google.com/spreadsheets/d/.../edit

const POST_HOUR = 20;                    // updates somewhere between 20:00 and 21:00
const POST_TIMEZONE = 'Europe/Brussels';
const POST_TOP = 5;                      // players per list

const SHEET_NAME = 'Leaderboard';
const HEADERS = ['Track', 'Track name', 'Player ID', 'Player', 'Best drift', 'Drift car', 'Laps', 'Updated', 'Hide'];
const TRACK = 0, TRACK_NAME = 1, ID = 2, PLAYER = 3, DRIFT = 4, CAR = 5, LAPS = 6, UPDATED = 7, HIDE = 8;
const MAX_DRIFT = 5000000;      // higher scores are refused as fake
const MAX_LAPS = 100000;         // same for lap counts
const MAX_ROWS = 200;           // players sent to the game per board

function doGet(e) {
  try {
    const p = (e && e.parameter) || {};
    save(p);
    return json(readBoard(text(p.view || p.track, 100), p.id));
  } catch (err) {
    return json({ ok: false, error: String(err) });
  }
}

function save(p) {
  const track = text(p.track, 100), id = String(p.id || ''), name = text(p.name, 40);
  if (!track || !name || !/^[a-z0-9]{8,40}$/.test(id)) return;
  const drift = number(p.drift, MAX_DRIFT), laps = number(p.laps, MAX_LAPS);
  if (!drift && !laps) return;
  if (!better(findRow(track, id).row, drift, laps)) return; // nothing new, so no need to lock

  const lock = LockService.getScriptLock();
  lock.waitLock(15000);
  try {
    const found = findRow(track, id); // look again, now nobody else is writing
    if (!better(found.row, drift, laps)) return;
    const row = found.row || [track, '', id, '', 0, '', 0, '', ''];
    if (drift > Number(row[DRIFT])) { row[DRIFT] = drift; row[CAR] = text(p.driftCar, 60); }
    row[LAPS] = Math.max(laps, Number(row[LAPS]));
    row[TRACK_NAME] = text(p.trackName, 60) || track;
    row[PLAYER] = name;
    row[UPDATED] = new Date();
    // the ' keeps Sheets from turning a name like "=1+1" or "007" into something else
    [TRACK, TRACK_NAME, ID, PLAYER, CAR].forEach(i => { if (row[i] !== '') row[i] = "'" + row[i]; });
    const sheet = getSheet();
    sheet.getRange(found.index || sheet.getLastRow() + 1, 1, 1, HEADERS.length).setValues([row]);
    SpreadsheetApp.flush();
  } finally {
    lock.releaseLock();
  }
}

function better(row, drift, laps) {
  if (!row) return true;
  if (hidden(row)) return false;
  return drift > Number(row[DRIFT]) || laps > Number(row[LAPS]);
}

function hidden(row) {
  return String(row[HIDE]).trim() !== '';
}

function readBoard(view, id) {
  const drift = [], laps = [], tracks = {};
  rows().forEach(r => {
    if (r[TRACK] === '' || hidden(r)) return;
    tracks[r[TRACK]] = String(r[TRACK_NAME] || r[TRACK]);
    if (String(r[TRACK]) !== view) return;
    const n = String(r[PLAYER]), me = String(r[ID]) === id;
    if (Number(r[DRIFT]) > 0) drift.push({ n: n, c: String(r[CAR]), v: Number(r[DRIFT]), me: me });
    if (Number(r[LAPS]) > 0) laps.push({ n: n, v: Number(r[LAPS]), me: me });
  });
  const best = list => list.sort((a, b) => b.v - a.v).slice(0, MAX_ROWS);
  return {
    ok: true,
    track: view,
    drift: best(drift),
    laps: best(laps),
    tracks: Object.keys(tracks).map(t => ({ id: t, name: tracks[t] }))
      .sort((a, b) => a.name.localeCompare(b.name)),
  };
}

function getSheet() {
  const file = SHEET_LINK ? SpreadsheetApp.openByUrl(SHEET_LINK) : SpreadsheetApp.getActiveSpreadsheet();
  if (!file) throw new Error('Put the link of your Google Sheet in SHEET_LINK');
  let sheet = file.getSheetByName(SHEET_NAME);
  if (!sheet) {
    sheet = file.insertSheet(SHEET_NAME);
    sheet.getRange(1, 1, 1, HEADERS.length).setValues([HEADERS]).setFontWeight('bold');
    sheet.setFrozenRows(1);
  }
  return sheet;
}

function rows() {
  const sheet = getSheet(), last = sheet.getLastRow();
  return last < 2 ? [] : sheet.getRange(2, 1, last - 1, HEADERS.length).getValues();
}

function findRow(track, id) {
  const all = rows();
  const i = all.findIndex(r => String(r[TRACK]) === track && String(r[ID]) === id);
  return i < 0 ? { row: null, index: 0 } : { row: all[i], index: i + 2 };
}

function text(value, max) {
  return String(value || '').replace(/[\u0000-\u001f]/g, '').trim().slice(0, max);
}

function number(value, max) {
  const n = Math.floor(Number(value));
  return n > 0 && n <= max ? n : 0;
}

function json(data) {
  return ContentService.createTextOutput(JSON.stringify(data)).setMimeType(ContentService.MimeType.JSON);
}

// ---- Discord ----

function postToDiscord() {
  const url = webhook(), props = PropertiesService.getScriptProperties();
  const embeds = readBoard('', '').tracks.map(t => {
    const board = readBoard(t.id, '');
    return {
      title: plain(t.name),
      color: 0xA602F5,
      fields: [
        { name: 'Best drifts', value: topList(board.drift, ' pts'), inline: true },
        { name: 'Total laps', value: topList(board.laps, ' laps'), inline: true },
      ],
    };
  });
  if (!embeds.length) {
    console.log('Nothing to post, there are no scores yet');
    return;
  }

  // Discord limits the size of one message, so every 5 tracks get their own
  const old = JSON.parse(props.getProperty('DISCORD_MESSAGES') || '[]'), ids = [];
  const updated = 'Updated <t:' + Math.floor(Date.now() / 1000) + ':R>, refreshes every 24 hours';
  for (let i = 0; i < embeds.length; i += 5) {
    const message = {
      content: i === 0 ? '# Leaderboard\n' + updated : '',
      embeds: embeds.slice(i, i + 5),
      allowed_mentions: { parse: [] }, // a player called @everyone pings nobody
    };
    const id = old.shift();
    // update the message from last time, or post a new one if there is none (any more)
    const edited = id && discord('patch', url + '/messages/' + id, message);
    ids.push(edited ? id : discord('post', url + '?wait=true', message).id);
    props.setProperty('DISCORD_MESSAGES', JSON.stringify(ids.concat(old)));
  }
  old.forEach(id => discord('delete', url + '/messages/' + id)); // left over from when there were more tracks
  props.setProperty('DISCORD_MESSAGES', JSON.stringify(ids));
  console.log('Leaderboard is on Discord');
}

function startDailyUpdate() {
  webhook(); // complains right away if it is missing
  stopDailyUpdate();
  ScriptApp.newTrigger('postToDiscord').timeBased()
    .everyDays(1).atHour(POST_HOUR).inTimezone(POST_TIMEZONE).create();
  console.log('Daily update is on, around ' + POST_HOUR + ':00');
}

function stopDailyUpdate() {
  ScriptApp.getProjectTriggers()
    .filter(t => t.getHandlerFunction() === 'postToDiscord')
    .forEach(t => ScriptApp.deleteTrigger(t));
}

function topList(list, unit) {
  const medals = ['\u{1F947}', '\u{1F948}', '\u{1F949}'];
  return list.slice(0, POST_TOP).map((p, i) =>
    (medals[i] || '**' + (i + 1) + '.**') + ' ' + plain(p.n) + ' - ' + String(p.v).replace(/\B(?=(\d{3})+$)/g, ',') + unit
  ).join('\n') || 'Nothing yet';
}

// Player names as plain text: no links and no Discord formatting.
function plain(name) {
  return String(name).replace(/https?:\/\//gi, '').slice(0, 28).replace(/([\\*_~`|>#\[\]()<@-])/g, '\\$1');
}

// Returns Discord's answer, or null if the message does not exist any more.
function discord(method, url, message) {
  const options = { method: method, contentType: 'application/json', muteHttpExceptions: true };
  if (message) options.payload = JSON.stringify(message);
  for (let attempt = 1; ; attempt++) {
    const reply = UrlFetchApp.fetch(url, options), code = reply.getResponseCode();
    if (code < 300) return JSON.parse(reply.getContentText() || '{}');
    if (code === 404 && method !== 'post') return null;
    // 429 and 5xx mean busy, so wait and try again
    if ((code !== 429 && code < 500) || attempt === 5) {
      throw new Error('Discord answered ' + code + ': ' + reply.getContentText().slice(0, 200));
    }
    Utilities.sleep(attempt * 10000);
  }
}

function webhook() {
  const url = PropertiesService.getScriptProperties().getProperty('DISCORD_WEBHOOK');
  if (!url) throw new Error('Add DISCORD_WEBHOOK under Project Settings > Script properties first');
  return url.trim().split('?')[0];
}
