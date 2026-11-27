// Keeps one connection to NotchApps' native host (app.notchapps.media) and passes each tab's media state to it, with the
// tab's window bounds so the notch can fly the card from that window. Commands from the notch go back to the tab.
const HOST = 'app.notchapps.media';
let port = null;
const states = new Map();

function connect() {
  if (port) return;
  try {
    port = chrome.runtime.connectNative(HOST);
  } catch (e) {
    port = null;
    return;
  }
  port.onMessage.addListener(onHost);
  port.onDisconnect.addListener(() => {
    port = null;
    setTimeout(connect, 1000);
  });
}

function post(message) {
  if (!port) connect();
  try { port && port.postMessage(message); } catch (e) { }
}

async function windowOf(windowId) {
  try {
    const w = await chrome.windows.get(windowId);
    return { left: w.left, top: w.top, width: w.width, height: w.height, focused: w.focused, state: w.state };
  } catch (e) {
    return null;
  }
}

// Pictures of what the user clicked, per tab, taken at the click (before the page changes): { at, picture }.
const snaps = new Map();

function toDataURL(blob) {
  return new Promise((resolve) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result);
    reader.onerror = () => resolve(null);
    reader.readAsDataURL(blob);
  });
}

/// The visible part of the tab, cut to the clicked element's box (CSS pixels of the viewport), at most 720 px wide.
async function snapshot(windowId, gesture) {
  const shot = await chrome.tabs.captureVisibleTab(windowId, { format: 'jpeg', quality: 85 });
  const bitmap = await createImageBitmap(await (await fetch(shot)).blob());
  const scale = bitmap.width / gesture.inner.w;
  const r = gesture.rect;
  const sx = Math.round(r.x * scale), sy = Math.round(r.y * scale);
  const sw = Math.min(bitmap.width - sx, Math.round(r.w * scale)), sh = Math.min(bitmap.height - sy, Math.round(r.h * scale));
  if (sw < 8 || sh < 8) return null;
  const fit = Math.min(1, 720 / sw);
  const canvas = new OffscreenCanvas(Math.round(sw * fit), Math.round(sh * fit));
  canvas.getContext('2d').drawImage(bitmap, sx, sy, sw, sh, 0, 0, canvas.width, canvas.height);
  return toDataURL(await canvas.convertToBlob({ type: 'image/jpeg', quality: 0.85 }));
}

async function onGesture(tab, gesture) {
  if (!gesture || !gesture.snap || !gesture.rect || !gesture.inner || tab.incognito || !tab.active) return;
  const win = await windowOf(tab.windowId);
  if (!win || !win.focused) return;
  const entry = { at: gesture.at, picture: null, error: null, ready: null };
  entry.ready = snapshot(tab.windowId, gesture).then((p) => { entry.picture = p; }).catch((e) => { entry.error = String(e && e.message || e); });
  snaps.set(tab.id, entry);
}

/// A song or video the user started in the focused window: where it flies from, with the picture of what was clicked.
async function flightFor(tab, started, win) {
  if (!started || !started.user || !tab.active || !win || !win.focused) return null;
  const snap = snaps.get(tab.id);
  let picture = null, error = snap ? null : 'no picture taken for this click';
  if (snap && snap.at === started.gestureAt) {
    await Promise.race([snap.ready, new Promise((r) => setTimeout(r, 1000))]);
    picture = snap.picture;
    error = snap.error || (picture ? null : 'picture not ready');
    snaps.delete(tab.id);
  } else if (snap) {
    error = 'picture belongs to another click';
  }
  // No box (a key press with nothing focused): the app flies a card from the window instead.
  return { rect: started.rect || null, inner: started.inner || null, dpr: started.dpr || null, picture, error };
}

async function sendState(tab, state, started) {
  if (tab.incognito) return;
  if (state) states.set(tab.id, { tab, state }); else states.delete(tab.id);
  const win = state ? await windowOf(tab.windowId) : null;
  const flight = state ? await flightFor(tab, started, win) : null;
  post({ type: state ? 'state' : 'gone', tab: tab.id, state, window: win, active: tab.active, flight });
}

