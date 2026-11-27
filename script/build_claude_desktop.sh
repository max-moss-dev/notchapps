#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="${1:-$root/dist/NotchApps.mcpb}"
if [[ "$destination" != /* ]]; then
  destination="$PWD/$destination"
fi
staging="$(mktemp -d "${TMPDIR:-/tmp}/notchapps-mcpb.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT

source_dir="$root/claude-desktop"
mkdir "$staging/bundle"
cp -R "$source_dir/manifest.json" "$source_dir/package.json" "$source_dir/package-lock.json" \
  "$source_dir/server" "$source_dir/test" "$source_dir/examples" "$staging/bundle/"
cd "$staging/bundle"
npm ci --omit=dev --ignore-scripts --no-bin-links --no-audit --no-fund
npm test

zip -q -r -X "$staging/NotchApps.mcpb" manifest.json package.json server node_modules -x 'node_modules/.package-lock.json'
unzip -tqq "$staging/NotchApps.mcpb"
mkdir -p "$(dirname "$destination")"
mv "$staging/NotchApps.mcpb" "$destination"
printf '%s\n' "$destination"
