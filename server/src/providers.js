// One entry per service that offers OAuth. `clientId` and `clientSecret` come from the Worker's secrets
// (`<NAME>_CLIENT_ID`, `<NAME>_CLIENT_SECRET`); nothing secret lives in this file.
export const providers = {
  todoist: {
    authorize: "https://app.todoist.com/oauth/authorize",
    token: "https://api.todoist.com/oauth/access_token",
    scope: "data:read_write",
    tokenBody: "json",
    pkce: false,
  },
  linear: {
    authorize: "https://linear.app/oauth/authorize",
    token: "https://api.linear.app/oauth/token",
    scope: "read,write",
    tokenBody: "form",
    pkce: false,
  },
};

export function credentials(env, name) {
  const key = name.toUpperCase();
  const id = env[`${key}_CLIENT_ID`];
  const secret = env[`${key}_CLIENT_SECRET`];
  return id && secret ? { id, secret } : null;
}
