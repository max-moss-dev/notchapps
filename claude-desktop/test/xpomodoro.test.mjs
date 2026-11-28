// The example Artifact and miniapp, run side by side against one shared state, as NotchApps keeps it.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import test from 'node:test';
import vm from 'node:vm';
import { setTimeout as sleep } from 'node:timers/promises';

const page = name => readFile(new URL(`../examples/xpomodoro/${name}.html`, import.meta.url), 'utf8');
const scripts = html => [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map(match => match[1]).join('\n');

function notchApp() {
  let state = null, revision = 0;
  const flights = [], listeners = new Set(), timers = [];
  const current = () => ({ state: state && { ...state }, revision: `r${revision}` });
  const write = (next, flight) => {
    const applied = !state || next.ts > state.ts;
    if (applied) {
      state = { ...next };
      revision += 1;
      if (flight) flights.push(flight);
      for (const listener of listeners) listener(current());
    }
    return { ...current(), applied };
  };
  return { current, write, flights, listeners, timers, get state() { return state; } };
}

function open(html, app, kind) {
  const elements = new Map();
  const element = () => ({ textContent: '', className: '', style: {}, dataset: {}, children: [], appendChild() {} });
  const get = id => elements.get(id) ?? elements.set(id, element()).get(id);
  const document = { hidden: false, title: '', getElementById: get, createElement: element, addEventListener() {} };
  const window = {};
  if (kind === 'artifact') {
    const mcp = {
      async callTool(server, tool, input) {
        if (tool === 'write_notch_app_sync') return { payload: app.write(input.state, input.flight) };
        if (input.since === app.current().revision) await sleep(100);
        return { payload: app.current() };
      }
    };
    window.claude = { use: async () => mcp };
  } else {
    window.notch = {
      artifactSync: {
        read: async () => app.current(),
        write: async state => app.write(state),
        onChange: callback => app.listeners.add(callback)
      }
    };
  }
  const context = vm.createContext({
    window, document, claude: window.claude,
    localStorage: { getItem: () => null, setItem() {} },
    setTimeout: (fn, ms) => app.timers.push(setTimeout(fn, ms)),
    setInterval: (fn, ms) => app.timers.push(setInterval(fn, ms))
  });
  vm.runInContext(scripts(html), context);
  return { get, press: id => get(id).onclick() };
}

test('the example Artifact carries the current kit', async () => {
  const { notchKit } = createRequire(import.meta.url)('../server/kit.js');
  assert.ok((await page('artifact')).includes(notchKit.toString()), 'run: node examples/sync-kit.js');
});

test('start and pause stay in step both ways, and only start and resume fly', async () => {
  const app = notchApp();
  const artifact = open(await page('artifact'), app, 'artifact');
  const miniapp = open(await page('miniapp'), app, 'miniapp');
  try {
    await sleep(100);
    artifact.press('go');
    await sleep(100);
    assert.equal(app.state.running, true);
    assert.equal(miniapp.get('go').textContent, 'Пауза');
    assert.equal(app.flights.length, 1);

    miniapp.press('go');
    await sleep(2600);
    assert.equal(app.state.running, false);
    assert.equal(artifact.get('go').textContent, 'Продовжити');
    assert.equal(app.flights.length, 1);

    artifact.press('go');
    await sleep(300);
    assert.equal(app.state.running, true);
    assert.equal(miniapp.get('go').textContent, 'Пауза');
    assert.equal(app.flights.length, 2);

    artifact.press('reset');
    await sleep(300);
    assert.equal(miniapp.get('go').textContent, 'Старт');
    assert.equal(app.flights.length, 2);
  } finally {
    app.timers.forEach(clearTimeout);
  }
});

test('a finished timer is shown by both sides without either saving it', async () => {
  const app = notchApp();
  app.write({ v: 1, mode: 'focus', running: true, endsAt: Date.now() - 1000, remaining: 1000, done: 0, ts: 10 });
  const artifact = open(await page('artifact'), app, 'artifact');
  const miniapp = open(await page('miniapp'), app, 'miniapp');
  try {
    await sleep(600);
    for (const view of [artifact, miniapp]) assert.equal(view.get('go').textContent, 'Старт');
    assert.equal(miniapp.get('t').textContent, '05:00');
    assert.equal(artifact.get('time').textContent, '05:00');
    assert.equal(app.state.ts, 10);
  } finally {
    app.timers.forEach(clearTimeout);
  }
});