async function onHost(message) {
  if (!message) return;
  if (message.type === 'hello') {
    // NotchApps (re)started: every tab tells its state again. Every tab is asked, not only the ones remembered here:
    // this worker may have been asleep and lost its list, and a paused tab would otherwise stay silent.
    for (const { tab, state } of states.values()) sendState(tab, state, null);
    for (const [tab, meeting] of meetings) post({ type: 'meeting', tab, meeting });
    const tabs = await chrome.tabs.query({ url: ['http://*/*', 'https://*/*'] }).catch(() => []);
    for (const tab of tabs) {
      if (!tab.discarded) chrome.tabs.sendMessage(tab.id, { type: 'command', action: 'resend' }).catch(() => {});
    }
  } else if (message.type === 'command' && typeof message.tab === 'number') {
    if (message.action === 'open') {
      try {
        const tab = await chrome.tabs.update(message.tab, { active: true });
        // Bring the window forward as it is: only a minimized one is restored, so a maximized or sized window keeps its size.
        const win = await chrome.windows.get(tab.windowId);
        await chrome.windows.update(tab.windowId, win.state === 'minimized' ? { focused: true, state: 'normal' } : { focused: true });
      } catch (e) { }
    } else {
      chrome.tabs.sendMessage(message.tab, { type: 'command', action: message.action }).catch(() => {});
    }
  }
}

chrome.runtime.onMessage.addListener((message, sender) => {
  if (!message || !sender.tab || sender.frameId !== 0) return;
  if (message.type === 'state') sendState(sender.tab, message.state, message.started);
  else if (message.type === 'gesture') onGesture(sender.tab, message.gesture);
  else if (message.type === 'diag' && !sender.tab.incognito) post({ type: 'diag', tab: sender.tab.id, diag: message.diag });
  else if (message.type === 'meeting' && !sender.tab.incognito) sendMeeting(sender.tab.id, message.meeting);
});

// Tabs that are in a call (Google Meet), so the app can log meeting time.
const meetings = new Map();
function sendMeeting(tabId, meeting) {
  if (meeting) meetings.set(tabId, meeting); else meetings.delete(tabId);
  post({ type: 'meeting', tab: tabId, meeting: meeting || null });
}

chrome.tabs.onRemoved.addListener((id) => {
  snaps.delete(id);
  if (meetings.has(id)) sendMeeting(id, null);
  if (states.delete(id)) post({ type: 'gone', tab: id });
});

// Tabs open before the extension was installed or updated have no content scripts yet: add them now.
async function injectIntoOpenTabs() {
  const tabs = await chrome.tabs.query({ url: ['http://*/*', 'https://*/*'] });
  for (const tab of tabs) {
    if (tab.discarded) continue;
    chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ['page.js'], world: 'MAIN' }).catch(() => {});
    chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ['content.js'] }).catch(() => {});
    if (tab.url && tab.url.startsWith('https://meet.google.com/')) chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ['meet.js'] }).catch(() => {});
    if (tab.url && tab.url.startsWith('https://claude.ai/')) chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ['artifact.js'] }).catch(() => {});
    if (tab.url && /^https:\/\/([^/]*\.)?notion\.(so|com|site)\//.test(tab.url)) chrome.scripting.executeScript({ target: { tabId: tab.id }, files: ['notion.js'] }).catch(() => {});
  }
}

chrome.runtime.onInstalled.addListener(injectIntoOpenTabs);
connect();

// Productive pages look for a timer started elsewhere every few seconds, but a page in a background tab is slowed by the
// browser to about once a minute. This worker is not slowed (it stays alive while the app's connection is open), so it
// asks those pages to look.
setInterval(async () => {
  if (!port) return;
  const tabs = await chrome.tabs.query({ url: ['*://*.productive.io/*'] }).catch(() => []);
  for (const tab of tabs) {
    if (!tab.discarded && !tab.incognito) chrome.tabs.sendMessage(tab.id, { type: 'command', action: 'refresh' }).catch(() => {});
  }
}, 5000);
