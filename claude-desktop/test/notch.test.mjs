// The extension's socket client against misbehaving or older apps.
import assert from 'node:assert/strict';
import { mkdir, mkdtemp, rm } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { createServer } from 'node:net';
import { join } from 'node:path';
import test from 'node:test';

const { notchBridge } = createRequire(import.meta.url)('../server/notch.js');
const id = 'claude-fixture';

// A stand-in for the app: `answer` gets each message and returns the reply line (nothing: stay silent).
async function withApp(answer, run, options) {
  // A short path: a Unix socket's path is limited to about 100 bytes.
  const home = await mkdtemp('/tmp/na-');
  const folder = join(home, 'Library', 'Application Support', 'NotchApps');
  await mkdir(folder, { recursive: true });
  const messages = [];
  const sockets = new Set();
  const server = createServer(socket => {
    sockets.add(socket);
    socket.on('error', () => {});
    socket.once('data', data => {
      messages.push(JSON.parse(data));
      const reply = answer(messages.at(-1));
      if (reply !== undefined) socket.end(`${typeof reply === 'string' ? reply : JSON.stringify(reply)}\n`);
    });
  });
  await new Promise(resolve => server.listen(join(folder, 'island.sock'), resolve));
  try {
    await run(notchBridge(home, options), messages);
  } finally {
    for (const socket of sockets) socket.destroy();
    await new Promise(resolve => server.close(resolve));
    await rm(home, { recursive: true, force: true });
  }
}

const same = { ok: true, result: { state: null, revision: 'r1' } };

test('an app that is too old, refuses, talks nonsense or stays silent gives a clear error', async () => {
  const cases = [
    [{ ok: false, error: 'source must be 1–40 of a-z, 0-9 and -' }, /too old/],
    [{ ok: false, error: 'Unknown Claude miniapp or operation' }, /^Unknown Claude miniapp/],
    ['not json', /unreadable reply/],
    [{ ok: true }, /refused/],
    [undefined, /timeout/]
  ];
  for (const [reply, expected] of cases) {
    await withApp(() => reply, async notch => {
      await assert.rejects(notch.read({ id }), error => expected.test(error.message));
    }, { timeout: 200 });
  }
});

test('a bad ID or state never reaches the app', async () => {
  await withApp(() => same, async (notch, messages) => {
    await assert.rejects(notch.read({ id: '../escape' }), /lowercase/);
    await assert.rejects(notch.write({ id, state: [1] }), /JSON object/);
    await assert.rejects(notch.write({ id, state: { big: 'ї'.repeat(8200) } }), /16 KB/);
    assert.equal(messages.length, 0);
  });
});

test('only known flight fields and a text revision are passed on', async () => {
  await withApp(() => same, async (notch, messages) => {
    await notch.write({ id, state: { n: 1 }, expectedRevision: 7, flight: 'yes' });
    assert.deepEqual(messages.at(-1).params, { state: { n: 1 } });
    await notch.write({ id, state: { n: 1 }, expectedRevision: 'r1', flight: { icon: 'timer', subtitle: null, actions: [] } });
    assert.deepEqual(messages.at(-1).params, { state: { n: 1 }, expectedRevision: 'r1', flight: { icon: 'timer' } });
    await notch.fly();
    assert.deepEqual(messages.at(-1), { op: 'notch-flight', params: {} });
  });
});

test('a long read stops waiting when its caller gives up', async () => {
  await withApp(() => same, async (notch, messages) => {
    const abort = new AbortController();
    setTimeout(() => abort.abort(), 300);
    const started = Date.now();
    await notch.read({ id, since: 'r1', wait: 25 }, abort.signal);
    assert.ok(Date.now() - started < 3000);
    const asked = messages.length;
    await new Promise(resolve => setTimeout(resolve, 500));
    assert.equal(messages.length, asked);
  });
});

test('without a revision or a wait a read answers at once', async () => {
  await withApp(() => same, async (notch, messages) => {
    await notch.read({ id, wait: 25 });
    await notch.read({ id, since: 'r1' });
    await notch.read({ id, since: 'older', wait: 25 });
    assert.equal(messages.length, 3);
  });
});
