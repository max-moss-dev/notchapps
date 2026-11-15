# NotchApps auth server

A Cloudflare Worker that lets users "Sign in with Todoist, Linear, …" without pasting API keys. It keeps each service's client secret, swaps the code for a token, and hands the token to the app once. Tokens are not stored beyond a 120 s handoff and are never logged.

```
app ──open──▶ /start/todoist?challenge&state ──302──▶ service login
service ──302──▶ /callback/todoist?code&state ──swap code, keep 120 s──▶ 302 notchapps://oauth/todoist?handoff&state
app ──POST /handoff {handoff, verifier}──▶ token (once, only if sha256(verifier) = challenge)
```

## Setup (once)

1. Cloudflare account; `npm i -g wrangler`; `wrangler login`.
2. `cd server && wrangler kv namespace create HANDOFF`, paste the id into `wrangler.toml`.
3. `wrangler secret put STATE_SECRET` (any long random string).
4. Per service: register an OAuth app in its developer console with redirect URL `https://<your host>/callback/<service>`, then `wrangler secret put <SERVICE>_CLIENT_ID` and `<SERVICE>_CLIENT_SECRET` (e.g. `TODOIST_CLIENT_ID`).
5. `wrangler deploy`. Point a custom domain at it (the app expects `https://auth.notchapps.xyz`; change `OAuthSignIn.serverURL` or set the `AuthServerURL` default).
6. Check: `curl https://<host>/health` lists the configured services.

Local test: `wrangler dev`, then run the app with `NOTCHAPPS_AUTH_URL=http://localhost:8787` and register `http://localhost:8787/callback/<service>` with the service.

## Adding a service

Add an entry to `src/providers.js` (authorize URL, token URL, scope, JSON or form token body) and the two secrets. Then in the app, set `oauthProvider` on the integration. Services with refresh tokens use `POST /refresh/<service>`.

## Tests

`npm test` (Node 20+, no dependencies).
