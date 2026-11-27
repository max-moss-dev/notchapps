// Tasks: the list and its timers. Saved in the app's data folder (notch.setAppState), with a local copy as a fallback.
// On the first run the open to-dos of the old Notes app (notes.json in the same data folder) come over with their time.
(function () {
  'use strict';
  const KEY = 'tasks.v1';
  const notch = window.notch;
  const DEFAULT_BADGES = {
    priority: [
      { id: 'low', label: 'Low', color: '#5fd38d' },
      { id: 'medium', label: 'Medium', color: '#f5b63d' },
      { id: 'high', label: 'High', color: '#ff8a4c' },
      { id: 'urgent', label: 'Urgent', color: '#f0584d' }
    ],
    type: [
      { id: 'work', label: 'Work', color: '#5b9dff' },
      { id: 'personal', label: 'Personal', color: '#b07cf6' }
    ]
  };
  const copyBadges = b => ({ priority: b.priority.map(o => ({ ...o })), type: b.type.map(o => ({ ...o })) });
  let data = { version: 1, tasks: [], imported: false, badges: copyBadges(DEFAULT_BADGES) };
  const listeners = new Set();

  const uid = () => Date.now().toString(36) + Math.random().toString(36).slice(2, 8);
  const now = () => Date.now();

  const ALLOWED_TAGS = new Set(['b', 'i', 'u', 's', 'ul', 'ol', 'li', 'a', 'br', 'p', 'code', 'h3']);
  const VOID_TAGS = new Set(['br']);
  const DROP_CONTENT = new Set(['script', 'style', 'iframe', 'object', 'embed', 'template']);
  const MAX_NOTES = 20000;

  /// Notes HTML reduced to b, i, u, s, ul, ol, li, a (http/https href only), br, p, code, h3 with no other attributes.
  /// Works on text (no DOM) so the same cleaning runs on load and on save.
  function sanitizeNotes(html) {
    html = String(html == null ? '' : html).slice(0, MAX_NOTES * 2).replace(/<[^>]*$/, '');
    const text = s => s.replace(/&(?!(?:[a-zA-Z]+|#\d+|#x[0-9a-fA-F]+);)/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
    const tag = /<(\/?)([a-zA-Z][a-zA-Z0-9]*)((?:"[^"]*"|'[^']*'|[^'">])*)>/g;
    const aliases = { strong: 'b', em: 'i', strike: 's', del: 's' };
    let out = '', last = 0, m, skip = null;
    const open = [];
    const closeTo = name => {
      const at = open.lastIndexOf(name);
      if (at < 0) return;
      while (open.length > at) out += '</' + open.pop() + '>';
    };
    html = html.replace(/<!--[\s\S]*?-->/g, '');
    while ((m = tag.exec(html))) {
      const between = html.slice(last, m.index);
      last = m.index + m[0].length;
      let name = m[2].toLowerCase();
      if (skip) {
        if (m[1] && name === skip) skip = null;
        continue;
      }
      out += text(between);
      if (!m[1] && DROP_CONTENT.has(name)) { skip = name; continue; }
      name = aliases[name] || name;
      if (name === 'div') name = 'p';
      if (!ALLOWED_TAGS.has(name)) continue;
      if (m[1]) { closeTo(name); continue; }
      if (VOID_TAGS.has(name)) { out += '<br>'; continue; }
      if (name === 'a') {
        const href = /\shref\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))/i.exec(m[3]);
        const url = href ? (href[1] || href[2] || href[3] || '').trim().replace(/&amp;/g, '&') : '';
        if (!/^https?:\/\//i.test(url) || /[\s"'<>]/.test(url)) continue;
        out += '<a href="' + url.replace(/&/g, '&amp;') + '">';
      } else {
        out += '<' + name + '>';
      }
      open.push(name);
    }
    if (!skip) out += text(html.slice(last));
    while (open.length) out += '</' + open.pop() + '>';
    out = out.trim();
    // Nothing but empty tags and spaces is no note.
    if (!out.replace(/<[^>]*>/g, '').replace(/&nbsp;|\s/g, '')) return '';
    if (out.length <= MAX_NOTES) return out;
    // Too long: cut, drop a half tag or entity at the cut, and sanitize again so every open tag is closed.
    return sanitizeNotes(out.slice(0, MAX_NOTES - 40).replace(/<[^>]*$/, '').replace(/&#?\w*$/, ''));
  }

  const COLOR = /^#[0-9a-fA-F]{6}$/;
  function normalizedBadges(raw) {
    const result = copyBadges(DEFAULT_BADGES);
    if (!raw || typeof raw !== 'object') return result;
    for (const kind of ['priority', 'type']) {
      if (!Array.isArray(raw[kind])) continue;
      const seen = new Set();
      const list = [];
      for (const o of raw[kind]) {
        if (!o || typeof o.id !== 'string' || !o.id || seen.has(o.id)) continue;
        const label = String(o.label == null ? '' : o.label).trim().slice(0, 24);
        if (!label) continue;
        seen.add(o.id);
        list.push({ id: o.id.slice(0, 40), label, color: COLOR.test(o.color) ? o.color.toLowerCase() : '#8e8e93' });
      }
      result[kind] = list;
    }
    return result;
  }

  function normalized(raw) {
    if (!raw || !Array.isArray(raw.tasks)) return null;
    const tasks = raw.tasks.filter(t => t && typeof t.id === 'string' && typeof t.title === 'string').map(t => ({
      id: t.id,
      title: t.title.slice(0, 1000),
      done: !!t.done,
      doneAt: Number.isFinite(t.doneAt) ? t.doneAt : null,
      spent: Number.isFinite(t.spent) && t.spent > 0 ? t.spent : 0,
      startedAt: Number.isFinite(t.startedAt) ? t.startedAt : null,
      // A time limit in minutes (the warning and the alert come from it); null: none.
      limit: Number.isFinite(t.limit) && t.limit > 0 ? Math.min(t.limit, 1440) : null,
      created: Number.isFinite(t.created) ? t.created : now(),
      notes: typeof t.notes === 'string' ? sanitizeNotes(t.notes) : '',
      priority: typeof t.priority === 'string' && t.priority ? t.priority : null,
      type: typeof t.type === 'string' && t.type ? t.type : null
    }));
    return { version: 1, tasks, imported: !!raw.imported, badges: normalizedBadges(raw.badges) };
  }

  /// Open to-dos of the old Notes app, with the time tracked on them.
  function fromNotes(text) {
    try {
      const notes = JSON.parse(text);
      const tasks = [];
      for (const page of notes.pages || []) {
        for (const block of page.blocks || []) {
          const title = String(block.text || '').trim();
          if (block.type !== 'todo' || block.checked || !title) continue;
          tasks.push({ id: 'n-' + block.id, title: title.slice(0, 1000), done: false, doneAt: null,
            spent: Number.isFinite(block.spent) ? block.spent : 0, startedAt: null, created: page.updated || now() });
        }
      }
      return tasks;
    } catch (e) {
      console.error('Notes import failed', e);
      return [];
    }
  }

  async function load() {
    let loaded = null;
    try {
      const result = await notch?.getAppState();
      loaded = normalized(JSON.parse(result?.values?.[KEY] || 'null'));
    } catch (e) { console.error(e); }
    if (!loaded) {
      try { loaded = normalized(JSON.parse(localStorage.getItem(KEY) || 'null')); } catch (e) { console.error(e); }
    }
    data = loaded || data;
    if (!data.imported) {
      const text = await Promise.resolve(notch?.readDataFile('notes.json')).catch(() => null);
      if (text) {
        const known = new Set(data.tasks.map(t => t.id));
        data.tasks.push(...fromNotes(text).filter(t => !known.has(t.id)));
      }
      data.imported = true;
      save();
    }
    emit();
  }

  let saveTimer = null;
  function save() {
    const json = JSON.stringify(data);
    try { localStorage.setItem(KEY, json); } catch (e) { console.error(e); }
    clearTimeout(saveTimer);
    pending = json;
    saveTimer = setTimeout(flush, 300);
  }

  /// Sends the last change to the app now. The page calls it when it is hidden or closing: a change made less than 300 ms
  /// before would otherwise never reach the app's copy, which is the one read first on the next start.
  let pending = null;
  function flush() {
    clearTimeout(saveTimer);
    if (pending == null) return;
    const json = pending;
    pending = null;
    Promise.resolve(notch?.setAppState({ values: { [KEY]: json } })).catch(console.error);
  }

  function emit() { for (const listener of listeners) { try { listener(); } catch (e) { console.error(e); } } }
  function change() { save(); emit(); }

  const find = id => data.tasks.find(t => t.id === id);
  const elapsed = (t, at = now()) => t.spent + (t.startedAt ? Math.max(0, at - t.startedAt) : 0);
  const running = () => data.tasks.find(t => t.startedAt && !t.done) || null;

  function stopTimer(t) {
    if (!t || !t.startedAt) return;
    t.spent = elapsed(t);
    t.startedAt = null;
  }

  const Tasks = {
    load,
    flush,
    on(listener) { listeners.add(listener); return () => listeners.delete(listener); },
    all: () => data.tasks,
    open: () => data.tasks.filter(t => !t.done),
    done: () => data.tasks.filter(t => t.done),
    running,
    elapsed,
    add(title) {
      title = String(title || '').trim().slice(0, 1000);
      if (!title) return null;
      const task = { id: uid(), title, done: false, doneAt: null, spent: 0, startedAt: null, created: now(), notes: '', priority: null, type: null };
      data.tasks.push(task);
      change();
      return task;
    },
    rename(id, title) {
      const t = find(id);
      title = String(title || '').trim().slice(0, 1000);
      if (!t || !title || t.title === title) return;
      t.title = title;
      change();
    },
    remove(id) {
      data.tasks = data.tasks.filter(t => t.id !== id);
      change();
    },
    /// Title and notes together (the editor's Save). The title stays plain text; the notes are cleaned.
    update(id, fields) {
      const t = find(id);
      if (!t || !fields) return;
      if ('title' in fields) {
        const title = String(fields.title || '').trim().slice(0, 1000);
        if (title) t.title = title;
      }
      if ('notes' in fields) t.notes = sanitizeNotes(fields.notes);
      change();
    },
    /// Sets the time spent on the task (ms). A running timer keeps counting from now on top of it.
    setSpent(id, ms) {
      const t = find(id);
      if (!t || !Number.isFinite(ms)) return;
      t.spent = Math.max(0, Math.min(Math.round(ms), 1000 * 3600 * 999));
      if (t.startedAt) t.startedAt = now();
      change();
    },
    /// `kind` is 'priority' or 'type'; `badgeId` an id from badges(kind), or null to clear.
    setBadge(id, kind, badgeId) {
      const t = find(id);
      if (!t || (kind !== 'priority' && kind !== 'type')) return;
      const value = badgeId && data.badges[kind].some(o => o.id === badgeId) ? badgeId : null;
      if (t[kind] === value) return;
      t[kind] = value;
      change();
    },
    badges: kind => data.badges[kind],
    /// The badge of a task (kind, id) as {id,label,color}, or null when it has none or its definition was deleted.
    badgeOf: (t, kind) => (t && t[kind] && data.badges[kind].find(o => o.id === t[kind])) || null,
    addBadge(kind, label, color) {
      if (kind !== 'priority' && kind !== 'type') return null;
      label = String(label || '').trim().slice(0, 24);
      if (!label) return null;
      const badge = { id: uid(), label, color: COLOR.test(color) ? color.toLowerCase() : '#8e8e93' };
      data.badges[kind].push(badge);
      change();
      return badge;
    },
    updateBadge(kind, badgeId, fields) {
      const o = data.badges[kind] && data.badges[kind].find(b => b.id === badgeId);
      if (!o || !fields) return;
      if ('label' in fields) { const l = String(fields.label || '').trim().slice(0, 24); if (l) o.label = l; }
      if ('color' in fields && COLOR.test(fields.color)) o.color = fields.color.toLowerCase();
      change();
    },
    /// Deleting an option also clears it from the tasks that had it.
    removeBadge(kind, badgeId) {
      if (!data.badges[kind]) return;
      data.badges[kind] = data.badges[kind].filter(b => b.id !== badgeId);
      for (const t of data.tasks) if (t[kind] === badgeId) t[kind] = null;
      change();
    },
    resetBadges() { data.badges = copyBadges(DEFAULT_BADGES); change(); },
    /// Starts the task's timer; any other running timer pauses first.
    start(id) {
      const t = find(id);
      if (!t || t.done || t.startedAt) return;
      stopTimer(running());
      t.startedAt = now();
      change();
    },
    pause(id) {
      const t = id ? find(id) : running();
      if (!t || !t.startedAt) return;
      stopTimer(t);
      change();
    },
    /// Minutes, or null / 0 to remove the limit.
    setLimit(id, minutes) {
      const t = find(id);
      if (!t) return;
      t.limit = minutes > 0 ? Math.min(Math.round(minutes), 1440) : null;
      change();
    },
    toggleDone(id) {
      const t = find(id);
      if (!t) return;
      stopTimer(t);
      t.done = !t.done;
      t.doneAt = t.done ? now() : null;
      change();
    },
    clearDone() {
      data.tasks = data.tasks.filter(t => !t.done);
      change();
    }
  };

  /// "1:05:09" for a running clock, "12m" / "1h 5m" for totals.
  Tasks.clock = function (ms) {
    const s = Math.floor(ms / 1000), h = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, sec = s % 60;
    return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(sec).padStart(2, '0');
  };
  Tasks.total = function (ms) {
    const m = Math.round(ms / 60000);
    if (m < 1) return ms > 0 ? '<1m' : '';
    return m >= 60 ? Math.floor(m / 60) + 'h' + (m % 60 ? ' ' + (m % 60) + 'm' : '') : m + 'm';
  };
  Tasks._fromNotes = fromNotes;
  Tasks._normalized = normalized;
  Tasks.sanitizeNotes = sanitizeNotes;
  Tasks.PRESET_COLORS = ['#5fd38d', '#5b9dff', '#b07cf6', '#f5b63d', '#ff8a4c', '#f0584d', '#ff6fa8', '#8e8e93'];

  window.Tasks = Tasks;
})();
