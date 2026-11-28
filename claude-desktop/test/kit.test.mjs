// The browser kit against a fake connector with Claude's call limit, as an Artifact would run it.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import test from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';

const { notchKit, artifactKit } = createRequire(import.meta.url)('../server/kit.js');

// `shared` is what sibling views of one Artifact have in common: browser storage and the broadcast channel.
function siblings() {
  const store = new Map(), channels = new Set();
  class Channel {
    constructor(name) { this.name = name; channels.add(this); }
    postMessage(data) {
      for (const other of channels) {
        if (other !== this && other.name === this.name) other.onmessage?.({ data: structuredClone(data) });
      }
    }
  }
  return { store, Channel };
}

function browser({ fail = () => null, shared, longReads = true, inClaude = true, hidden = false } = {}) {
  const calls = [];
  let remote = null, revision = 0;
  const waiters = new Set();
  let closed = false;
  const current = () => longReads ? { state: remote, revision: `r${revision}` } : { state: remote };
  const change = next => { remote = next; revision += 1; for (const wake of waiters) wake(); };
  const mcp = {
    async callTool(server, tool, input) {
      // A closed page's calls never answer, which ends its read loop and lets the test process exit.
      if (closed) return new Promise(() => {});
      calls.push({ tool, input });
      const error = fail(tool, calls);
      if (error) throw error;
      if (tool === 'fly_to_notch') return { payload: { played: true } };
      if (tool === 'write_notch_app_sync') {
        const applied = !remote || input.state.ts > remote.ts;
        if (applied) change(input.state);
        return { payload: { ...current(), applied } };
      }
      if (input.since && input.since === current().revision) {
        await new Promise(resolve => { waiters.add(resolve); setTimeout(resolve, 300).unref(); });
      }
      return { payload: current() };
    }
  };
  const store = shared?.store ?? new Map();
  const document = Object.assign(new EventTarget(), { hidden });
  Object.assign(globalThis, {
    document,
    localStorage: { getItem: key => store.get(key) ?? null, setItem: (key, value) => store.set(key, value) },
    claude: { use: async () => inClaude ? mcp : null },
    window: {},
    BroadcastChannel: shared?.Channel
  });
  globalThis.window.claude = globalThis.claude;
  return {
    calls, change, document,
    get remote() { return remote; },
    reads: () => calls.filter(call => call.tool === 'read_notch_app_sync'),
    writes: () => calls.filter(call => call.tool === 'write_notch_app_sync'),
    close() { closed = true; }
  };
}

test('a write refused by the call limit is retried until it lands', async () => {
  let refused = 0;
  const page = browser({
    fail: tool => tool === 'write_notch_app_sync' && refused++ < 2 ? { code: 'rate_limited', retryAfterMs: 20 } : null
  });
  const notch = notchKit({ appId: 'claude-a', initial: { running: false } });
  notch.save({ ...notch.state, running: true }, { flight: { title: 'Go' } });
  await sleep(200);
  assert.equal(page.remote.running, true);
  assert.equal(page.writes().length, 3);
  assert.deepEqual(page.writes()[2].input.flight, { title: 'Go' });
  assert.equal(notch.status, 'ok');
  page.close();
});

test('quick presses while a write is failing end on the last one', async () => {
  let refused = 0;
  const page = browser({
    fail: tool => tool === 'write_notch_app_sync' && refused++ < 1 ? { code: 'server_unavailable', retryAfterMs: 50 } : null
  });
  const notch = notchKit({ appId: 'claude-b' });
  notch.save({ n: 1 });
  notch.save({ n: 2 });
  notch.save({ n: 3 });
  await sleep(200);
  assert.equal(page.remote.n, 3);
  assert.ok(page.writes().length <= 3);
  page.close();
});

test('a change in the notch reaches the page, and older state never wins', async () => {
  const page = browser();
  const seen = [];
  const notch = notchKit({ appId: 'claude-c', onState: state => seen.push(state.n) });
  await sleep(50);
  page.change({ n: 7, ts: Date.now() + 1000 });
  await sleep(2300);
  assert.deepEqual(seen, [7]);
  assert.equal(notch.state.n, 7);
  page.change({ n: 1, ts: 5 });
  await sleep(2300);
  assert.equal(notch.state.n, 7);
  page.close();
});

test('idle listening stays far below the call limit', async () => {
  const page = browser();
  notchKit({ appId: 'claude-d' });
  await sleep(4500);
  assert.ok(page.calls.length <= 4, `${page.calls.length} calls in 4.5 s`);
  page.close();
});

test('a flight needs no miniapp and reads nothing', async () => {
  const page = browser();
  const notch = notchKit();
  assert.equal(await notch.fly({ title: 'Hi' }), true);
  assert.deepEqual(page.calls.map(call => call.tool), ['fly_to_notch']);
});

