// The tested browser code an Artifact copies to talk to NotchApps. Served to Claude by get_notch_artifact_kit.
// `notchKit` must stay self-contained: its source text is pasted into pages as it is.

function notchKit({ appId, key = appId, initial = {}, onState = () => {}, onStatus = () => {} } = {}) {
  const HOST = 'host:NotchApps';
  const now = () => Date.now();
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  const valid = value => Boolean(value) && typeof value === 'object' && typeof value.ts === 'number';
  const storageKey = key ? `notchkit:${key}` : null;

  let state = { ...initial, ts: 0 };
  try {
    const saved = storageKey && JSON.parse(localStorage.getItem(storageKey));
    if (valid(saved)) state = saved;
  } catch {}

  let channel = null;
  try { if (storageKey) channel = new BroadcastChannel(storageKey); } catch {}

  let status = 'connecting';
  const setStatus = next => { if (next !== status) { status = next; onStatus(next); } };

  function keep() {
    try { if (storageKey) localStorage.setItem(storageKey, JSON.stringify(state)); } catch {}
  }
  // A newer snapshot from another view or from the notch. Never writes back.
  function adopt(next) {
    if (!valid(next) || next.ts <= state.ts) return;
    state = next;
    keep();
    onState(state);
  }
  if (channel) channel.onmessage = event => adopt(event.data);

  const connection = (async () => {
    const mcp = window.claude && claude.use ? await claude.use('mcp').catch(() => null) : null;
    if (!mcp) setStatus('unavailable');
    return mcp;
  })();

  async function call(tool, input) {
    const mcp = await connection;
    if (!mcp) throw { code: 'unavailable' };
    return (await mcp.callTool(HOST, tool, input, { cache: false })).payload;
  }

  // Codes where the same call may succeed later by itself.
  const passing = error => ['rate_limited', 'server_unavailable', 'upstream_error', 'tool_error'].includes(error && error.code);
  const describe = error => {
    const code = error && error.code;
    if (code === 'unavailable' || code === 'not_granted' || code === 'capability_disabled') return 'unavailable';
    if (code === 'server_not_connected') return 'not_connected';
    if (['approval_required', 'consent_required', 'not_in_manifest', 'cancelled'].includes(code)) return 'needs_permission';
    return 'offline';
  };

  // Writes: only the newest snapshot waits, and it is retried until NotchApps has it.
  let waiting = null, writing = false;
  async function pump() {
    if (writing || !appId) return;
    writing = true;
    let failures = 0;
    while (waiting) {
      const job = waiting;
      waiting = null;
      const input = { id: appId, state: job.state };
      // A flight belongs to the click: a late retry saves the state without it.
      if (job.flight && now() - job.at < 4000) input.flight = job.flight;
      try {
        const result = await call('write_notch_app_sync', input);
        adopt(result && result.state);
        setStatus('ok');
        failures = 0;
      } catch (error) {
        if (!waiting) waiting = job;
        setStatus(describe(error));
        if (!passing(error)) break; // tried again on the next action or when the page is shown
        failures += 1;
        await sleep(error.retryAfterMs || Math.min(8000, 700 * 2 ** (failures - 1)));
      }
    }
    writing = false;
  }

  // Reads: one long call that returns as soon as the notch changes something. Paused while the page is hidden.
  async function listen() {
    let revision;
    for (;;) {
      if (document.hidden) {
        await new Promise(resolve => document.addEventListener('visibilitychange', resolve, { once: true }));
        revision = undefined;
        continue;
      }
      const started = now();
      let pause = 2000;
      try {
        const result = await call('read_notch_app_sync', revision ? { id: appId, since: revision, wait: 25 } : { id: appId });
        revision = result && result.revision;
        const remote = result && result.state;
        adopt(remote);
        // Changed here while NotchApps was unreachable (or never saved): send it.
        if (state.ts > 0 && !writing && !waiting && (!valid(remote) || remote.ts < state.ts)) waiting = { state, at: 0 };
        if (waiting) pump();
        setStatus('ok');
        if (!revision) pause = 8000; // an extension without long reads
      } catch (error) {
        revision = undefined;
        setStatus(describe(error));
        if (describe(error) === 'unavailable') return;
        // Gently: failed reads spend the same call limit the next save needs.
        pause = Math.max(error.retryAfterMs || 0, passing(error) ? 6000 : 15000);
      }
      await sleep(Math.max(0, pause - (now() - started)));
    }
  }
  if (appId) listen();
  else connection.then(mcp => { if (mcp) setStatus('ok'); });

  return {
    get state() { return state; },
    get status() { return status; },
    // Call on a user action with the complete new state. `flight` ({title, subtitle, icon, tint}) also flies a card
    // from the pointer into the notch.
    save(next, { flight } = {}) {
      state = { ...next, ts: Math.max(now(), state.ts + 1) };
      keep();
      if (channel) channel.postMessage(state);
      waiting = { state, flight, at: now() };
      pump();
      return state;
    },
    // A flight on its own, for any press: no miniapp or shared state needed. Resolves true when a card flew.
    async fly(flight) {
      const started = now();
      for (let attempt = 0; attempt < 2; attempt += 1) {
        try {
          const result = await call('fly_to_notch', flight);
          return Boolean(result && result.played);
        } catch (error) {
          if (error.code !== 'rate_limited' || (error.retryAfterMs || 0) > 3000 - (now() - started)) {
            setStatus(describe(error));
            return false;
          }
          await sleep(error.retryAfterMs || 1000);
        }
      }
      return false;
    }
  };
}

