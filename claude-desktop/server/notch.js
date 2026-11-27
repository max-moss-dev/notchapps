// Shared state and flights go through the running NotchApps app (its user-only Unix socket). The app is the one
// writer: it orders writes, tells the miniapp's open pages at once and plays flights.
const { createConnection } = require('node:net');
const { join } = require('node:path');
const { setTimeout: sleep } = require('node:timers/promises');
const { checkID } = require('./apps.js');

const syncLimit = 16_384;
const maxWait = 25; // seconds; well inside the time Claude gives one tool call
const pollEvery = 200;
const flightKeys = ['title', 'subtitle', 'icon', 'tint', 'trailing', 'endsAt'];

const isObject = value => Boolean(value) && typeof value === 'object' && !Array.isArray(value);
const flightOptions = value => Object.fromEntries(flightKeys.filter(key => value[key] != null).map(key => [key, value[key]]));

function notchBridge(home, { timeout = 5000 } = {}) {
  const path = join(home, 'Library', 'Application Support', 'NotchApps', 'island.sock');

  function send(message) {
    return new Promise((resolve, reject) => {
      const chunks = [];
      const socket = createConnection(path);
      const fail = reason => {
        socket.destroy();
        reject(new Error(`NotchApps is not running or did not answer (${reason}). Open NotchApps and try again.`));
      };
      socket.setTimeout(timeout, () => fail('timeout'));
      socket.on('error', error => fail(error.code ?? error.message));
      socket.on('connect', () => socket.write(`${JSON.stringify(message)}\n`));
      socket.on('data', chunk => chunks.push(chunk));
      socket.on('end', () => {
        let reply;
        try {
          reply = JSON.parse(Buffer.concat(chunks).toString('utf8'));
        } catch {
          return fail('unreadable reply');
        }
        if (reply.ok && isObject(reply.result)) return resolve(reply.result);
        if (/^(source must|unknown op)/.test(reply.error ?? '')) {
          return reject(new Error('This NotchApps version is too old for live sync. Update and reopen NotchApps.'));
        }
        reject(new Error(reply.error ?? 'NotchApps refused the request.'));
      });
    });
  }

  return {
    // With `since` and `wait`, holds the reply until the state differs from that revision: one call instead of
    // polling, which matters because Claude limits how often an artifact may call a tool.
    async read({ id, since, wait }, signal) {
      checkID(id);
      const seconds = Math.min(Math.max(Number(wait) || 0, 0), maxWait);
      const deadline = Date.now() + seconds * 1000;
      for (;;) {
        const result = await send({ op: 'notch-app', id, method: 'artifactSyncRead' });
        if (!since || result.revision !== since || Date.now() >= deadline || signal?.aborted) return result;
        await sleep(pollEvery);
      }
    },

    async write({ id, state, expectedRevision, flight }) {
      checkID(id);
      if (!isObject(state)) throw new Error('Send a JSON object.');
      if (Buffer.byteLength(JSON.stringify(state)) > syncLimit) throw new Error('Shared state must fit within 16 KB.');
      const params = { state };
      if (typeof expectedRevision === 'string') params.expectedRevision = expectedRevision;
      if (isObject(flight)) params.flight = flightOptions(flight);
      return send({ op: 'notch-app', id, method: 'artifactSyncWrite', params });
    },

    async fly(options = {}) {
      return send({ op: 'notch-flight', params: flightOptions(options) });
    }
  };
}

module.exports = { notchBridge };
