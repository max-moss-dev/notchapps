# Browser Artifact timer

This is the existing Claude Artifact timer integration. A browser Artifact uses it to start or stop a timer card in NotchApps. An installed companion app has its own runtime and storage.

With the NotchApps Chromium extension enabled on claude.ai, the Artifact frame sends these messages to its top frame.

```js
top.postMessage({ __notchappsArtifact: 'hello' }, '*')
top.postMessage({ __notchappsArtifact: 'start', id: taskId, title: taskTitle }, '*')
top.postMessage({ __notchappsArtifact: 'stop' }, '*')
```

If supplied by the start button, `rect: { x, y, w, h }` is its viewport-relative bounding box and `inner: { w, h }` gives the artifact viewport size. They let the native card animate from the button.

The extension replies with `{ __notchapps: 'artifactState', ready: true, running: taskIdOrNull }`. Accept replies from the parent or top frame. This is one timer per browser tab, with state replies after a start or a stop in either the browser or NotchApps. Keep the Artifact's timer logic on the page and avoid echoing incoming changes back to the extension.

In a browser or app without the extension, user-clicked `notchapps://timer/start?title=…` and `notchapps://timer/stop` links work with the Claude artifact timer integration enabled. URL links are one-way.
