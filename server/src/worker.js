// NotchApps auth server. It exists because a client secret cannot ship inside a Mac app: the app opens
// /start in the browser, the service sends the user back to /callback, this server swaps the code for a token with
// the secret and hands the token to the app once, through a short-lived handoff the app proves it owns (PKCE).
// Tokens are never stored beyond that handoff (120 s) and never logged.
import { providers, credentials } from "./providers.js";

const HANDOFF_SECONDS = 120;
const STATE_SECONDS = 600;
const SCHEME = "notchapps";

const encoder = new TextEncoder();

export function b64url(bytes) {
  let text = "";
  for (const byte of new Uint8Array(bytes)) text += String.fromCharCode(byte);
  return btoa(text).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

async function hmac(secret, text) {
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return b64url(await crypto.subtle.sign("HMAC", key, encoder.encode(text)));
}

export async function sha256url(text) {
  return b64url(await crypto.subtle.digest("SHA-256", encoder.encode(text)));
}

function randomToken() {
  return b64url(crypto.getRandomValues(new Uint8Array(24)));
}

/** The state we send to the service: what we need back at /callback, signed so it cannot be forged. */
export async function signState(env, payload) {
  const body = b64url(encoder.encode(JSON.stringify(payload)));
  return `${body}.${await hmac(env.STATE_SECRET, body)}`;
}

export async function readState(env, state, now = Date.now()) {
  const [body, signature] = String(state || "").split(".");
  if (!body || !signature || signature !== (await hmac(env.STATE_SECRET, body))) return null;
  try {
    const padded = body.replace(/-/g, "+").replace(/_/g, "/");
    const payload = JSON.parse(atob(padded));
    return now - payload.t <= STATE_SECONDS * 1000 ? payload : null;
  } catch { return null; }
}

function json(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json", "cache-control": "no-store" } });
}

function page(message) {
  return new Response(`<!doctype html><meta charset="utf-8"><title>NotchApps</title><body style="font:16px system-ui;margin:4rem auto;max-width:28rem;text-align:center;color:#222"><p>${message}</p>`,
    { status: 200, headers: { "content-type": "text/html; charset=utf-8" } });
}

async function exchange(provider, creds, params) {
  const body = { ...params, client_id: creds.id, client_secret: creds.secret };
  const init = provider.tokenBody === "json"
    ? { method: "POST", headers: { "content-type": "application/json", accept: "application/json" }, body: JSON.stringify(body) }
    : { method: "POST", headers: { "content-type": "application/x-www-form-urlencoded", accept: "application/json" }, body: new URLSearchParams(body).toString() };
  const response = await (globalThis.__fetch || fetch)(provider.token, init);
  const data = await response.json().catch(() => ({}));
  if (!response.ok || !data.access_token) return null;
  return { access_token: data.access_token, refresh_token: data.refresh_token, expires_in: data.expires_in, token_type: data.token_type };
}

export async function handle(request, env, now = Date.now()) {
  const url = new URL(request.url);
  const parts = url.pathname.split("/").filter(Boolean);
  const [route, name] = parts;
  const origin = env.PUBLIC_ORIGIN || url.origin;

  if (request.method === "GET" && route === "start" && name) {
    const provider = providers[name];
    const creds = provider && credentials(env, name);
    const challenge = url.searchParams.get("challenge");
    const appState = url.searchParams.get("state");
    if (!provider || !creds) return page("This service is not available yet.");
    if (!challenge || !appState || challenge.length > 128 || appState.length > 128) return page("Open this link from NotchApps.");
    const state = await signState(env, { p: name, c: challenge, s: appState, t: now });
    const target = new URL(provider.authorize);
    target.searchParams.set("client_id", creds.id);
    target.searchParams.set("scope", provider.scope);
    target.searchParams.set("state", state);
    target.searchParams.set("redirect_uri", `${origin}/callback/${name}`);
    target.searchParams.set("response_type", "code");
    return Response.redirect(target.toString(), 302);
  }

  if (request.method === "GET" && route === "callback" && name) {
    const provider = providers[name];
    const creds = provider && credentials(env, name);
    const payload = await readState(env, url.searchParams.get("state"), now);
    if (!provider || !creds || !payload || payload.p !== name) return page("This sign-in link has expired. Start again from NotchApps.");
    const code = url.searchParams.get("code");
    if (!code) return page("Sign-in was cancelled. You can close this tab.");
    const token = await exchange(provider, creds, { code, redirect_uri: `${origin}/callback/${name}`, grant_type: "authorization_code" });
    if (!token) return page("The service did not accept the sign-in. Try again from NotchApps.");
    const handoff = randomToken();
    await env.HANDOFF.put(handoff, JSON.stringify({ token, challenge: payload.c }), { expirationTtl: HANDOFF_SECONDS });
    const back = `${SCHEME}://oauth/${name}?handoff=${encodeURIComponent(handoff)}&state=${encodeURIComponent(payload.s)}`;
    return new Response(null, { status: 302, headers: { location: back } });
  }

  if (request.method === "POST" && route === "handoff") {
    const body = await request.json().catch(() => ({}));
    const entry = body.handoff ? await env.HANDOFF.get(body.handoff) : null;
    if (!entry) return json({ error: "expired" }, 404);
    await env.HANDOFF.delete(body.handoff); // one use
    const { token, challenge } = JSON.parse(entry);
    if (!body.verifier || (await sha256url(body.verifier)) !== challenge) return json({ error: "mismatch" }, 403);
    return json(token);
  }

  if (request.method === "POST" && route === "refresh" && name) {
    const provider = providers[name];
    const creds = provider && credentials(env, name);
    const body = await request.json().catch(() => ({}));
    if (!provider || !creds || !body.refresh_token) return json({ error: "bad_request" }, 400);
    const token = await exchange(provider, creds, { refresh_token: body.refresh_token, grant_type: "refresh_token" });
    return token ? json(token) : json({ error: "refused" }, 401);
  }

  if (request.method === "GET" && route === "health") return json({ ok: true, providers: Object.keys(providers).filter((n) => credentials(env, n)) });
  return json({ error: "not_found" }, 404);
}

export default { fetch: (request, env) => handle(request, env) };
