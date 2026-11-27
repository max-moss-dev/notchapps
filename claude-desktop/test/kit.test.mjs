// The browser kit against a fake connector with Claude's call limit, as an Artifact would run it.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import test from 'node:test';
import { setTimeout as sleep } from 'node:timers/promises';

const { notchKit, artifactKit } = createRequire(import.meta.url)('../server/kit.js');

function browser({ fail = () => null } = {}) {
  const calls = [];
  let remote = null, revision = 0;
  const waiters = new Set();
  let closed = false;
  const current = () => ({ state: remote, revision: `r${revision}` });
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
      if (input.since === current().revision) {
        await new Promise(resolve => { waiters.add(resolve); setTimeout(resolve, 300).unref(); });
      }
      return { payload: current() };
    }
  };
  const store = new Map();
  const document = Object.assign(new EventTarget(), { hidden: false });
  Object.assign(globalThis, {
    document,
    localStorage: { getItem: key => store.get(key) ?? null, setItem: (key, value) => store.set(key, value) },
    claude: { use: async () => mcp },
    window: {},
    BroadcastChannel: undefined
  });
  globalThis.window.claude = globalThis.claude;
  return {
    calls, change, document,
    get remote() { return remote; },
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

test('the kit text is runnable as pasted', () => {
  const text = artifactKit();
  const source = text.slice(text.indexOf('## The function') + '## The function'.length);
  assert.equal(typeof new Function(`${source}; return notchKit;`)(), 'function');
});
