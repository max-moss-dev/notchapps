// Pomodoro state: pure functions over a small saved object, so the page, the island status and the tests agree.
(function () {
  'use strict';
  const KEY = 'pomo.timer.v1';
  const DEFAULTS = { focus: 25, short: 5, long: 15 };
  const LIMITS = { focus: [1, 90], short: [1, 30], long: [1, 60] };
  const LABELS = { focus: 'Focus', short: 'Short break', long: 'Long break' };
  const CYCLE = 4;

  const settings = () => window.notch?.settings;

  function minutes(phase) {
    const value = Number(settings()?.get(phase));
    const [min, max] = LIMITS[phase];
    return Number.isFinite(value) && value >= min ? Math.min(max, value) : DEFAULTS[phase];
  }

  const duration = phase => minutes(phase) * 60000;

  function fresh(phase = 'focus', completed = 0) {
    const ms = duration(phase);
    return { phase, duration: ms, remaining: ms, endAt: null, running: false, completed, day: today(), today: 0 };
  }

  function today() {
    const d = new Date();
    return d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate();
  }

  function valid(s) {
    return s && LABELS[s.phase] && Number.isFinite(s.duration) && s.duration > 0 && Number.isFinite(s.remaining) &&
      s.remaining >= 0 && Number.isInteger(s.completed) && s.completed >= 0 && typeof s.running === 'boolean' &&
      (!s.running || Number.isFinite(s.endAt));
  }

  function read() {
    try {
      const s = JSON.parse(localStorage.getItem(KEY) || 'null');
      if (!valid(s)) return fresh();
      if (s.day !== today()) { s.day = today(); s.today = 0; }
      if (!Number.isInteger(s.today)) s.today = 0;
      return s;
    } catch (e) {
      return fresh();
    }
  }

  function save(s) {
    try { localStorage.setItem(KEY, JSON.stringify(s)); } catch (e) { console.error(e); }
    window.dispatchEvent(new Event('pomochange'));
    return s;
  }

  const left = (s, now = Date.now()) => s.running ? Math.max(0, s.endAt - now) : s.remaining;

  function format(ms) {
    const total = Math.ceil(Math.max(0, ms) / 1000);
    return String(Math.floor(total / 60)).padStart(2, '0') + ':' + String(total % 60).padStart(2, '0');
  }

  /// The session after `s`. Only a finished focus session counts; every fourth one earns the long break.
  function next(s, earned) {
    const counted = earned && s.phase === 'focus';
    const completed = s.completed + (counted ? 1 : 0);
    const phase = s.phase === 'focus' ? (counted && completed % CYCLE === 0 ? 'long' : 'short') : 'focus';
    const ms = duration(phase);
    return { phase, duration: ms, remaining: ms, endAt: null, running: false, completed, day: s.day || today(), today: (s.today || 0) + (counted ? 1 : 0) };
  }

  /// Moves a session whose deadline passed on to the next one. Returns [state, finished session or null].
  function tick(now = Date.now()) {
    const s = read();
    if (!s.running || left(s, now) > 0) return [s, null];
    const after = next(s, true);
    if (settings()?.get('auto') === true) { after.running = true; after.endAt = now + after.duration; }
    return [save(after), s];
  }

  function act(action) {
    let [s] = tick();
    switch (action) {
      case 'start':
        if (!s.running) { s.running = true; s.endAt = Date.now() + s.remaining; }
        break;
      case 'pause':
        if (s.running) { s.remaining = left(s); s.running = false; s.endAt = null; }
        break;
      case 'toggle':
        return act(s.running ? 'pause' : 'start');
      case 'reset':
        s.remaining = s.duration; s.running = false; s.endAt = null;
        break;
      case 'skip':
        s = next(s, false);
        break;
      default:
        if (action && action.startsWith('phase:')) {
          const phase = action.slice(6);
          if (LABELS[phase] && !s.running) s = Object.assign(fresh(phase, s.completed), { day: s.day, today: s.today });
          break;
        }
        throw new Error('Unknown timer action: ' + action);
    }
    return save(s);
  }

  /// A duration changed: an idle session that has not started picks it up at once.
  function durationsChanged() {
    const s = read();
    if (!s.running && s.remaining === s.duration) {
      s.duration = duration(s.phase); s.remaining = s.duration;
      save(s);
    }
  }

  window.Pomo = { KEY, DEFAULTS, LIMITS, LABELS, CYCLE, minutes, duration, fresh, read, save, left, format, next, tick, act, durationsChanged };
})();
