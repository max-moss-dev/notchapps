const { constants } = require('node:fs');
const { lstat, mkdir, mkdtemp, open, readdir, rename, rm, writeFile } = require('node:fs/promises');
const { join } = require('node:path');

const appIDPattern = '^claude-[a-z0-9]+(?:-[a-z0-9]+)*$';
const appID = new RegExp(appIDPattern);
const maxBytes = 2_000_000;
const filename = 'island.html';
const marker = '<!-- notchapps-name ';

function validID(id) {
  return typeof id === 'string' && id.length <= 64 && appID.test(id) && !/[\r\n]/.test(id);
}

function checkID(id) {
  if (!validID(id)) {
    throw new Error('Use an ID such as claude-task-timer, with lowercase letters, digits and single hyphens.');
  }
}

async function realDirectory(path, create) {
  if (create) await mkdir(path).catch(error => {
    if (error.code !== 'EEXIST') throw error;
  });
  try {
    if (!(await lstat(path)).isDirectory()) throw new Error('NotchApps app folders must be real directories.');
    return true;
  } catch (error) {
    if (error.code === 'ENOENT') return false;
    throw error;
  }
}

function appStore(home) {
  const library = join(home, 'Library');
  const support = join(library, 'Application Support');
  const notchApps = join(support, 'NotchApps');
  const root = join(notchApps, 'ClaudeApps');

  async function ready(create = false) {
    for (const folder of [library, support, notchApps, root]) {
      if (!(await realDirectory(folder, create))) return false;
    }
    return true;
  }

  async function readPage(id) {
    const folder = join(root, id);
    if (!(await realDirectory(folder, false))) throw new Error(`App ${id} is not installed.`);
    const entry = join(folder, filename);
    const file = await open(entry, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    try {
      const info = await file.stat();
      if (!info.isFile() || info.size > maxBytes) throw new Error(`Invalid app file for ${id}.`);
      const text = await file.readFile('utf8');
      const newline = text.indexOf('\n');
      const header = text.slice(0, newline);
      if (newline < 0 || !header.startsWith(marker) || !header.endsWith(' -->')) {
        throw new Error(`Invalid metadata for ${id}.`);
      }
      const token = header.slice(marker.length, -4);
      const name = Buffer.from(token, 'base64').toString('utf8');
      if (!name.trim() || Buffer.from(name).toString('base64') !== token) {
        throw new Error(`Invalid name for ${id}.`);
      }
      return { id, name, html: text.slice(newline + 1) };
    } finally {
      await file.close();
    }
  }

  return {
    async list() {
      if (!(await ready())) return [];
      const apps = [];
      for (const folder of await readdir(root, { withFileTypes: true })) {
        if (!folder.isDirectory() || !validID(folder.name)) continue;
        try {
          const { id, name } = await readPage(folder.name);
          apps.push({ id, name });
        } catch (error) {
          console.error(`Skipping ${folder.name}: ${error.message}`);
        }
      }
      return apps.sort((a, b) => a.id.localeCompare(b.id));
    },

    async get(id) {
      checkID(id);
      if (!(await ready())) throw new Error(`App ${id} is not installed.`);
      return readPage(id);
    },

    async save({ id, name, html, mode }) {
      checkID(id);
      if (mode !== 'create' && mode !== 'update') throw new Error('Choose create or update.');
      const title = typeof name === 'string' ? name.trim() : '';
      if (!title || [...title].length > 80 || /\p{Cc}/u.test(title)) {
        throw new Error('Use a display name with 1–80 characters and no control characters.');
      }
      if (typeof html !== 'string' || !/^\s*<!doctype\s+html\s*>/i.test(html) || !/<\/html\s*>\s*$/i.test(html)) {
        throw new Error('Provide a complete standalone HTML document with <!doctype html> and </html>.');
      }
      const page = `${marker}${Buffer.from(title).toString('base64')} -->\n${html}`;
      if (Buffer.byteLength(page) > maxBytes) throw new Error('The installed page must fit within 2 MB.');

      const folder = join(root, id);
      if (!(await ready(mode === 'create'))) throw new Error(`App ${id} is not installed.`);
      const exists = await realDirectory(folder, false);
      if (mode === 'create' && exists) throw new Error(`App ${id} already exists. Choose another ID or request an update.`);
      if (mode === 'update') await readPage(id);

      // Readers see a complete page (including its title) even if a save is interrupted.
      const staging = await mkdtemp(join(mode === 'update' ? folder : root, '.notchapps-'));
      try {
        const staged = join(staging, filename);
        await writeFile(staged, page, { mode: 0o600, flag: 'wx' });
        if (mode === 'update') await rename(staged, join(folder, filename));
        else await rename(staging, folder);
      } catch (error) {
        if (mode === 'create' && ['EEXIST', 'ENOTEMPTY'].includes(error.code)) {
          throw new Error(`App ${id} was just installed. Choose another ID or request an update.`);
        }
        throw error;
      } finally {
        await rm(staging, { recursive: true, force: true });
      }
      return { id, name: title, status: mode === 'create' ? 'installed' : 'updated' };
    }
  };
}

module.exports = { appIDPattern, appStore, checkID };
