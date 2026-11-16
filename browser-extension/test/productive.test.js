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
  assert.strictEqual(latest(), undefined, 'nothing before the page speaks');
  // The page loads its timers with its own headers.
  routes.push({ test: (u) => u.includes('/time_entries?'), body: () => ({ data: [
    { attributes: { date: new Date().toISOString().slice(0, 10), time: 90 } }, { attributes: { date: new Date().toISOString().slice(0, 10), time: 30 } },
    { attributes: { date: '2001-01-01', time: 500 } }] }) });
  await window.fetch(API + '/timers?filter[person_id]=3', { headers: { 'X-Auth-Token': 'secret-token', 'X-Organization-Id': '1', 'X-Other': 'no' } });
  // fetch is the page's wrapper only when installed: the wrapper reads the answer; give its promise a turn.
  await flush(); await flush();
  const real = window.fetch;
  routes.unshift({ test: (u) => u.includes('/timers?') , body: () => timersBody(null) });
  await window.fetch(API + '/timers?filter[person_id]=3', { headers: { 'X-Auth-Token': 'secret-token', 'X-Organization-Id': '1', 'X-Other': 'no' } });
  await flush(); await flush(); await flush();
  resend();
  let s = latest();
  assert(s, 'timer state sent');
  assert.strictEqual(s.kind, 'timer'); assert.strictEqual(s.title, 'Fix header'); assert.strictEqual(s.artist, '#12'); assert.strictEqual(s.playing, true);
  assert(Math.abs(s.startedAt - (Date.parse(started) - 30 * 60000)) < 1000, 'counts from start minus time already on the entry');
  assert.strictEqual(s.todayMinutes, 120, 'today: only today\'s entries');

  // Stop goes to the API with the page's headers only (no extra ones).
  routes.unshift({ test: (u, m) => m === 'PATCH' && u.endsWith('/timers/77/stop'), body: () => ({ data: { type: 'timers', id: '77', attributes: { started_at: started, stopped_at: new Date().toISOString() } } }) });
  calls.length = 0;
  onMessage({ source: window, data: { __notchapps: 'cmd', action: 'stop' } });
  await flush(); await flush(); await flush();
  const stop = calls.find((c) => c.method === 'PATCH');
  assert(stop && stop.url === API + '/timers/77/stop', 'stop request: ' + JSON.stringify(calls));
  assert.strictEqual(stop.headers['x-auth-token'], 'secret-token'); assert.strictEqual(stop.headers['x-organization-id'], '1');
  assert.strictEqual(stop.credentials, undefined, 'no credentials option: same as the page');
  resend(); s = latest();
  assert.strictEqual(s.playing, false); assert.strictEqual(s.startedAt, null); assert.strictEqual(s.title, 'Fix header');

  // Resume starts a new timer on the same entry.
  routes.unshift({ test: (u, m) => m === 'POST' && u.endsWith('/timers'), body: () => ({ data: { type: 'timers', id: '78', attributes: { started_at: new Date().toISOString(), stopped_at: null }, relationships: { time_entry: { data: { type: 'time_entries', id: '9' } } } }, included: timersBody(null).included }) });
  calls.length = 0;
  onMessage({ source: window, data: { __notchapps: 'cmd', action: 'resume' } });
  await flush(); await flush(); await flush();
  const post = calls.find((c) => c.method === 'POST');
  assert(post && post.url === API + '/timers', 'resume request');
  assert.strictEqual(JSON.parse(post.body).data.relationships.time_entry.data.id, '9', 'resumes the same entry');
  resend(); s = latest();
  assert.strictEqual(s.playing, true); assert.strictEqual(s.timerId, '78');
  console.log('productive: ok');
})().catch((e) => { console.error(e); process.exit(1); });
