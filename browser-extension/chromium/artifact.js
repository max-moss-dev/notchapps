// Claude artifacts: a page published as an artifact can start a timer in the notch. The artifact runs in an iframe on
// claude.ai; it posts a message to the top window and this script (top frame only) turns it into a timer, like Notion's
// play button does: the card flies from the button that was clicked.
//
//   top.postMessage({ __chubiArtifact: 'hello' }, '*')                      -> answer: { __chubi: 'artifactState', ready: true, running }
//   top.postMessage({ __chubiArtifact: 'start', id, title, rect, inner }, '*')   rect: the clicked box in the artifact's
//                                                                                 own viewport, inner: its { w, h }
//   top.postMessage({ __chubiArtifact: 'stop' }, '*')
//
// The artifact hears back with { __chubi: 'artifactState', ready: true, running: <id>|null } whenever the timer starts or
// stops (also when Stop is pressed in the notch). One timer per tab.
// Check it is running: the <html> element gets data-chubi-artifact="ready".
(() => {
  if (window.top !== window || window.__chubiArtifact) return;
  window.__chubiArtifact = true;
  document.documentElement.setAttribute('data-chubi-artifact', 'ready');

  /** The running timer: { id, title, at }, or null. */
  let timer = null;
  /** Every artifact window that said hello (told about changes too). */
  const listeners = new Set();

  function send(message) { try { chrome.runtime.sendMessage(message).catch(() => {}); } catch { } }

  function stateMessage(started) {
    if (!timer) return { type: 'state', state: null };
    return {
      type: 'state',
      state: { kind: 'artifact', title: timer.title, artist: '', site: 'Claude artifact', playing: true, startedAt: timer.at, timerId: String(timer.at), taskId: timer.id, artwork: null },
      started: started || null,
    };
  }

  function tell(target) {
    try { target.postMessage({ __chubi: 'artifactState', ready: true, running: timer ? timer.id : null }, '*'); } catch { }
  }
  function tellAll() { for (const w of listeners) tell(w); }

  // The iframe of this page that holds `win`, at any depth (a window's frames can be listed across origins).
  function holds(outer, win, depth = 0) {
    if (outer === win) return true;
    if (depth > 4) return false;
    try {
      for (let i = 0; i < outer.length; i++) if (holds(outer[i], win, depth + 1)) return true;
    } catch { }
    return false;
  }
  function frameOf(win) {
    for (const frame of document.querySelectorAll('iframe')) {
      if (frame.contentWindow && holds(frame.contentWindow, win)) return frame;
    }
    return null;
  }

  function visible(box) {
    const left = Math.max(0, box.left), right = Math.min(innerWidth, box.right);
    const top = Math.max(0, box.top), bottom = Math.min(innerHeight, box.bottom);
    return { x: left, y: top, w: Math.max(0, right - left), h: Math.max(0, bottom - top) };
  }

  function stop() {
    if (!timer) return;
    timer = null;
    send(stateMessage());
    tellAll();
  }

  function start(id, title, rect) {
    const at = Date.now();
    timer = { id, title, at };
    const inner = { w: innerWidth, h: innerHeight };
    send({ type: 'gesture', gesture: { at, snap: true, rect, inner } });
    send(stateMessage({ user: true, gestureAt: at, rect, inner, dpr: devicePixelRatio }));
    tellAll();
  }

  window.addEventListener('message', (event) => {
    const d = event.data;
    if (!d || typeof d !== 'object' || !d.__chubiArtifact || !event.source) return;
    const frame = frameOf(event.source);
    if (!frame) return;                     // only artifact frames of this page
    listeners.add(event.source);
    if (d.__chubiArtifact === 'hello') { tell(event.source); return; }
    if (d.__chubiArtifact === 'stop') { stop(); return; }
    if (d.__chubiArtifact !== 'start' || typeof d.title !== 'string' || !d.title.trim()) return;
    const title = d.title.replace(/\s+/g, ' ').trim().slice(0, 200);
    const id = String(d.id || ('artifact:' + title)).slice(0, 80);
    // The clicked box inside the artifact, moved to where the frame sits in the tab (the frame may be scaled by its box).
    const box = frame.getBoundingClientRect();
    const r = d.rect, v = d.inner;
    let rect;
    if (r && v && v.w > 0 && v.h > 0) {
      const sx = box.width / v.w, sy = box.height / v.h;
      rect = visible({ left: box.left + r.x * sx, top: box.top + r.y * sy, right: box.left + (r.x + r.w) * sx, bottom: box.top + (r.y + r.h) * sy });
    } else {
      rect = visible(box);
    }
    start(id, title, rect);
  });

  chrome.runtime.onMessage.addListener((message) => {
    if (!message || message.type !== 'command') return;
    if (message.action === 'stop') stop();
    else if (message.action === 'resend') send(stateMessage(null));
  });
  window.addEventListener('pagehide', () => { if (timer) { timer = null; send({ type: 'state', state: null }); } });
})();
