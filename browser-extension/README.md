# NotchApps browser extension

Shows what plays in the browser (YouTube Music, YouTube, and any site that publishes a Media Session) in the notch, with
Play/Pause, Next and Previous buttons. One Manifest V3 extension for Chrome, Dia, Arc, Brave, Edge and Vivaldi.

## How it fits together

- `chromium/page.js` runs in the page's own world: reads `navigator.mediaSession` (title, artist, artwork, actions)
  and the playing `<video>`/`<audio>`; wraps `setActionHandler` so the notch can call the site's own next/previous.
- `chromium/content.js` relays between the page and the service worker.
- `chromium/background.js` keeps a native messaging connection to `app.notchapps.media` and sends each tab's state
  with its window bounds (so the card flies from that window).
- `NotchAppsMediaHost` (Swift target, in the app bundle's `Contents/MacOS`) is the native host: stdio from the
  browser, one JSON line per message to `~/Library/Application Support/NotchApps/media.sock`.
- `BrowserMediaBridge` (app) owns the socket and writes the host manifest into each Chromium browser's
  `NativeMessagingHosts` folder on start. `BrowserMusicIntegration` shows the media and handles the buttons; without
  the extension it falls back to reading YouTube tabs through AppleScript.

The extension ID is fixed by `key` in `manifest.json`: `ojpimpmdakbmpmigoffeppldcmnmoadi`. The host only accepts that
origin. The private key is not kept; the Web Store gives its own ID (see the board's open questions).

## Install (development)

1. Run NotchApps once (it registers the host), switch on Settings → Integrations → Music and video in the browser.
2. Open `chrome://extensions` (`dia://extensions`, `arc://extensions`, …), turn on Developer mode, Load unpacked,
   pick `browser-extension/chromium` (or Settings → Show extension folder).
3. Reload the tabs that were already open.

`chromium/artifact.js` (claude.ai only) lets a Claude artifact start a timer in the notch; see docs/integrations.md, Claude artifacts. After updating the extension, reload it and the claude.ai tabs.

Safari needs a separate Safari Web Extension inside the app (Xcode); not built yet.
