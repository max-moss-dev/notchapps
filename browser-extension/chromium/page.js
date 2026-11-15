// Runs in the page's own world: reads the Media Session the site publishes (title, artist, artwork, state) and the
// playing <video>/<audio>, and runs the site's own play/pause/next handlers when the notch asks. Talks only to
// content.js through window messages tagged __notchapps.
(() => {
  // A newer copy (the extension was updated while the tab stayed open) takes over from the older one.
  const VERSION = 6;
  if (window.top !== window || (window.__notchappsPage && window.__notchappsPage.version >= VERSION)) return;
  if (window.__notchappsPage && window.__notchappsPage.stop) window.__notchappsPage.stop();
  let stopped = false;
  const timers = [];
  window.__notchappsPage = { version: VERSION, stop: () => { stopped = true; timers.forEach(clearInterval); } };

  const handlers = {};
  const session = navigator.mediaSession;
  if (session && session.setActionHandler) {
    const original = session.setActionHandler.bind(session);
    session.setActionHandler = (action, handler) => {
      handlers[action] = handler;
      return original(action, handler);
    };
  }

  // Muted videos are previews and backgrounds (YouTube plays one under the pointer), not what the user listens to.
  const audible = (e) => !e.muted && e.volume > 0;
  const media = () => {
    const all = Array.from(document.querySelectorAll('video, audio')).filter(audible);
    return all.find((e) => !e.paused && !e.ended) || all.find((e) => e.currentSrc && e.readyState > 0) || null;
  };

  const artwork = (metadata) => {
    const list = (metadata && metadata.artwork) || [];
    let best = null, size = -1;
    for (const item of list) {
      const s = parseInt(String(item.sizes || '0').split('x')[0], 10) || 0;
      if (s > size) { best = item; size = s; }
    }
    try { return best ? new URL(best.src, location.href).href : null; } catch { return null; }
  };

  // YouTube (not Music): its Media Session follows whichever video plays, previews included, and it says nothing
  // during an ad. Its own player says which video is open; during an ad the page's address and title do.
  const isYouTube = /^(www\.|m\.)?youtube\.com$/.test(location.hostname);
  const cleanTitle = (t) => String(t || '').replace(/^\(\d+\)\s*/, '').replace(/\s+-\s+YouTube$/, '').trim();
  const youtube = () => {
    // The watch page's player (also while it sits in the miniplayer), never the preview player under the pointer.
    const onWatch = location.pathname === '/watch' || !!document.querySelector('ytd-app[miniplayer-is-active], ytd-miniplayer[active]');
    const player = onWatch && Array.from(document.querySelectorAll('#movie_player'))
      .find((p) => !p.closest('#inline-player, ytd-video-preview, #video-preview'));
    if (!player || typeof player.getVideoData !== 'function') return null;
    const ad = adShowing();
    const urlID = location.pathname === '/watch' ? new URLSearchParams(location.search).get('v') : null;
    // During an ad the player still describes the video that follows; trusted only when it matches the address.
    let data = player.getVideoData() || {};
    if (ad && data.video_id !== urlID) data = {};
    const id = data.video_id || urlID;
    const title = data.title || (location.pathname === '/watch' ? cleanTitle(document.title) : '');
    if (!id || !title || title === 'YouTube') return null;
    const video = player.querySelector('video.html5-main-video') || player.querySelector('video');
    const code = typeof player.getPlayerState === 'function' ? player.getPlayerState() : null;
    // During an ad the user is waiting for this video: it counts as playing.
    const playing = ad || code === 1 || code === 3 || !!(video && !video.paused && !video.ended);
    const duration = ad ? null : (typeof player.getDuration === 'function' ? player.getDuration() : video && video.duration) || null;
    const author = data.author || (document.querySelector('ytd-watch-metadata #owner #channel-name a, #upload-info #channel-name a') || {}).textContent || '';
    return {
      title, artist: String(author).trim(), album: '', artwork: `https://i.ytimg.com/vi/${id}/mqdefault.jpg`, playing,
      duration: duration && isFinite(duration) && duration > 0 ? duration : null,
      position: !ad && duration && typeof player.getCurrentTime === 'function' ? player.getCurrentTime() : null,
      site: location.hostname, canNext: !!handlers.nexttrack, canPrevious: !!handlers.previoustrack,
    };
  };

  const state = () => {
    if (isYouTube) return youtube();
    const metadata = session && session.metadata;
    const element = media();
    if (!element && !metadata) return null;
    const playing = element ? !element.paused && !element.ended : session.playbackState === 'playing';
    const duration = element && isFinite(element.duration) && element.duration > 0 ? element.duration : null;
    return {
      title: (metadata && metadata.title) || document.title || '',
      artist: (metadata && metadata.artist) || '',
      album: (metadata && metadata.album) || '',
      artwork: artwork(metadata),
      playing,
      duration,
      position: element && duration ? element.currentTime : null,
      site: location.hostname,
      canNext: !!handlers.nexttrack,
      canPrevious: !!handlers.previoustrack,
    };
  };

  // YouTube and YouTube Music mark their player while an ad runs: the ad is not a song, so nothing is sent then and
  // the notch keeps the last real track.
  const adShowing = () => !!document.querySelector('.html5-video-player.ad-showing, .ad-showing #movie_player, ytmusic-player .ad-showing');

  // What the user last clicked or pressed in this tab. A song or video that starts within a few seconds of it was
  // started by the user, and flies into the notch from the thing clicked (its card in a list, or the player).
  // Kept in sessionStorage so a click that loads a new page of the same site still counts.
  const GESTURE_SECONDS = 10;
  const CARD = [
    'ytd-rich-item-renderer', 'ytd-video-renderer', 'ytd-compact-video-renderer', 'ytd-playlist-video-renderer',
    'ytd-playlist-panel-video-renderer', 'ytd-grid-video-renderer', 'ytd-reel-item-renderer',
    'ytmusic-responsive-list-item-renderer', 'ytmusic-two-row-item-renderer', 'ytmusic-player-queue-item',
    'ytmusic-player-bar', 'ytmusic-player', '.html5-video-player', 'video', 'audio',
  ].join(', ');
  const FALLBACK = 'a, button, [role="button"], [role="listitem"], [role="row"], li';

  const target = (element) => {
    const fits = (e) => {
      if (!e) return null;
      const r = e.getBoundingClientRect();
      return r.width >= 24 && r.height >= 16 ? e : null;
    };
    return fits(element.closest && element.closest(CARD)) || fits(element.closest && element.closest(FALLBACK)) || fits(element);
  };

  const box = (element) => {
    const r = element.getBoundingClientRect();
    const x = Math.max(0, r.left), y = Math.max(0, r.top);
    const w = Math.min(innerWidth, r.right) - x, h = Math.min(innerHeight, r.bottom) - y;
    return w >= 16 && h >= 12 ? { x, y, w, h } : null;
  };

  let gesture = null;
  try { gesture = JSON.parse(sessionStorage.getItem('__notchappsGesture') || 'null'); } catch { }

  const remember = (rect, media) => {
    gesture = { at: Date.now(), rect, inner: { w: innerWidth, h: innerHeight }, dpr: devicePixelRatio };
    try { sessionStorage.setItem('__notchappsGesture', JSON.stringify(gesture)); } catch { }
    // A click on something that may start media: the extension takes a picture of it now, before the page changes.
    window.postMessage({ __notchapps: 'gesture', v: VERSION, gesture: { ...gesture, snap: !!(media && rect) } }, '*');
  };

  document.addEventListener('pointerdown', (event) => {
    if (stopped || !event.isTrusted || event.button !== 0) return;
    const element = target(event.target);
    const media = !!(event.target.closest && event.target.closest(CARD));
    remember(element ? box(element) : null, media);
  }, true);
  document.addEventListener('keydown', (event) => {
    if (stopped || !event.isTrusted || event.repeat) return;
    // A key (Space, Shift+N, Enter on a focused item) starts media from the player or the focused item.
    const focused = document.activeElement && document.activeElement !== document.body ? target(document.activeElement) : null;
    const player = media();
    remember((focused && box(focused)) || (player && box(player)) || null, false);
  }, true);

  // The song or video the user last saw start here: only a different one is "new".
  let lastTrack = null;
  let candidate = null;
  const trackKey = (s) => s && [s.title, s.artist].join('\u0001');

  let last = '';
  const publish = (force) => {
    // YouTube Music: nothing during an ad, the notch keeps the last song. YouTube handles ads in youtube().
    if (stopped || (!isYouTube && adShowing())) return;
    const now = state();
    let started = null;
    // Without the site's own metadata the title is the page's, which may still be the old one for a moment: such a
    // track counts as started only once the same title is seen twice in a row.
    const hasMeta = isYouTube ? !!now : !!(session && session.metadata && session.metadata.title);
    const steady = hasMeta || (now && trackKey(now) === candidate);
    candidate = now && now.playing ? trackKey(now) : null;
    if (now && now.playing && steady && trackKey(now) !== lastTrack) {
      lastTrack = trackKey(now);
      const fresh = gesture && Date.now() - gesture.at < GESTURE_SECONDS * 1000 && document.visibilityState === 'visible';
      started = { user: !!fresh, gestureAt: fresh ? gesture.at : null, rect: fresh ? gesture.rect : null,
                  inner: fresh ? gesture.inner : null, dpr: fresh ? gesture.dpr : null };
      // One click starts one flight.
      if (fresh) { gesture = null; try { sessionStorage.removeItem('__notchappsGesture'); } catch { } }
    }
    // Position moves every second; only a change worth showing is sent, plus a beat every 15 s while playing.
    const key = JSON.stringify(now && { ...now, position: null });
    if (!force && !started && key === last) return;
    last = key;
    window.postMessage({ __notchapps: 'state', v: VERSION, state: now, started }, '*');
  };

  // React at once to what changes the song: media events, YouTube's own navigation events, the page title.
  let queued = false;
  const soon = () => {
    if (queued) return;
    queued = true;
    setTimeout(() => { queued = false; publish(false); }, 30);
  };
  for (const type of ['play', 'playing', 'pause', 'ended', 'emptied', 'loadstart', 'loadedmetadata', 'durationchange']) {
    document.addEventListener(type, soon, true);
  }
  for (const type of ['yt-navigate-finish', 'yt-page-data-updated', 'yt-player-updated']) document.addEventListener(type, soon);
  // Only the <title> element: the whole page changes far too often to watch.
  const watchTitle = () => {
    const title = document.querySelector('head > title');
    if (!title) { if (!stopped) setTimeout(watchTitle, 500); return; }
    try { new MutationObserver(soon).observe(title, { childList: true, characterData: true, subtree: true }); } catch { }
  };
  watchTitle();
  timers.push(setInterval(() => publish(false), 500));
  timers.push(setInterval(() => { if (state()?.playing) publish(true); }, 15000));

  window.addEventListener('message', (event) => {
    // 'cmd', not 'command': a copy of this script from extension 0.1 may still run in the tab and would act too.
    if (stopped || event.source !== window || !event.data || event.data.__notchapps !== 'cmd') return;
    const action = event.data.action;
    if (action === 'resend') { publish(true); return; }
    const element = media();
    const run = (name) => { if (handlers[name]) { try { handlers[name]({ action: name }); return true; } catch { } } return false; };
    if (action === 'toggle') {
      const playing = element ? !element.paused : session && session.playbackState === 'playing';
      if (!run(playing ? 'pause' : 'play') && element) playing ? element.pause() : element.play().catch(() => {});
    } else if (action === 'next' || action === 'previous') {
      run(action === 'next' ? 'nexttrack' : 'previoustrack');
    }
    setTimeout(() => publish(true), 300);
  });
})();
