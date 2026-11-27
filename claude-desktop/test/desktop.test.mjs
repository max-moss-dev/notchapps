import assert from 'node:assert/strict';
import { mkdtemp, readFile, rm, symlink, writeFile } from 'node:fs/promises';
import { createServer } from 'node:net';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { Client } from '@modelcontextprotocol/sdk/client/index.js';
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js';

const manifestPath = new URL('../manifest.json', import.meta.url);
const manifest = JSON.parse(await readFile(manifestPath, 'utf8'));
const serverPath = fileURLToPath(new URL(`../${manifest.server.entry_point}`, import.meta.url));
const html = '<!doctype html><html><head><title>Fixture</title></head><body></body></html>';

async function fakeNotch(home) {
  const folder = join(home, 'Library', 'Application Support', 'NotchApps');
  let state = null, revision = 0;
  const messages = [];
  const current = () => ({ state, revision: revision ? `r${revision}` : 'empty' });
  const change = next => { state = next; revision += 1; };
  const server = createServer(socket => socket.once('data', data => {
    const message = JSON.parse(data);
    messages.push(message);
    let result = { played: true };
    if (message.method === 'artifactSyncRead') result = current();
    if (message.method === 'artifactSyncWrite') {
      change(message.params.state);
      result = { ...current(), applied: true };
    }
    socket.end(`${JSON.stringify({ ok: true, result })}\n`);
  }));
  await new Promise(resolve => server.listen(join(folder, 'island.sock'), resolve));
  return { messages, change, close: () => new Promise(resolve => server.close(resolve)) };
}

test('Claude Desktop tools install, retrieve, update and list a miniapp', async () => {
  // A short path: a Unix socket's path is limited to about 100 bytes.
  const sandbox = await mkdtemp('/tmp/na-');
  const client = new Client({ name: 'notchapps-test', version: '1.0.0' });
  const transport = new StdioClientTransport({
    command: process.execPath,
    args: [serverPath],
    env: { HOME: sandbox },
    stderr: 'pipe'
  });
  try {
    await client.connect(transport);
    assert.equal(client.getServerVersion().version, manifest.version);
    assert.match(client.getInstructions(), /window\.notch/);
    const { tools } = await client.listTools();
    assert.deepEqual(tools.map(tool => tool.name), manifest.tools.map(tool => tool.name));

    const call = (name, args = {}) => client.callTool({ name, arguments: args });
    const json = response => {
      assert.ok(!response.isError, response.content[0].text);
      return JSON.parse(response.content[0].text);
    };
    assert.deepEqual(json(await call('list_notch_apps')), []);

    const id = 'claude-fixture';
    const save = (name, mode = 'create', page = html, appID = id) =>
      call('save_notch_app', { id: appID, name, html: page, mode });
    assert.match((await save('Invalid', 'create', html, 'claude-../escape')).content[0].text, /lowercase/);
    assert.ok((await save('Missing', 'update')).isError);
    assert.equal(json(await save('Тест 🍎')).status, 'installed');
    assert.deepEqual(json(await call('list_notch_apps')), [{ id, name: 'Тест 🍎' }]);
    assert.deepEqual(json(await call('get_notch_app', { id })), { id, name: 'Тест 🍎', html });
    assert.ok((await save('Duplicate')).isError);
    assert.ok((await save('Bad update', 'update', 'not HTML')).isError);
    assert.equal(json(await save('Оновлено', 'update')).status, 'updated');

    const root = join(sandbox, 'Library', 'Application Support', 'NotchApps', 'ClaudeApps');
    const file = join(root, id, 'island.html');
    const metadata = Buffer.from('Оновлено').toString('base64');
    assert.equal(await readFile(file, 'utf8'), `<!-- notchapps-name ${metadata} -->\n${html}`);

    assert.ok((await call('read_notch_app_sync', { id: 'claude-missing' })).isError);
    assert.match((await call('read_notch_app_sync', { id })).content[0].text, /not running/);

    const app = await fakeNotch(sandbox);
    try {
      assert.deepEqual(json(await call('read_notch_app_sync', { id })), { state: null, revision: 'empty' });
      const state = { running: true, ts: 1 };
      const flight = { title: 'Focus', icon: 'timer', unknown: 'dropped' };
      assert.equal(json(await call('write_notch_app_sync', { id, state, flight })).applied, true);
      assert.deepEqual(app.messages.at(-1).params, { state, flight: { title: 'Focus', icon: 'timer' } });

      // A long read returns as soon as the state changes, not when its time is up.
      const started = Date.now();
      const waiting = call('read_notch_app_sync', { id, since: 'r1', wait: 25 });
      setTimeout(() => app.change({ running: false, ts: 2 }), 400);
      assert.deepEqual(json(await waiting), { state: { running: false, ts: 2 }, revision: 'r2' });
      assert.ok(Date.now() - started < 5000);
      // With nothing new it returns the same revision after the wait.
      assert.equal(json(await call('read_notch_app_sync', { id, since: 'r2', wait: 1 })).revision, 'r2');

      assert.deepEqual(json(await call('fly_to_notch', { title: 'Hi' })), { played: true });
      assert.deepEqual(app.messages.at(-1), { op: 'notch-flight', params: { title: 'Hi' } });
      assert.ok((await call('write_notch_app_sync', { id, state: { big: 'x'.repeat(16_384) } })).isError);
    } finally {
      await app.close();
    }
    assert.match((await call('get_notch_artifact_kit')).content[0].text, /function notchKit\(/);

    await symlink(join(root, id), join(root, 'claude-link'), 'dir');
    assert.ok((await call('get_notch_app', { id: 'claude-link' })).isError);
    assert.ok((await save('Link', 'update', html, 'claude-link')).isError);
    assert.deepEqual(json(await call('list_notch_apps')), [{ id, name: 'Оновлено' }]);

    const concurrent = await Promise.all([save('One', 'create', html, 'claude-race'), save('Two', 'create', html, 'claude-race')]);
    assert.equal(concurrent.filter(result => !result.isError).length, 1);
    assert.equal(json(await call('list_notch_apps')).length, 2);
  } finally {
    await client.close();
    await rm(sandbox, { recursive: true, force: true });
  }
});
