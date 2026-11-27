// Runs in the page's own world: reads the Media Session the site publishes (title, artist, artwork, state) and the
// playing <video>/<audio>, and runs the site's own play/pause/next handlers when the notch asks. Talks only to
// content.js through window messages tagged __notchapps.
(() => {
  // A newer copy (the extension was updated while the tab stayed open) takes over from the older one.
  const VERSION = 17;
  if (window.top !== window || (window.__notchappsPage && window.__notchappsPage.version >= VERSION)) return;
  // Notion has no media of its own to report, and notion.js (the play button) owns the tab's state there: this script
  // would clear it and take over the click that starts a timer.
  if (/(^|\.)notion\.(so|com|site)$/.test(location.hostname)) return;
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
    if (isShorts()) {
      // One player moves from short to short; where a build has one per short, the one on screen.
      return document.getElementById('shorts-player')
        || document.querySelector('ytd-reel-video-renderer[is-active] .html5-video-player, ytd-shorts .html5-video-player');
    }
    // The watch page's player (also while it sits in the miniplayer), never the preview player under the pointer.
    const onWatch = location.pathname === '/watch' || !!document.querySelector('ytd-app[miniplayer-is-active], ytd-miniplayer[active]');
    return onWatch ? Array.from(document.querySelectorAll('#movie_player')).find((p) => !p.closest('#inline-player, ytd-video-preview, #video-preview')) : null;
  };
  const adOn = (player) => !!player && (player.classList.contains('ad-showing') || player.classList.contains('ad-interrupting')
    || (typeof player.getAdState === 'function' && player.getAdState() === 1)
    || !!player.querySelector('.ytp-ad-player-overlay, .ytp-ad-player-overlay-layout, .ytp-ad-persistent-progress-bar-container:not([style*="display: none"])'));
  const addressID = () => {
    if (isShorts()) return location.pathname.split('/')[2] || null;
    return location.pathname === '/watch' ? new URLSearchParams(location.search).get('v') : null;
  };
  // The video the player was asked to play (not an ad running in front of it), when the player says.
  const ytDetails = (player) => {
    try {
      const response = typeof player.getPlayerResponse === 'function' ? player.getPlayerResponse() : null;
      const d = response && response.videoDetails;
      return d && d.videoId && d.title ? { id: d.videoId, title: d.title, author: d.author || '' } : null;
    } catch { return null; }
  };
  // YouTube Music's queue marks the song that plays (or plays once the ad is over).
  const queued = () => {
    const item = document.querySelector('ytmusic-player-queue-item[selected], ytmusic-player-queue-item[play-button-state="playing"], ytmusic-player-queue-item[play-button-state="paused"]');
    const title = item && (item.querySelector('.song-title') || {}).textContent;
    if (!title || !title.trim()) return null;
    const image = item.querySelector('img');
    return { title: title.trim(), author: ((item.querySelector('.byline') || {}).textContent || '').trim(), artwork: image && /^https:/.test(image.src) ? image.src : null };
  };
  // The page's own words for the video in the address, for when the player cannot say yet (an ad in front, still loading).
  const pageTitle = () => {
    let text = '';
    if (isShorts()) {
      const active = document.querySelector('ytd-reel-video-renderer[is-active] h2, ytd-reel-video-renderer[is-active] yt-shorts-video-title-view-model');
      text = ((active && active.textContent) || '').trim() || cleanTitle(document.title);
    } else {
      // Only once the watch page itself has moved on to this video: before that its words are the last video's.
      const page = document.querySelector('ytd-watch-flexy');
      if (!page || page.getAttribute('video-id') !== addressID()) return null;
      text = ((document.querySelector('ytd-watch-metadata h1') || {}).textContent || '').trim() || cleanTitle(document.title);
    }
    return text && text !== 'YouTube' && text !== '-' ? text : null;
  };
  // What each video id was when last seen outside an ad (title, channel or artist, cover).
  const known = new Map();
  // The last thing reported from the page's words alone: publish() waits for it to be seen twice.
  let unsure = false;

  const youtube = () => {
    unsure = false;
    const wanted = addressID();
    const player = ytPlayer();
    // On a watch or Shorts page the player may not be there yet: wait for it rather than drop the row.
    if (!player || typeof player.getVideoData !== 'function') return wanted ? undefined : null;
    const data = player.getVideoData() || {};
    const details = ytDetails(player);
    // An ad runs in front when the page says so, or when the player describes something other than the video it was
    // asked to play.
    const ad = adOn(player) || !!(details && data.video_id && data.video_id !== details.id);

    // Who says what plays, most trusted first; each must agree with the address when the address names a video.
    const agrees = (id) => !wanted || id === wanted;
    let id = null, info = null;
    if (details && agrees(details.id)) {
      id = details.id; info = { title: details.title, author: details.author };
    } else if (!ad && data.video_id && data.title && agrees(data.video_id)) {
      id = data.video_id; info = { title: data.title, author: data.author || '' };
    } else if (wanted && known.has(wanted)) {
      id = wanted; info = known.get(wanted);
    } else if (wanted && !isMusic) {
      // An ad before the video, or the video still loading: the page already names it.
      const title = pageTitle();
      if (title) { id = wanted; info = { title, author: '' }; unsure = true; }
    } else if (ad && isMusic) {
      const song = queued();
      if (song) { id = null; info = song; }
    }
    // Nothing certain for a moment (between two songs, an ad nobody can see past): send nothing, the notch keeps what it shows.
    if (!info || !info.title) return undefined;

    const before = id ? known.get(id) : null;
    const metadata = session && session.metadata;
    const cover = !ad && metadata && metadata.title === info.title ? artwork(metadata) : null;
    info = { title: info.title, author: info.author || (before && before.author) || '',
             artwork: cover || info.artwork || (before && before.artwork) || (id ? `https://i.ytimg.com/vi/${id}/mqdefault.jpg` : null) };
    if (id && !unsure) known.set(id, info);

    const code = typeof player.getPlayerState === 'function' ? player.getPlayerState() : null;
    const element = player.querySelector('video');
    // During an ad the user is waiting for this song or video: it counts as playing.
    const playing = ad || (code == null ? !!element && !element.paused && !element.ended : code === 1 || code === 3);
    const duration = !ad && typeof player.getDuration === 'function' ? player.getDuration() : null;
    const author = info.author || (!isMusic && !isShorts() && (document.querySelector('ytd-watch-metadata #owner #channel-name a, #upload-info #channel-name a') || {}).textContent) || '';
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

  // Productive (app.productive.io): the running timer comes from the web app's own API traffic. Its requests and answers
  // are read as they pass (nothing is asked of the user, no token is typed anywhere), and Stop / Resume are sent to the
  // same API with the headers the page itself used, from this page, so the credentials never leave it.
  const isProductive = /(^|\.)productive\.io$/.test(host);
  const PROD = { fetched: new Set(), seenAt: 0, headers: null, api: null, timersURL: null, timer: null, entry: null, task: null, person: null,
                 today: null, todayAt: 0, stopped: false, busy: false };
  const APIPATH = /\/api\/v2\//;
  // What the page's network traffic looks like (paths with ids folded, no queries or bodies), for the app's log: when
  // the timer does not show, this says what Productive's web app really calls.
  const DIAG = { shape: null, requests: 0, api: 0, seen: new Set(), timerAnswers: 0, headers: [], error: '', sent: '' };
  const trace = (url, method) => {
    try {
      const u = new URL(url, location.href);
      DIAG.requests++;
      if (APIPATH.test(u.pathname)) DIAG.api++;
      if (/\.(js|css|png|jpe?g|svg|gif|woff2?|ico|map)$/.test(u.pathname) || DIAG.seen.size >= 60) return;
      DIAG.seen.add(String(method || 'GET').toUpperCase() + ' ' + u.host + u.pathname.replace(/\/[0-9a-f-]{6,}|\/\d+/g, '/:id'));
    } catch { }
  };
  const prodTimeout = (ms) => AbortSignal.timeout ? AbortSignal.timeout(ms) : undefined;

  const pickHeaders = (source) => {
    const out = {};
    try {
      // Every header the page itself sent (so the browser's cross-origin check passes the same way it does for the page).
      const add = (k, v) => { k = String(k).toLowerCase(); if (v != null && !['content-length', 'cookie', 'host'].includes(k)) out[k] = String(v); };
      if (!source) return out;
      if (typeof source.forEach === 'function' && !Array.isArray(source)) source.forEach((v, k) => add(k, v));
      else if (Array.isArray(source)) source.forEach(([k, v]) => add(k, v));
      else Object.keys(source).forEach((k) => add(k, source[k]));
    } catch { }
    return out;
  };
  const rememberHeaders = (url, found) => {
    if (!found['x-auth-token'] && !found['authorization']) return;
    PROD.headers = Object.assign(PROD.headers || {}, found);
    try { PROD.api = new URL(url, location.href).origin + '/api/v2'; } catch { }
  };

  const index = (included) => {
    const map = {};
    for (const r of included || []) map[r.type + ':' + r.id] = r;
    return map;
  };
  const rel = (resource, name) => {
    const d = resource && resource.relationships && resource.relationships[name] && resource.relationships[name].data;
    return d && d.id ? d : null;
  };

  // Reads one answer of the API. Timers: the one that has no stopped_at is running.
  const seenResponse = (url, method, json) => {
    if (!json || typeof json !== 'object') return;
    let path = '';
    try { path = new URL(url, location.href).pathname; } catch { return; }
    if (!/\/api\/v2\/timers(\/|$)/.test(path)) return;
    method = String(method || 'GET').toUpperCase();
    if (method === 'GET' && /\/timers$/.test(path)) PROD.timersURL = url;
    const list = Array.isArray(json.data) ? json.data : json.data ? [json.data] : [];
    const inc = index(json.included);
    const timers = list.filter((r) => r && r.type === 'timers');
    DIAG.timerAnswers++;
    if (!timers.length) return;
    const running = timers.filter((t) => t.attributes && !t.attributes.stopped_at)
      .sort((a, b) => Date.parse(b.attributes.started_at) - Date.parse(a.attributes.started_at))[0];
    if (running) adopt(running, inc);
    else if (PROD.timer && timers.some((t) => t.id === PROD.timer.id)) { PROD.stopped = true; soon(); }
    else if (!PROD.timer && method === 'GET') { /* nothing runs and nothing did: stay silent */ }
    if (running || PROD.stopped) setTimeout(refreshToday, 300);
    soon();
  };

  const plain = (html) => String(html || '').replace(/<[^>]*>/g, ' ').replace(/&nbsp;/g, ' ').replace(/\s+/g, ' ').trim();
  const adopt = (timer, inc, fromFetch) => {
    const entryRef = rel(timer, 'time_entry');
    const entry = entryRef && inc['time_entries:' + entryRef.id];
    const taskRef = entry && rel(entry, 'task');
    const task = taskRef && inc['tasks:' + taskRef.id];
    const serviceRef = entry && rel(entry, 'service');
    const service = serviceRef && inc['services:' + serviceRef.id];
    const dealRef = service && rel(service, 'deal');
    const deal = dealRef && inc['deals:' + dealRef.id];
    const person = entry && rel(entry, 'person');
    const fresh = !PROD.timer || PROD.timer.id !== timer.id;
    PROD.stopped = false;
    PROD.timer = { id: timer.id, startedAt: Date.parse(timer.attributes.started_at) || Date.now() };
    if (entry) PROD.entry = { id: entry.id, minutes: Number(entry.attributes && entry.attributes.time) || 0 };
    else if (fresh) PROD.entry = null;
    // What the timer runs on: a task, else the entry's note, else the service (budget line) it logs to.
    const a = (r) => (r && r.attributes) || {};
    const title = (task && String(a(task).title || '')) || plain(a(entry).note) || (service && String(a(service).name || '')) || '';
    const where = (deal && String(a(deal).name || '')) || (task ? '' : '');
    if (title || where || entry) {
      PROD.task = { serviceId: service ? service.id : '', id: task ? task.id : '', title: title || 'Productive timer', number: task ? (a(task).task_number || '') : '', where,
                    // Minutes: the task's estimate (its time limit in Productive) and the time worked on it so far.
                    estimate: task ? Number(a(task).initial_estimate) || 0 : 0, worked: task ? Number(a(task).worked_time) || 0 : 0 };
    } else if (fresh) PROD.task = null;
    if (person) PROD.person = person.id;
    // The answer did not say enough: ask once for this timer with its entry, task and service.
    if (fresh) { PROD.seenAt = Date.now(); setTimeout(soon, 700); }
    if (!fromFetch && entryRef && PROD.headers && !PROD.fetched.has(timer.id) && !task && !service && !plain(a(entry).note)) { PROD.fetched.add(timer.id); fetchEntry(entryRef.id, timer.id); }
    shape(timer, entry, json_included_types(inc));
  };
  const json_included_types = (inc) => Array.from(new Set(Object.keys(inc).map((k) => k.split(':')[0])));
  const shape = (timer, entry, types) => {
    DIAG.shape = { timerAttrs: Object.keys(timer.attributes || {}), timerRels: Object.keys(timer.relationships || {}),
                   entryAttrs: entry ? Object.keys(entry.attributes || {}) : null, entryRels: entry ? Object.keys(entry.relationships || {}) : null, included: types };
  };

  const prodFetch = async (path, options = {}) => {
    const api = PROD.api;
    if (!api || !PROD.headers) throw new Error('not seen yet');
    // The page's own headers, nothing added but a content type on a write, and no credentials option: exactly what the
    // page's requests look like to the browser's cross-origin check.
    const headers = Object.assign({}, PROD.headers);
    if (options.method && options.method !== 'GET' && !headers['content-type']) headers['content-type'] = 'application/vnd.api+json';
    const response = await fetch(api + path, Object.assign({ signal: prodTimeout(10000) }, options, { headers }));
    if (!response.ok) throw new Error('HTTP ' + response.status);
    return response.status === 204 ? null : response.json();
  };

  // The entry the timer runs on, with its task and budget line: one request, falling back to fewer includes.
  const fetchEntry = async (entryId, timerId) => {
    for (const include of ['task,service.deal', 'task,service', 'task']) {
      try {
        const json = await prodFetch('/time_entries/' + entryId + '?include=' + include);
        if (json && json.data && PROD.timer && PROD.timer.id === timerId) {
          const inc = index(json.included);
          inc['time_entries:' + json.data.id] = json.data;
          adopt({ type: 'timers', id: timerId, attributes: { started_at: new Date(PROD.timer.startedAt).toISOString(), stopped_at: null },
                  relationships: { time_entry: { data: { type: 'time_entries', id: json.data.id } } } }, inc, true);
        }
        break;
      } catch (e) { DIAG.error = 'entry ' + include + ': ' + String(e && e.message || e); }
    }
    soon();
  };

  // Timers started elsewhere (the Productive app, another browser) show up on the next look.
  const refreshTimers = async () => {
    if (!isProductive || PROD.busy || !PROD.headers) return;
    PROD.busy = true;
    try {
      const query = PROD.person ? '/timers?filter[person_id]=' + PROD.person + '&sort=-started_at&page[size]=5&include=time_entry.task,time_entry.service' : null;
      let json = null;
      if (query) json = await prodFetch(query);
      else if (PROD.timersURL) {
        const response = await fetch(PROD.timersURL, { headers: Object.assign({}, PROD.headers) });
        json = response.ok ? await response.json() : null;
      }
      if (json) {
        const inc = index(json.included);
        const running = (json.data || []).filter((t) => !t.attributes.stopped_at)
          .sort((a, b) => Date.parse(b.attributes.started_at) - Date.parse(a.attributes.started_at))[0];
        if (running) adopt(running, inc);
        else if (PROD.timer && !PROD.stopped) { PROD.stopped = true; }
      }
    } catch { } finally { PROD.busy = false; }
    soon();
  };

  // Time logged today, from the person's latest entries (their own date field says which are today's).
  const today = () => { const d = new Date(); return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); };
  const refreshToday = async () => {
    if (!PROD.person || !PROD.headers || Date.now() - PROD.todayAt < 20000) return;
    PROD.todayAt = Date.now();
    try {
      const json = await prodFetch('/time_entries?filter[person_id]=' + PROD.person + '&sort=-date&page[size]=100');
      const day = today();
      PROD.today = (json.data || []).filter((e) => e.attributes && e.attributes.date === day)
        .reduce((sum, e) => sum + (Number(e.attributes.time) || 0), 0);
    } catch { }
    soon();
  };

  // Productive's own icon, for the row in the notch: the page's touch icon, else its largest icon, else /favicon.ico.
  const favicon = () => {
    try {
      const touch = document.querySelector('link[rel="apple-touch-icon"], link[rel="apple-touch-icon-precomposed"]');
      const icons = Array.from(document.querySelectorAll('link[rel~="icon"]'))
        .filter((l) => l.href && !/\.svg(\?|$)/i.test(l.href))
        .sort((x, y) => (parseInt(String(y.sizes && y.sizes[0] || '0'), 10) || 0) - (parseInt(String(x.sizes && x.sizes[0] || '0'), 10) || 0));
      const pick = (touch && touch.href) || (icons[0] && icons[0].href);
      return /^https:/.test(pick) ? pick : null;
    } catch { return null; }
  };

  const productive = () => {
    if (!PROD.timer) return null;
    // The answer that names the task may still be on its way: Productive's own name for a timer until then.
    // A timer that has just started waits a moment for its name (one request) so the card flies in with the right title.
    if (!PROD.task && !PROD.stopped && Date.now() - PROD.seenAt < 700 && PROD.headers) return undefined;
    const label = PROD.task || { title: 'Productive timer', number: '', where: '' };
    const running = !PROD.stopped;
    const base = (PROD.entry ? PROD.entry.minutes : 0) * 60000;
    return {
      kind: 'timer', title: label.title, artist: label.number ? '#' + label.number : (label.where || ''), album: '', artwork: favicon(), playing: running,
      startedAt: running ? PROD.timer.startedAt - base : null, timerId: PROD.timer.id, todayMinutes: PROD.today,
      taskId: label.id || '', serviceId: label.serviceId || '', estimateMinutes: label.estimate || 0, workedMinutes: label.worked || 0, runStartedAt: running ? PROD.timer.startedAt : null, entryMinutes: PROD.entry ? PROD.entry.minutes : 0,
      duration: null, position: null, site: host, canNext: false, canPrevious: false,
    };
  };

  const productiveCommand = async (action) => {
    if (!PROD.timer) return false;
    try {
      if (PROD.stopped && PROD.entry && (action === 'toggle' || action === 'resume')) {
        const json = await prodFetch('/timers', { method: 'POST', body: JSON.stringify({ data: { type: 'timers',
          relationships: { time_entry: { data: { type: 'time_entries', id: PROD.entry.id } } } } }) });
        if (json && json.data) adopt(json.data, index(json.included));
        PROD.stopped = false;
        PROD.timer = { id: json.data.id, startedAt: Date.parse(json.data.attributes.started_at) || Date.now() };
      } else if (!PROD.stopped && (action === 'toggle' || action === 'stop')) {
        await prodFetch('/timers/' + PROD.timer.id + '/stop', { method: 'PATCH' });
        PROD.stopped = true;
      }
    } catch (e) { DIAG.error = String(e && e.message || e); return false; }
    PROD.todayAt = 0;
    refreshToday();
    setTimeout(refreshTimers, 800);
    soon();
    return true;
  };

  if (isProductive) {
    const realFetch = window.fetch;
    window.fetch = function (input, init) {
      let url = '', method = 'GET';
      try {
        url = typeof input === 'string' ? input : (input && input.url) || String(input);
        method = (init && init.method) || (input && input.method) || 'GET';
        trace(url, method);
        if (APIPATH.test(url)) rememberHeaders(url, Object.assign(pickHeaders(input && input.headers), pickHeaders(init && init.headers)));
      } catch { }
      const promise = realFetch.apply(this, arguments);
      if (APIPATH.test(url)) promise.then((r) => { try { r.clone().json().then((j) => seenResponse(url, method, j)).catch(() => { }); } catch { } }, () => { });
      return promise;
    };
    const proto = XMLHttpRequest.prototype;
    const open = proto.open, setHeader = proto.setRequestHeader, send = proto.send;
    proto.open = function (method, url) { this.__nUrl = String(url); this.__nMethod = method; this.__nHeaders = {}; return open.apply(this, arguments); };
    proto.setRequestHeader = function (k, v) { try { if (this.__nHeaders) this.__nHeaders[k] = v; } catch { } return setHeader.apply(this, arguments); };
    proto.send = function () {
      const url = this.__nUrl;
      if (url) trace(url, this.__nMethod);
      if (url && APIPATH.test(url)) {
        rememberHeaders(url, pickHeaders(this.__nHeaders));
        this.addEventListener('load', () => {
          try { if (this.responseType === '' || this.responseType === 'text') seenResponse(url, this.__nMethod, JSON.parse(this.responseText)); else if (this.responseType === 'json') seenResponse(url, this.__nMethod, this.response); } catch { }
        });
      }
      return send.apply(this, arguments);
    };
    const sendDiag = () => {
      DIAG.headers = PROD.headers ? Object.keys(PROD.headers) : [];
      const diag = { requests: DIAG.requests, api: DIAG.api, timerAnswers: DIAG.timerAnswers, headers: DIAG.headers,
                     timer: PROD.timer ? { running: !PROD.stopped, title: PROD.task ? PROD.task.title.slice(0, 40) : null, entry: !!PROD.entry, person: !!PROD.person } : null,
                     paths: Array.from(DIAG.seen).slice(-40), shape: DIAG.shape || null, error: DIAG.error, host, version: VERSION };
      // Only a change that matters is sent (the timer, an error, the headers); request counts and the path list change
      // all the time and are not worth a message each.
      const json = JSON.stringify({ ...diag, requests: 0, api: 0, timerAnswers: 0, paths: DIAG.sent ? 0 : diag.paths });
      if (json === DIAG.sent) return;
      DIAG.sent = json;
      window.postMessage({ __notchapps: 'diag', v: VERSION, diag }, '*');
    };
    timers.push(setInterval(sendDiag, 5000));
    setTimeout(sendDiag, 2000);
    timers.push(setInterval(refreshTimers, 5000));
    document.addEventListener('visibilitychange', () => { if (document.visibilityState === 'visible') refreshTimers(); });
    timers.push(setInterval(() => { if (PROD.timer && !PROD.stopped) refreshToday(); }, 60000));
  }

  const state = () => {
    if (isYouTube) return youtube();
    if (isProductive) return productive();
    const metadata = session && session.metadata;
    const element = media();
    if (!element && !metadata) return null;
    // A short clip with no title of its own is a sound the page plays (a message sent or received in a chat), not
    // music or a video: it is not shown.
    if (element && !(metadata && metadata.title) && isFinite(element.duration) && element.duration < 45) return null;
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
  const trackKey = (s) => s && [s.title, s.artist, s.timerId || ''].join('\u0001');

  let last = '';
  const publish = (force) => {
    if (stopped) return;
    const now = state();
    if (now === undefined) return;
    let started = null;
    // Without the site's own metadata the title is the page's, which may still be the old one for a moment: such a
    // track counts as started only once the same title is seen twice in a row.
    const hasMeta = isProductive ? !!now : isYouTube ? !!now && !unsure : !!(session && session.metadata && session.metadata.title);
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
  let pending = false;
  const soon = () => {
    if (pending) return;
    pending = true;
    setTimeout(() => { pending = false; publish(false); }, 30);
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
    if (action === 'refresh') { if (isProductive) refreshTimers(); return; }
    if (isProductive) { productiveCommand(action).then(() => setTimeout(() => publish(true), 300)); return; }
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