const guide = `# NotchApps from an Artifact

Paste the function below into the page's script, unchanged. Declare the connector when publishing:

capabilities: {"mcp": {"servers": [{"server": "host:NotchApps", "tools": [<only the tools the page calls>]}]}}

## 1. Flight only (any app, no miniapp needed): tool "fly_to_notch"

const notch = notchKit();
button.addEventListener('click', () => notch.fly({ title: 'Saved', subtitle: 'Note 3', icon: 'checkmark', tint: '#34C759' }));

## 2. State shared with a NotchApps miniapp: tools "read_notch_app_sync", "write_notch_app_sync"

const notch = notchKit({ appId: 'claude-my-app', initial: { running: false }, onState: draw, onStatus: showStatus });
// On a user action (flight is optional and never needs fly_to_notch):
draw(notch.save({ ...notch.state, running: true }, { flight: { title: 'Started', icon: 'timer' } }));

## Rules
- Fly only where the user asked for it, from a click handler: the card starts at the pointer and lands in the notch. The status the paired miniapp publishes (island.update) appears as the card arrives; without one the card shows there for a few seconds, or counts down to its endsAt.
- flight: title, subtitle, icon (SF Symbol name), tint (#RRGGBB), trailing (12 characters), endsAt (Unix ms countdown).
- Save only on user actions, always the complete state (at most 16 KB of JSON). The kit adds "ts"; the newest wins.
- Never save from a timer or on load. Derive time-based changes while drawing: for a countdown store the deadline
  (endsAt) and treat a passed deadline as finished, in the Artifact and in the miniapp alike.
- Do not poll or call these tools yourself. Claude allows an artifact about 30 calls a minute across all its open
  views (the installed desktop app included); the kit stays inside that.
- Status values: connecting, ok, offline, needs_permission, not_connected, unavailable (outside the Claude app).

## The miniapp side
- A timer, countdown or anything else in progress must be published with island.update so the closed notch shows it: title, endsAt (Unix ms) and duration (seconds) draw a ring with the time left, playing:false marks a pause; call island.end() when nothing runs. A page that only draws its own timer shows nothing in the closed notch.
const sync = window.notch.artifactSync;
let state = { running: false, ts: 0 };
const adopt = r => { if (r?.state && r.state.ts > state.ts) { state = r.state; draw(state); } };
sync.onChange(adopt);                              // immediate when the Artifact saves
const pull = () => sync.read().then(adopt).catch(() => {});
pull(); setInterval(pull, 2000);                   // local and unlimited
// On a user action:
state = { ...state, running: true, ts: Math.max(Date.now(), state.ts + 1) };
draw(state); sync.write(state).then(adopt);

## The function
`;

const artifactKit = () => `${guide}\n${notchKit.toString()}\n`;

module.exports = { artifactKit, notchKit };
