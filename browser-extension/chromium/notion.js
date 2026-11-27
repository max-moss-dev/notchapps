// Notion: a play button beside Notion's own "+" and drag handle. Click it and the block's text runs as a timer in the notch
// (it flies in from the block, like a song or a Productive timer does). The running block is highlighted in the page with
// a clock after its text; click the clock, the button again, or Stop in the notch to end it. One timer per tab.
//
// Check it is running: the <html> element gets data-notchapps-notion="ready" and the console says "NotchApps: Notion play
// button ready". Hover a block: data-notchapps-notion-block shows the id it picked.
(() => {
  if (window.top !== window || window.__notchappsNotion) return;
  window.__notchappsNotion = true;
  const root = document.documentElement;
  root.setAttribute('data-notchapps-notion', 'ready');
  try { console.info('NotchApps: Notion play button ready'); } catch { }

  const BUTTON_ID = 'notchapps-notion-play';
  const CLOCK_ID = 'notchapps-notion-clock';
  const ACCENT = '#7B6CF6';
  const PLAY = '<svg viewBox="0 0 16 16" width="14" height="14" aria-hidden="true"><path d="M5 3.2v9.6a.6.6 0 0 0 .92.5l7.4-4.8a.6.6 0 0 0 0-1L5.92 2.7A.6.6 0 0 0 5 3.2z" fill="currentColor"/></svg>';
  const STOP = '<svg viewBox="0 0 16 16" width="12" height="12" aria-hidden="true"><rect x="3" y="3" width="10" height="10" rx="2" fill="currentColor"/></svg>';

  const style = document.createElement('style');
  style.textContent =
    `[data-notchapps-active]{background:rgba(123,108,246,.14)!important;border-radius:6px;box-shadow:inset 3px 0 0 ${ACCENT};}` +
    `#${BUTTON_ID}{position:fixed;z-index:2147483000;width:24px;height:24px;border-radius:6px;display:none;align-items:center;justify-content:center;` +
    `cursor:pointer;color:rgba(125,125,125,.95);user-select:none;-webkit-user-select:none;transition:background .12s,color .12s;}` +
    `#${BUTTON_ID}:hover{background:rgba(125,125,125,.2);color:rgba(150,150,150,1);}` +
    `#${BUTTON_ID}[data-running]{color:${ACCENT};}` +
    `#${CLOCK_ID}{position:fixed;z-index:2147483000;display:none;align-items:center;gap:5px;height:20px;padding:0 8px;border-radius:10px;` +
    `background:${ACCENT};color:#fff;font:600 12px/20px -apple-system,BlinkMacSystemFont,sans-serif;font-variant-numeric:tabular-nums;` +
    `cursor:pointer;user-select:none;-webkit-user-select:none;box-shadow:0 1px 4px rgba(0,0,0,.25);}` +
    `#${CLOCK_ID}:hover{filter:brightness(1.12);}`;
  root.appendChild(style);

  /** The running timer: { blockId, title, at }, or null. */
  let timer = null;
  /** Where the button stands: { block, left, cy }. Kept still while the pointer stays in its row, so it can be clicked. */
  let anchor = null;
  const pointer = { x: -1, y: -1, target: null };
  let frame = 0;

  // A block's own text: its first editable element that belongs to it (not to a block inside it, like a toggle's children).
  function ownText(el) {
    for (const edit of el.querySelectorAll('[contenteditable]')) {
      if (edit.closest('[data-block-id]') !== el) continue;
      const title = (edit.textContent || '').replace(/\s+/g, ' ').trim().slice(0, 200);
      if (title) return { textEl: edit, title };
    }
    return null;
  }

  function blockFrom(start) {
    let el = start instanceof Element ? start.closest('[data-block-id]') : null;
    while (el) {
      const own = ownText(el);
      if (own) return { el, id: el.getAttribute('data-block-id'), title: own.title, textEl: own.textEl };
      el = el.parentElement && el.parentElement.closest('[data-block-id]');
    }
    return null;
  }

  // The block's row: the block's width, the height of its first line of text.
  function rowRect(block) {
    const b = block.el.getBoundingClientRect();
    const t = block.textEl.getBoundingClientRect();
    const top = t.top - 3, bottom = Math.min(t.bottom + 3, t.top + 34);
    return { left: b.left, right: b.right, top, bottom, height: bottom - top };
  }

  // Notion's own handles in the gutter left of the block whose row is at the pointer: the leftmost one's edge.
  function handlesLeft(block, row) {
    let left = Infinity;
    for (const handle of document.querySelectorAll('[role="button"]')) {
      if (handle.id === BUTTON_ID) continue;
      const r = handle.getBoundingClientRect();
      if (r.width < 12 || r.width > 36 || r.height < 12 || r.height > 36) continue;
      if (r.right > row.left + 4 || r.left < row.left - 140) continue;      // only the gutter, never the checkbox
      const cy = r.top + r.height / 2;
      if (cy < row.top - 4 || cy > row.bottom + 4) continue;
      left = Math.min(left, r.left);
    }
    return Number.isFinite(left) ? left : null;
  }

  function inZone(a) {
    if (!a || !a.block.el.isConnected) return false;
    const row = rowRect(a.block);
    return pointer.x >= a.left - 34 && pointer.x <= row.right && pointer.y >= row.top - 6 && pointer.y <= row.bottom + 6;
  }

  function button() {
    let b = document.getElementById(BUTTON_ID);
    if (b) return b;
    b = document.createElement('div');
    b.id = BUTTON_ID;
    b.setAttribute('role', 'button');
    // A press must not move Notion's selection or caret, nor start a drag.
    b.addEventListener('mousedown', (event) => { event.preventDefault(); event.stopPropagation(); }, true);
    b.addEventListener('click', (event) => { event.preventDefault(); event.stopPropagation(); press(); }, true);
    root.appendChild(b);
    return b;
  }

  function running(block) { return !!(timer && block && timer.blockId === block.id); }

  function show() {
    const b = button();
    if (!anchor) { b.style.display = 'none'; root.removeAttribute('data-notchapps-notion-block'); return; }
    const on = running(anchor.block);
    b.style.left = Math.max(2, anchor.left - 28) + 'px';
    b.style.top = Math.round(anchor.cy - 12) + 'px';
    if (b.dataset.state !== String(on)) { b.innerHTML = on ? STOP : PLAY; b.dataset.state = String(on); }
    if (on) b.setAttribute('data-running', ''); else b.removeAttribute('data-running');
    b.title = on ? 'Stop the timer' : 'Start a timer in the notch';
    b.style.display = 'flex';
    root.setAttribute('data-notchapps-notion-block', anchor.block.id || '');
  }

  function update() {
    frame = 0;
    // While the pointer stays in the row (the block, the gutter, the button) the button does not move.
    if (inZone(anchor)) { show(); return; }
    anchor = null;
    const block = blockFrom(pointer.target);
    if (block) {
      const row = rowRect(block);
      if (pointer.y >= row.top - 6 && pointer.y <= row.bottom + 6) {
        const left = handlesLeft(block, row);
        anchor = { block, left: left ?? row.left - 54, cy: row.top + row.height / 2 };
      }
    }
    show();
  }

  function onMove(event) {
    pointer.x = event.clientX; pointer.y = event.clientY;
    // Over the play button the block under it is the one already chosen.
    if (!(event.target instanceof Element && event.target.closest('#' + BUTTON_ID))) pointer.target = event.target;
    if (!frame) frame = requestAnimationFrame(update);
  }

  // MARK: Timer

  function send(message) { try { chrome.runtime.sendMessage(message).catch(() => {}); } catch { } }

  function stateMessage(started) {
    if (!timer) return { type: 'state', state: null };
    return {
      type: 'state',
      state: { kind: 'notion', title: timer.title, artist: '', site: 'Notion', playing: true, startedAt: timer.at, timerId: String(timer.at), taskId: timer.blockId, artwork: null },
      started: started || null,
    };
  }

  function stopTimer() {
    if (!timer) return;
    timer = null;
    send(stateMessage());
    mark();
    show();
  }

  // Starts the timer for a block id and title. `rect` is the box the card flies from, in the viewport's CSS pixels.
  function startTimer(blockId, title, rect) {
    const at = Date.now();
    timer = { blockId, title, at };
    const inner = { w: innerWidth, h: innerHeight };
    send({ type: 'gesture', gesture: { at, snap: true, rect, inner } });
    send(stateMessage({ user: true, gestureAt: at, rect, inner, dpr: devicePixelRatio }));
    mark();
    show();
  }

  // The part of a box that is on screen.
  function visible(box) {
    const left = Math.max(0, box.left), right = Math.min(innerWidth, box.right);
    const top = Math.max(0, box.top), bottom = Math.min(innerHeight, box.bottom);
    return { x: left, y: top, w: Math.max(0, right - left), h: Math.max(0, bottom - top) };
  }

  function press() {
    const block = anchor && anchor.block;
    if (!block) return;
    if (running(block)) { stopTimer(); return; }
    // The card that flies is the block's row: its box, cut to the visible part of the tab.
    const row = rowRect(block);
    startTimer(block.id, block.title, visible(row));
  }

  // MARK: The widget (an Embed block with the task list, served by NotchApps on 127.0.0.1)

  // The iframe a message came from, when it is NotchApps' widget.
  function widgetFrame(source) {
    for (const frame of document.querySelectorAll('iframe')) {
      if (frame.contentWindow !== source) continue;
      try { const u = new URL(frame.src); if (u.hostname === '127.0.0.1' && u.pathname === '/notion/widget') return frame; } catch { }
    }
    return null;
  }

  window.addEventListener('message', (event) => {
    const d = event.data;
    if (!d || typeof d !== 'object' || !d.__notchappsWidget) return;
    const frame = widgetFrame(event.source);
    if (!frame) return;
    if (d.__notchappsWidget === 'stop') { stopTimer(); return; }
    if (d.__notchappsWidget !== 'start' || typeof d.title !== 'string' || !d.title || !d.rect || !d.inner) return;
    // The row's box inside the frame, moved to where the frame sits in the tab (the frame may be scaled by its box).
    const box = frame.getBoundingClientRect();
    const sx = d.inner.w > 0 ? box.width / d.inner.w : 1, sy = d.inner.h > 0 ? box.height / d.inner.h : 1;
    const rect = visible({ left: box.left + d.rect.x * sx, top: box.top + d.rect.y * sy,
                           right: box.left + (d.rect.x + d.rect.w) * sx, bottom: box.top + (d.rect.y + d.rect.h) * sy });
    try { event.source.postMessage({ __notchapps: 'widgetAck' }, '*'); } catch { }
    startTimer(String(d.id || ('widget:' + d.title)), d.title.slice(0, 200), rect);
  });

  // MARK: Highlight of the running block

  function clock() {
    let c = document.getElementById(CLOCK_ID);
    if (c) return c;
    c = document.createElement('div');
    c.id = CLOCK_ID;
    c.title = 'Stop the timer';
    c.addEventListener('mousedown', (event) => { event.preventDefault(); event.stopPropagation(); }, true);
    c.addEventListener('click', (event) => { event.preventDefault(); event.stopPropagation(); stopTimer(); }, true);
    root.appendChild(c);
    return c;
  }

  function elapsed(ms) {
    const s = Math.max(0, Math.floor(ms / 1000));
    const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), sec = s % 60;
    const two = (n) => String(n).padStart(2, '0');
    return h ? `${h}:${two(m)}:${two(sec)}` : `${m}:${two(sec)}`;
  }

  // Notion re-renders blocks often: the mark is put back on every tick.
  function mark() {
    const el = timer ? document.querySelector(`[data-block-id="${CSS.escape(timer.blockId)}"]`) : null;
    for (const other of document.querySelectorAll('[data-notchapps-active]')) if (other !== el) other.removeAttribute('data-notchapps-active');
    const c = clock();
    if (!el) { c.style.display = 'none'; return; }
    if (!el.hasAttribute('data-notchapps-active')) el.setAttribute('data-notchapps-active', '');
    const own = ownText(el);
    const target = own ? own.textEl : el;
    // The clock sits right after the text's last line.
    const range = document.createRange();
    range.selectNodeContents(target);
    const lines = range.getClientRects();
    const last = lines.length ? lines[lines.length - 1] : target.getBoundingClientRect();
    if (last.bottom < 0 || last.top > innerHeight) { c.style.display = 'none'; return; }
    c.innerHTML = STOP + `<span>${elapsed(Date.now() - timer.at)}</span>`;
    c.style.left = Math.min(innerWidth - 90, last.right + 10) + 'px';
    c.style.top = Math.round(last.top + last.height / 2 - 10) + 'px';
    c.style.display = 'flex';
  }

  document.addEventListener('mousemove', onMove, true);
  document.addEventListener('scroll', () => { anchor = null; show(); if (timer) mark(); }, true);
  window.addEventListener('blur', () => { anchor = null; show(); });
  setInterval(() => { if (timer) mark(); }, 1000);
  chrome.runtime.onMessage.addListener((message) => {
    if (!message || message.type !== 'command') return;
    if (message.action === 'stop') stopTimer();
    else if (message.action === 'resend') send(stateMessage(null));
  });
  window.addEventListener('pagehide', () => { if (timer) { timer = null; send({ type: 'state', state: null }); } });
})();
