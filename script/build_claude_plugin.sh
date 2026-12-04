#!/usr/bin/env bash
# Packs claude-plugin/ into Chubi.plugin, the file Claude takes in its "Upload a plugin" window (a zip with
# .claude-plugin/plugin.json at its root; Claude accepts .plugin and .zip).
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
destination="${1:-$root/dist/Chubi.plugin}"
if [[ "$destination" != /* ]]; then
  destination="$PWD/$destination"
fi
staging="$(mktemp -d "${TMPDIR:-/tmp}/chubi-plugin.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT

cd "$root/claude-plugin"
zip -q -r -X "$staging/Chubi.plugin" .claude-plugin README.md scripts skills -x '*.DS_Store' '*__pycache__*' '*.pyc'
unzip -tqq "$staging/Chubi.plugin"
entries="$(unzip -Z1 "$staging/Chubi.plugin")"
grep -qx '.claude-plugin/plugin.json' <<<"$entries" \
  || { echo "Chubi.plugin has no .claude-plugin/plugin.json at its root" >&2; exit 1; }
mkdir -p "$(dirname "$destination")"
mv "$staging/Chubi.plugin" "$destination"
printf '%s\n' "$destination"
