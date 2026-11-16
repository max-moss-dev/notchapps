// Fake Productive web app around page.js: a timer in the API traffic becomes a "timer" state; Stop and Resume go back
// through the page's own fetch with the page's own headers.
const fs = require('fs'), path = require('path'), assert = require('assert');
const src = fs.readFileSync(path.join(__dirname, '../chromium/page.js'), 'utf8');

const calls = [];
const routes = [];
const respond = (body) => ({ ok: true, status: 200, json: async () => body, clone() { return this; } });
let onMessage = null;
const posted = [];
const window = { addEventListener: (t, f) => { if (t === 'message') onMessage = f; }, postMessage: (m) => posted.push(m) };
window.top = window;
window.fetch = async (url, init) => {
  calls.push({ url: String(url), method: (init && init.method) || 'GET', headers: init && init.headers, body: init && init.body, credentials: init && init.credentials });
  const hit = routes.find((r) => r.test(String(url), (init && init.method) || 'GET'));
  return respond(hit ? hit.body(String(url)) : { data: [] });
};
const document = { title: 'Productive', visibilityState: 'visible', activeElement: null, body: null,
  getElementById: () => null, querySelector: () => null, querySelectorAll: () => [], addEventListener() {} };
const intervals = [];
const ctx = { window, document, location: { hostname: 'app.productive.io', pathname: '/1/tasks', search: '', href: 'https://app.productive.io/1/tasks' },
  navigator: { mediaSession: { metadata: null, setActionHandler() {} } }, sessionStorage: { getItem: () => null, setItem() {}, removeItem() {} },
  setInterval: (f) => { intervals.push(f); return 0; }, clearInterval() {}, setTimeout: (f, ms) => { if (ms >= 500) return 0; f(); return 0; }, MutationObserver: class { observe() {} },
  fetch: (...a) => window.fetch(...a), innerWidth: 1000, innerHeight: 800, devicePixelRatio: 2, XMLHttpRequest: class {}, AbortSignal: { timeout: () => undefined } };
ctx.XMLHttpRequest.prototype.open = function () {}; ctx.XMLHttpRequest.prototype.setRequestHeader = function () {}; ctx.XMLHttpRequest.prototype.send = function () {};
new Function(...Object.keys(ctx), src)(...Object.values(ctx));

const latest = () => posted.filter((m) => m.__notchapps === 'state').map((m) => m.state).pop();
const resend = () => onMessage({ source: window, data: { __notchapps: 'cmd', action: 'resend' } });
const flush = () => new Promise((r) => setImmediate(r));

const API = 'https://api.productive.io/api/v2';
const started = new Date(Date.now() - 600000).toISOString();
const timersBody = (stopped) => ({
  data: [{ type: 'timers', id: '77', attributes: { started_at: started, stopped_at: stopped }, relationships: { time_entry: { data: { type: 'time_entries', id: '9' } } } }],
  included: [
    { type: 'time_entries', id: '9', attributes: { time: 30, date: new Date().toISOString().slice(0, 10) }, relationships: { task: { data: { type: 'tasks', id: '5' } }, person: { data: { type: 'people', id: '3' } } } },
    { type: 'tasks', id: '5', attributes: { title: 'Fix header', task_number: 12 } },
  ],
});

(async () => {
  // A timer on a service (no task): the entry's service names it, and the page is asked once, never in a loop.
  const body = {
    data: [{ type: 'timers', id: '5', attributes: { started_at: new Date(Date.now() - 60000).toISOString(), stopped_at: null }, relationships: { time_entry: { data: { type: 'time_entries', id: '8' } } } }],
    included: [{ type: 'time_entries', id: '8', attributes: { time: 0, note: '<p>Weekly   sync</p>' }, relationships: { service: { data: { type: 'services', id: '2' } }, person: { data: { type: 'people', id: '3' } } } },
               { type: 'services', id: '2', attributes: { name: 'Development' }, relationships: { deal: { data: { type: 'deals', id: '1' } } } },
               { type: 'deals', id: '1', attributes: { name: 'Website relaunch' } }],
  };
  routes.push({ test: (u) => u.includes('/timers'), body: () => body });
  await window.fetch(API + '/timers?filter[person_id]=3', { headers: { 'X-Auth-Token': 't', 'X-Organization-Id': '1' } });
  for (let i = 0; i < 8; i++) await flush();
  resend();
  const s = latest();
  assert(s && s.kind === 'timer' && s.playing, 'state: ' + JSON.stringify(s));
  assert.strictEqual(s.title, 'Weekly Sync'.replace('Sync', 'sync'), 'the note names it: ' + s.title);
  assert.strictEqual(calls.filter((c) => /time_entries\/8/.test(c.url)).length, 0, 'named already: no extra request');
  // No entry note, no task: the service.
  body.included[0].attributes.note = '';
  body.data[0].id = '6';
  await window.fetch(API + '/timers?filter[person_id]=3', { headers: { 'X-Auth-Token': 't', 'X-Organization-Id': '1' } });
  for (let i = 0; i < 8; i++) await flush();
  resend();
  const t = latest();
  assert.strictEqual(t.title, 'Development'); assert.strictEqual(t.artist, 'Website relaunch');
  // A timer whose answer names nothing: the entry is asked for once (with the page's headers), never in a loop, and names it.
  body.data[0].id = '7';
  body.included = [{ type: 'time_entries', id: '8', attributes: { time: 0 }, relationships: { person: { data: { type: 'people', id: '3' } } } }];
  routes.unshift({ test: (u) => /time_entries\/8\?include/.test(u), body: () => ({ data: { type: 'time_entries', id: '8', attributes: { time: 0 }, relationships: { task: { data: { type: 'tasks', id: '5' } } } },
    included: [{ type: 'tasks', id: '5', attributes: { title: 'Fix header', task_number: 12 } }] }) });
  calls.length = 0;
  await window.fetch(API + '/timers?filter[person_id]=3', { headers: { 'X-Auth-Token': 't', 'X-Organization-Id': '1', 'Content-Type': 'application/vnd.api+json' } });
  for (let i = 0; i < 10; i++) await flush();
  resend();
  const u = latest();
  assert.strictEqual(u.title, 'Fix header'); assert.strictEqual(u.artist, '#12');
  const asked = calls.filter((c) => /time_entries\/8/.test(c.url));
  assert.strictEqual(asked.length, 1, 'entry asked once: ' + asked.length);
  assert.strictEqual(asked[0].headers['content-type'], 'application/vnd.api+json'); assert.strictEqual(asked[0].credentials, undefined);
  console.log('productive (service timer): ok');
})().catch((e) => { console.error(e); process.exit(1); });
