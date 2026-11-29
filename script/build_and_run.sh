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

# Stops the running app and waits for it to go: a leaving copy shares the new one's data and sockets.
quit_app() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || return 0
  for _ in {1..50}; do pgrep -x "$APP_NAME" >/dev/null || break; sleep 0.1; done
}

open_app() {
  quit_app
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
