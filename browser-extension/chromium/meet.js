// Google Meet: tells NotchApps when this tab is in a call (joined, not the lobby), so the Time app can log meeting time.
(() => {
  if (window.top !== window || window.__notchappsMeet) return;
  window.__notchappsMeet = true;
  // A call lives at meet.google.com/abc-defg-hij; the home page, the lobby of a finished call and landing pages do not.
  const CODE = /^\/([a-z]{3}-[a-z]{4}-[a-z]{3})(?:$|[/?])/;
  let last = '';

  // In a call the "leave call" button exists. Its label is translated, its icon ligature (call_end) is not.
  function inCall() {
    if (!CODE.test(location.pathname)) return false;
    if (document.querySelector('button[aria-label*="Leave call" i]')) return true;
    for (const icon of document.querySelectorAll('button i')) if (icon.textContent.trim() === 'call_end') return true;
    return false;
  }

  function report(force) {
    const joined = inCall();
    const code = (CODE.exec(location.pathname) || [])[1] || '';
    const title = joined ? (document.title || '').replace(/^Meet\s*[-–—]\s*/i, '').trim() : '';
    const key = JSON.stringify([joined, code, title]);
    if (key === last && !force) return;
    last = key;
    try { chrome.runtime.sendMessage({ type: 'meeting', meeting: joined ? { site: 'Google Meet', code, title } : null }).catch(() => {}); } catch { }
  }

  setInterval(() => report(false), 2000);
  report(false);
  chrome.runtime.onMessage.addListener((message) => { if (message && message.type === 'command' && message.action === 'resend') report(true); });
  window.addEventListener('pagehide', () => { try { chrome.runtime.sendMessage({ type: 'meeting', meeting: null }).catch(() => {}); } catch { } });
})();
