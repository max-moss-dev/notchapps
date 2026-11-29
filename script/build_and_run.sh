#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT_DIR/script/lib/bundle.sh"

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_BINARY="$APP_BUNDLE/Contents/MacOS/$APP_NAME"

build_bundle() {
  local build_args=(--build-system native)
  resolve_sdk_args
  build_args+=(${SDK_ARGS[@]+"${SDK_ARGS[@]}"})
  swift build "${build_args[@]}"
  BUILD_BINARY="$(swift build "${build_args[@]}" --show-bin-path)/$PRODUCT_NAME"
  assemble_bundle "$APP_BUNDLE" "$BUILD_BINARY"
}

# Stops the running app, under its new or earlier name, and waits for it to go: a leaving copy shares the new one's
# data and sockets.
quit_app() {
  local name
  for name in "$APP_NAME" "$LEGACY_APP_NAME"; do
    pkill -x "$name" >/dev/null 2>&1 || continue
    for _ in {1..50}; do pgrep -x "$name" >/dev/null || break; sleep 0.1; done
  done
}

# Removes a bundle left under the earlier name: it has the same bundle ID, so macOS could open it for a notchapps:// link
# or list it beside this one.
remove_legacy_bundle() {
  local old="$1/$LEGACY_APP_NAME.app"
  [[ -d "$old" ]] || return 0
  [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$old/Contents/Info.plist" 2>/dev/null)" == "$BUNDLE_ID" ]] || return 0
  rm -rf "$old"
}

open_app() {
  quit_app
  remove_legacy_bundle "$DIST_DIR"
  /usr/bin/open -n "$APP_BUNDLE"
}

build_bundle

case "$MODE" in
  --bundle|bundle)
    echo "$APP_BUNDLE"
    ;;
  run)
    open_app
    ;;
  --install|install)
    # Puts the build in ~/Applications (no admin rights needed; Spotlight, Launchpad and the Dock see it) and starts
    # it from there. The browser extension's host is re-registered at that path on launch.
    quit_app
    remove_legacy_bundle "$DIST_DIR"
    remove_legacy_bundle "$HOME/Applications"
    mkdir -p "$HOME/Applications"
    INSTALLED="$HOME/Applications/$APP_NAME.app"
    rm -rf "$INSTALLED"
    ditto "$APP_BUNDLE" "$INSTALLED"
    /usr/bin/open -n "$INSTALLED"
    echo "$INSTALLED"
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--install|--bundle|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