test('a late retry saves the state without the flight', async () => {
  let refused = 0;
  const page = browser({
    fail: tool => tool === 'write_notch_app_sync' && refused++ < 1 ? { code: 'rate_limited', retryAfterMs: 4100 } : null
  });
  const notch = notchKit({ appId: 'claude-late' });
  notch.save({ n: 1 }, { flight: { title: 'Go' } });
  await sleep(4400);
  assert.equal(page.remote.n, 1);
  assert.equal(page.writes().at(-1).input.flight, undefined);
  page.close();
});

test('a refused permission is not retried on its own, and the next press saves', async () => {
  let allowed = false;
  const statuses = [];
  const page = browser({
    fail: tool => !allowed && tool === 'write_notch_app_sync' ? { code: 'approval_required' } : null
  });
  const notch = notchKit({ appId: 'claude-permission', onStatus: status => statuses.push(status) });
  await sleep(50);
  notch.save({ n: 1 });
  await sleep(300);
  assert.equal(page.writes().length, 1);
  assert.ok(statuses.includes('needs_permission'));
  allowed = true;
  notch.save({ n: 2 });
  await sleep(100);
  assert.equal(page.remote.n, 2);
  assert.equal(notch.status, 'ok');
  page.close();
});

test('a press made while NotchApps was unreachable is sent when it answers again', async () => {
  let down = true;
  const page = browser({ fail: () => down ? { code: 'server_not_connected' } : null });
  const notch = notchKit({ appId: 'claude-offline' });
  notch.save({ n: 5 }, { flight: { title: 'Go' } });
  await sleep(100);
  assert.equal(notch.status, 'not_connected');
  assert.equal(page.remote, null);
  down = false;
  // The page is hidden and shown again, or the next read succeeds after its pause.
  await sleep(15500);
  assert.equal(page.remote.n, 5);
  page.close();
});

test('a hidden page spends no calls until it is shown', async () => {
  const page = browser({ hidden: true });
  notchKit({ appId: 'claude-hidden' });
  await sleep(200);
  assert.equal(page.calls.length, 0);
  page.document.hidden = false;
  page.document.dispatchEvent(new Event('visibilitychange'));
  await sleep(50);
  assert.equal(page.reads().length, 1);
  assert.equal(page.reads()[0].input.since, undefined);
  page.close();
});

test('an older extension without long reads is asked slowly', async () => {
  const page = browser({ longReads: false });
  notchKit({ appId: 'claude-old' });
  await sleep(5000);
  assert.equal(page.reads().length, 1);
  page.close();
});

test('a sibling view hears a press at once and does not save it again', async () => {
  const shared = siblings();
  const first = browser({ shared });
  const panel = notchKit({ appId: 'claude-pair' });
  const second = browser({ shared });
  const seen = [];
  const installed = notchKit({ appId: 'claude-pair', onState: state => seen.push(state.n) });
  await sleep(50);
  panel.save({ n: 1 });
  assert.deepEqual(seen, [1]);
  assert.equal(installed.state.n, 1);
  await sleep(100);
  assert.equal(first.writes().length, 1);
  assert.equal(second.writes().length, 0);
  first.close();
  second.close();
});

test('the last state is there when the page opens again', async () => {
  const shared = siblings();
  const before = browser({ shared });
  notchKit({ appId: 'claude-again' }).save({ n: 9 });
  await sleep(50);
  before.close();
  const after = browser({ shared, hidden: true });
  assert.equal(notchKit({ appId: 'claude-again', initial: { n: 0 } }).state.n, 9);
  after.close();
});

test('outside the Claude app the page says so and calls nothing', async () => {
  const page = browser({ inClaude: false });
  const notch = notchKit({ appId: 'claude-browser' });
  await sleep(100);
  assert.equal(notch.status, 'unavailable');
  assert.equal(await notch.fly({ title: 'Hi' }), false);
  notch.save({ n: 1 });
  assert.equal(notch.state.n, 1);
  assert.equal(page.calls.length, 0);
});

test('a flight refused by the call limit is tried once more, other refusals are not', async () => {
  let refused = 0;
  const limited = browser({ fail: () => refused++ < 1 ? { code: 'rate_limited', retryAfterMs: 20 } : null });
  assert.equal(await notchKit().fly({ title: 'Hi' }), true);
  assert.equal(limited.calls.length, 2);
  const denied = browser({ fail: () => ({ code: 'approval_required' }) });
  assert.equal(await notchKit().fly({ title: 'Hi' }), false);
  assert.equal(denied.calls.length, 1);
});

test('the kit text is runnable as pasted', () => {
  const text = artifactKit();
  const source = text.slice(text.indexOf('## The function') + '## The function'.length);
  assert.equal(typeof new Function(`${source}; return notchKit;`)(), 'function');
});
