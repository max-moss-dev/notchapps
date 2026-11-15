import test from "node:test";
import assert from "node:assert/strict";
import { handle, sha256url, signState, readState } from "../src/worker.js";

function kv() {
  const map = new Map();
  return { put: async (k, v) => map.set(k, v), get: async (k) => map.get(k) ?? null, delete: async (k) => map.delete(k), map };
}
const env = () => ({ STATE_SECRET: "s3cret", TODOIST_CLIENT_ID: "cid", TODOIST_CLIENT_SECRET: "csec", HANDOFF: kv(), PUBLIC_ORIGIN: "https://auth.test" });
const req = (path, init) => new Request("https://auth.test" + path, init);

test("start sends the user to the service with a signed state", async () => {
  const e = env();
  const res = await handle(req("/start/todoist?challenge=abc&state=app1"), e);
  assert.equal(res.status, 302);
  const target = new URL(res.headers.get("location"));
  assert.equal(target.origin + target.pathname, "https://app.todoist.com/oauth/authorize");
  assert.equal(target.searchParams.get("client_id"), "cid");
  assert.equal(target.searchParams.get("redirect_uri"), "https://auth.test/callback/todoist");
  assert.ok(!target.toString().includes("csec"));
  const state = await readState(e, target.searchParams.get("state"));
  assert.deepEqual({ p: state.p, c: state.c, s: state.s }, { p: "todoist", c: "abc", s: "app1" });
});

test("unknown or unconfigured providers do not redirect", async () => {
  const res = await handle(req("/start/nope?challenge=a&state=b"), env());
  assert.equal(res.status, 200);
  const e = env(); delete e.TODOIST_CLIENT_SECRET;
  assert.equal((await handle(req("/start/todoist?challenge=a&state=b"), e)).status, 200);
});

test("a forged or expired state is refused", async () => {
  const e = env();
  const good = await signState(e, { p: "todoist", c: "c", s: "s", t: 1000 });
  assert.ok(await readState(e, good, 1000 + 1000));
  assert.equal(await readState(e, good, 1000 + 11 * 60 * 1000), null);
  assert.equal(await readState(e, good.slice(0, -2) + "xx"), null);
});

test("callback swaps the code, hands off once, and only to the app that started it", async () => {
  const e = env();
  const verifier = "verifier-123";
  const challenge = await sha256url(verifier);
  let sent;
  globalThis.__fetch = async (url, init) => { sent = { url, body: JSON.parse(init.body) }; return new Response(JSON.stringify({ access_token: "tok", token_type: "Bearer" })); };
  const state = await signState(e, { p: "todoist", c: challenge, s: "app1", t: Date.now() });
  const res = await handle(req(`/callback/todoist?code=thecode&state=${encodeURIComponent(state)}`), e);
  assert.equal(res.status, 302);
  assert.equal(sent.url, "https://api.todoist.com/oauth/access_token");
  assert.equal(sent.body.client_secret, "csec");
  assert.equal(sent.body.code, "thecode");
  const back = new URL(res.headers.get("location"));
  assert.equal(back.protocol, "notchapps:");
  assert.equal(back.searchParams.get("state"), "app1");
  assert.ok(!back.toString().includes("tok"));
  const handoff = back.searchParams.get("handoff");

  const wrong = await handle(req("/handoff", { method: "POST", body: JSON.stringify({ handoff, verifier: "other" }) }), e);
  assert.equal(wrong.status, 403); // and the handoff is spent
  const again = await handle(req("/handoff", { method: "POST", body: JSON.stringify({ handoff, verifier }) }), e);
  assert.equal(again.status, 404);
});

test("handoff gives the token to the right verifier exactly once", async () => {
  const e = env();
  const verifier = "v-456", challenge = await sha256url(verifier);
  globalThis.__fetch = async () => new Response(JSON.stringify({ access_token: "tok2" }));
  const state = await signState(e, { p: "todoist", c: challenge, s: "x", t: Date.now() });
  const res = await handle(req(`/callback/todoist?code=c&state=${encodeURIComponent(state)}`), e);
  const handoff = new URL(res.headers.get("location")).searchParams.get("handoff");
  const ok = await handle(req("/handoff", { method: "POST", body: JSON.stringify({ handoff, verifier }) }), e);
  assert.equal(ok.status, 200);
  assert.equal((await ok.json()).access_token, "tok2");
  assert.equal((await handle(req("/handoff", { method: "POST", body: JSON.stringify({ handoff, verifier }) }), e)).status, 404);
});

test("a refused code gives no handoff", async () => {
  const e = env();
  globalThis.__fetch = async () => new Response("{}", { status: 400 });
  const state = await signState(e, { p: "todoist", c: "c", s: "s", t: Date.now() });
  const res = await handle(req(`/callback/todoist?code=bad&state=${encodeURIComponent(state)}`), e);
  assert.equal(res.status, 200);
  assert.equal(e.HANDOFF.map.size, 0);
});

test("health lists only configured providers", async () => {
  const res = await handle(req("/health"), env());
  assert.deepEqual((await res.json()).providers, ["todoist"]);
});
