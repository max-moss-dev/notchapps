// The bridge between page.js (the page's world) and the extension's service worker.
(() => {
  // Must match VERSION in page.js: messages from an older page script left in an open tab are ignored.
  const PAGE_VERSION = 16;
  if (window.top !== window || window.__notchappsContent >= PAGE_VERSION) return;
  window.__notchappsContent = PAGE_VERSION;
  window.addEventListener('message', (event) => {
    // Only from the current page script: an older copy may still run in a tab that was open across an update.
    if (event.source !== window || !event.data || event.data.v !== PAGE_VERSION) return;
    const kind = event.data.__notchapps;
    try {
      if (kind === 'state') chrome.runtime.sendMessage({ type: 'state', state: event.data.state, started: event.data.started || null }).catch(() => {});
      else if (kind === 'diag') chrome.runtime.sendMessage({ type: 'diag', diag: event.data.diag }).catch(() => {});
      else if (kind === 'gesture') chrome.runtime.sendMessage({ type: 'gesture', gesture: event.data.gesture }).catch(() => {});
    } catch { }
  });
  chrome.runtime.onMessage.addListener((message) => {
    if (message && message.type === 'command') window.postMessage({ __notchapps: 'cmd', action: message.action }, '*');
  });
  // Pages hidden in the back/forward cache come back without a fresh state.
  window.addEventListener('pageshow', (event) => { if (event.persisted) window.postMessage({ __notchapps: 'cmd', action: 'resend' }, '*'); });
  window.addEventListener('pagehide', () => { try { chrome.runtime.sendMessage({ type: 'state', state: null }).catch(() => {}); } catch { } });
})();
