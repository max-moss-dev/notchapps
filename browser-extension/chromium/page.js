// Runs in the page's own world: reads the Media Session the site publishes (title, artist, artwork, state) and the
// playing <video>/<audio>, and runs the site's own play/pause/next handlers when the notch asks. Talks only to
// content.js through window messages tagged __notchapps.
(() => {
  // A newer copy (the extension was updated while the tab stayed open) takes over from the older one.
  const VERSION = 7;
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

  // YouTube, YouTube Music and Shorts: the Media Session follows whatever plays (hover previews, ads), so the song or
  // video comes from the site's own player instead: what it has open, its state, and its controls.
  const host = location.hostname;
  const isMusic = host === 'music.youtube.com';
  const isYouTube = isMusic || /^(www\.|m\.)?youtube\.com$/.test(host);
  const isShorts = () => !isMusic && location.pathname.startsWith('/shorts/');
  const cleanTitle = (t) => String(t || '').replace(/^\(\d+\)\s*/, '').replace(/\s+-\s+YouTube$/, '').trim();

  const ytPlayer = () => {
    if (isMusic) return document.getElementById('movie_player');
    if (isShorts()) return document.getElementById('shorts-player');
    // The watch page's player (also while it sits in the miniplayer), never the preview player under the pointer.
    const onWatch = location.pathname === '/watch' || !!document.querySelector('ytd-app[miniplayer-is-active], ytd-miniplayer[active]');
    return onWatch ? Array.from(document.querySelectorAll('#movie_player')).find((p) => !p.closest('#inline-player, ytd-video-preview, #video-preview')) : null;
  };
  const adOn = (player) => !!player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')
    || (typeof player.getAdState === 'function' && player.getAdState() === 1));
  const addressID = () => {
    if (isShorts()) return location.pathname.split('/')[2] || null;
    return location.pathname === '/watch' ? new URLSearchParams(location.search).get('v') : null;
  };
  // What each video id was when last seen outside an ad (title, channel or artist, cover).
  const known = new Map();

  const youtube = () => {
    const player = ytPlayer();
    if (!player || typeof player.getVideoData !== 'function') return null;
    const ad = adOn(player);
    const wanted = addressID();
    // The player describes an ad, or is between two songs, whenever its video is not the one in the address: then
    // nothing is known for a moment (undefined: send nothing, the notch keeps what it shows). During an ad on
    // YouTube the player usually still describes the video that follows, and that is used.
    let data = player.getVideoData() || {};
    if (wanted && data.video_id && data.video_id !== wanted) return undefined;
    if (ad && !wanted) return undefined;
    const id = data.video_id || wanted;
    if (!id) return null;
    let info = known.get(id);
    if (data.title) {
      const metadata = session && session.metadata;
      const cover = !ad && metadata && metadata.title === data.title ? artwork(metadata) : null;
      info = { title: data.title, author: data.author || (info && info.author) || '',
               artwork: cover || (info && info.artwork) || `https://i.ytimg.com/vi/${id}/mqdefault.jpg` };
      known.set(id, info);
    } else if (!info && !isMusic) {
      const title = cleanTitle(document.title);
      if (title && title !== 'YouTube' && title !== '-') info = { title, author: '', artwork: `https://i.ytimg.com/vi/${id}/mqdefault.jpg` };
    }
    // A song that is still loading has no title yet: wait for it rather than report nothing.
    if (!info || !info.title) return undefined;
    const code = typeof player.getPlayerState === 'function' ? player.getPlayerState() : null;
    // During an ad the user is waiting for this song or video: it counts as playing.
    const playing = ad || code === 1 || code === 3;
    const duration = !ad && typeof player.getDuration === 'function' ? player.getDuration() : null;
    const author = info.author || (!isMusic && (document.querySelector('ytd-watch-metadata #owner #channel-name a, #upload-info #channel-name a') || {}).textContent) || '';
    return {
      title: info.title, artist: String(author).trim(), album: '', artwork: info.artwork, playing,
      duration: duration && isFinite(duration) && duration > 0 ? duration : null,
      position: !ad && duration && typeof player.getCurrentTime === 'function' ? player.getCurrentTime() : null,
      site: host, canNext: !isShorts(), canPrevious: isMusic || new URLSearchParams(location.search).has('list'),
    };
  };

  // The site's own player handles play, pause, next and previous (YouTube's Media Session handlers are not reliable).
  const ytCommand = (action) => {
    const player = ytPlayer();
    if (!player || typeof player.pauseVideo !== 'function') return false;
    const code = player.getPlayerState();
    if (action === 'toggle') { code === 1 || code === 3 ? player.pauseVideo() : player.playVideo(); return true; }
    if (action === 'next' && typeof player.nextVideo === 'function') { player.nextVideo(); return true; }
    if (action === 'previous' && typeof player.previousVideo === 'function') { player.previousVideo(); return true; }
    return false;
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

  // What the user last clicked or pressed in this tab. A song or video that starts within a few seconds of it was
  // started by the user, and flies into the notch from the thing clicked (its card in a list, or the player).
  // Kept in sessionStorage so a click that loads a new page of the same site still counts.
  const GESTURE_SECONDS = 10;
  const CARD = [
    'ytd-rich-item-renderer', 'ytd-video-renderer', 'ytd-compact-video-renderer', 'ytd-playlist-video-renderer',
    'ytd-playlist-panel-video-renderer', 'ytd-grid-video-renderer', 'ytd-reel-item-renderer',
    'ytmusic-responsive-list-item-renderer', 'ytmusic-two-row-item-renderer', 'ytmusic-player-queue-item',
    'ytmusic-player-bar', 'ytmusic-player', 'ytd-reel-video-renderer', '.html5-video-player', 'video', 'audio',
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
  // Shorts change with a scroll: that is the user starting the next one, from the player.
  let lastWheel = 0;
  document.addEventListener('wheel', (event) => {
    if (stopped || !event.isTrusted || !isShorts() || Date.now() - lastWheel < 800) return;
    lastWheel = Date.now();
    const player = ytPlayer();
    remember(player ? box(player) : null, false);
  }, { capture: true, passive: true });
  document.addEventListener('keydown', (event) => {
    if (stopped || !event.isTrusted || event.repeat) return;
    // A key (Space, Shift+N, Enter on a focused item) starts media from the player or the focused item.
    const focused = document.activeElement && document.activeElement !== document.body ? target(document.activeElement) : null;
    const player = (isYouTube && ytPlayer()) || media();
    remember((focused && box(focused)) || (player && box(player)) || null, false);
  }, true);

  // The song or video the user last saw start here: only a different one is "new".
  let lastTrack = null;
  let candidate = null;
  const trackKey = (s) => s && [s.title, s.artist].join('\u0001');

  let last = '';
  const publish = (force) => {
    if (stopped) return;
    const now = state();
    if (now === undefined) return;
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
  timers.push(setInterval(() => { const now = state(); if (now && now.playing) publish(true); }, 15000));

  window.addEventListener('message', (event) => {
    // 'cmd', not 'command': a copy of this script from extension 0.1 may still run in the tab and would act too.
    if (stopped || event.source !== window || !event.data || event.data.__notchapps !== 'cmd') return;
    const action = event.data.action;
    if (action === 'resend') { publish(true); return; }
    if (isYouTube && ytCommand(action)) { setTimeout(() => publish(true), 300); return; }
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
