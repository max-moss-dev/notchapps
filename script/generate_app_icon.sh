#!/usr/bin/env bash
# Renders the Chubi icon from Assets/Chubi.svg (Chubi-small.svg for 16 and 32 px) into Assets/Chubi.iconset,
# Assets/Chubi.icns, Assets/ChubiIcon.png and the browser extension's icon. The results are committed, so a build needs
# nothing from here. Needs rsvg-convert (brew install librsvg).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ASSETS="$ROOT_DIR/Assets"
ICONSET="$ASSETS/Chubi.iconset"
command -v rsvg-convert >/dev/null || { echo "rsvg-convert not found: brew install librsvg" >&2; exit 1; }

# render <pixels> <output>
render() {
  local source="$ASSETS/Chubi.svg"
  [[ $1 -le 32 ]] && source="$ASSETS/Chubi-small.svg"
  rsvg-convert -w "$1" -h "$1" "$source" -o "$2"
}

mkdir -p "$ICONSET"
for points in 16 32 128 256 512; do
  render "$points" "$ICONSET/icon_${points}x${points}.png"
  render "$((points * 2))" "$ICONSET/icon_${points}x${points}@2x.png"
done
iconutil -c icns "$ICONSET" -o "$ASSETS/Chubi.icns"
render 1024 "$ASSETS/ChubiIcon.png"
render 128 "$ROOT_DIR/browser-extension/chromium/icon128.png"
echo "Rendered Chubi icon sizes 16–1024 px."
