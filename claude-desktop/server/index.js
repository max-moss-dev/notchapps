const { homedir } = require('node:os');
const { Server } = require('@modelcontextprotocol/sdk/server/index.js');
const { StdioServerTransport } = require('@modelcontextprotocol/sdk/server/stdio.js');
const { CallToolRequestSchema, ListToolsRequestSchema } = require('@modelcontextprotocol/sdk/types.js');
const { appIDPattern, appStore } = require('./apps.js');
const { artifactKit } = require('./kit.js');
const { notchBridge } = require('./notch.js');
const { version } = require('../manifest.json');

const apps = appStore(homedir());
const notch = notchBridge(homedir());
const flight = {
  title: { type: 'string', description: 'Main line on the flying card.' },
  subtitle: { type: 'string' },
  icon: { type: 'string', description: 'SF Symbol name, for example timer or checkmark.' },
  tint: { type: 'string', description: 'Accent colour as #RRGGBB.' },
  trailing: { type: 'string', description: 'Up to 12 characters on the right.' },
  endsAt: { type: 'number', description: 'Unix milliseconds; the card shows the countdown.' }
};
const id = { type: 'string', maxLength: 64, pattern: appIDPattern, description: 'Stable ID, for example claude-focus.' };
const tools = [
  {
    name: 'list_notch_apps',
    description: 'List custom NotchApps miniapps. Call before choosing an ID or looking for an existing app to update.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
    annotations: { readOnlyHint: true, openWorldHint: false }
  },
  {
    name: 'get_notch_app',
    description: 'Read a previously installed NotchApps miniapp HTML by ID, so an edit can preserve its features and app-local state.',
    inputSchema: { type: 'object', properties: { id }, required: ['id'], additionalProperties: false },
    annotations: { readOnlyHint: true, openWorldHint: false }
  },
  {
    name: 'save_notch_app',
    description: 'Install a complete standalone HTML miniapp into the NotchApps launcher on this Mac. Use only after the user asks to install, create or update an app in NotchApps. Use create for a fresh ID or update for an explicitly requested edit to an existing app.',
    inputSchema: {
      type: 'object',
      properties: {
        id,
        name: { type: 'string', minLength: 1, maxLength: 80, description: 'Display name in the NotchApps launcher.' },
        html: { type: 'string', description: 'Complete UTF-8 HTML with inline CSS and JavaScript. Begin with <!doctype html> and end with </html>.' },
        mode: { type: 'string', enum: ['create', 'update'] }
      },
      required: ['id', 'name', 'html', 'mode'],
      additionalProperties: false
    },
    annotations: { readOnlyHint: false, destructiveHint: true, openWorldHint: false }
  },
  {
    name: 'read_notch_app_sync',
    description: 'Read the shared JSON state of a paired NotchApps miniapp on this Mac. Returns {state, revision}; state is null before the first write. With since (a revision) and wait (seconds, up to 25) the reply waits until the state changes.',
    inputSchema: {
      type: 'object',
      properties: { id, since: { type: 'string' }, wait: { type: 'number', minimum: 0, maximum: 25 } },
      required: ['id'],
      additionalProperties: false
    },
    annotations: { readOnlyHint: true, openWorldHint: false }
  },
  {
    name: 'write_notch_app_sync',
    description: 'Save the complete shared JSON state of a paired NotchApps miniapp, in response to a user control. A state whose numeric ts is not newer than the saved one is not applied and the saved state is returned. flight (optional) also flies a card from the pointer into the notch when the write is applied.',
    inputSchema: {
      type: 'object',
      properties: {
        id,
        state: { type: 'object' },
        expectedRevision: { type: 'string', description: 'Apply only if the saved revision is still this one.' },
        flight: { type: 'object', properties: flight, additionalProperties: false }
      },
      required: ['id', 'state'],
      additionalProperties: false
    },
    annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false }
  },
  {
    name: 'fly_to_notch',
    description: 'Play the flight animation on this Mac: a card flies from the pointer into the notch and appears there as it lands: as the status a miniapp publishes for the same press, else as a short notice (a countdown stays until endsAt). No miniapp is needed. Call on the user action that should fly.',
    inputSchema: { type: 'object', properties: flight, additionalProperties: false },
    annotations: { readOnlyHint: false, destructiveHint: false, openWorldHint: false }
  },
  {
    name: 'get_notch_artifact_kit',
    description: 'Get the tested JavaScript and rules for an Artifact that flies cards into the notch or shares live state with a NotchApps miniapp. Call before writing or changing such an Artifact.',
    inputSchema: { type: 'object', properties: {}, additionalProperties: false },
    annotations: { readOnlyHint: true, openWorldHint: false }
  }
];

const instructions = [
  'When requested, write a custom miniapp for NotchApps, including a companion for the current Claude Artifact. Use any available artifact source as context. Install only on request.',
  'List apps first. Choose a unique ID for a new app. For updates, read the existing HTML and reuse its ID and local storage keys.',
  'Write standalone HTML with inline CSS and JavaScript, no network or external files, and no simulated macOS notch. Use a transparent page with legible light text, keyboard controls, and a responsive layout around 380px wide. Keep long content scrollable within 480px.',
  'Use window.notch?.island.resize(height) with a measured height of 60–480px. Read island.view() and subscribe to island.on("view", ({ big }) => ...) for expanded mode.',
  'Use window.notch?.island.update({title, subtitle, icon, tint, endsAt, actions}) for live status. endsAt is a Unix timestamp in milliseconds. For elapsed time use startedAt. Actions use {id,title,icon}; handle them with island.on("action", ({ id }) => ...). Call island.end() when status clears. Use localStorage for app-local data.',
  'A timer, countdown or anything else in progress must be published with island.update so the closed notch shows it: title, endsAt (Unix ms) and duration (seconds) draw a ring with the time left, playing:false marks a pause; call island.end() when nothing runs. A page that only draws its own timer shows nothing in the closed notch.',
  'Call save_notch_app with the complete HTML. After success, tell the user the app name and where to open it in the NotchApps launcher.',
  'For an Artifact that should fly a card into the notch, or share live state with a miniapp, first call get_notch_artifact_kit and follow it: it holds the working code for both sides. Add flights only for the actions the user names.'
].join('\n');

const server = new Server({ name: 'notchapps', version }, { capabilities: { tools: {} }, instructions });
server.setRequestHandler(ListToolsRequestSchema, async () => ({ tools }));

const handlers = {
  list_notch_apps: () => apps.list(),
  get_notch_app: ({ id }) => apps.get(id),
  save_notch_app: args => apps.save(args),
  read_notch_app_sync: async (args, signal) => {
    await apps.get(args.id);
    return notch.read(args, signal);
  },
  write_notch_app_sync: async args => {
    await apps.get(args.id);
    return notch.write(args);
  },
  fly_to_notch: args => notch.fly(args),
  get_notch_artifact_kit: () => artifactKit()
};

server.setRequestHandler(CallToolRequestSchema, async ({ params }, { signal }) => {
  try {
    if (!Object.hasOwn(handlers, params.name)) throw new Error(`Unknown tool: ${params.name}`);
    const result = await handlers[params.name](params.arguments ?? {}, signal);
    return { content: [{ type: 'text', text: typeof result === 'string' ? result : JSON.stringify(result) }] };
  } catch (error) {
    return { isError: true, content: [{ type: 'text', text: error.message }] };
  }
});

server.connect(new StdioServerTransport()).catch(error => {
  console.error(error);
  process.exitCode = 1;
});
