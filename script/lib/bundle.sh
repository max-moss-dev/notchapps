# Shared bundle assembly for build_and_run.sh and release.sh. Source it, do not run it.
# Expects ROOT_DIR to be set by the caller.

# Swift product (target and module stay "Orc" for now); the bundle and its executable are APP_NAME.
PRODUCT_NAME="Orc"
APP_NAME="Chubi"
# macOS permissions and settings are tied to it.
BUNDLE_ID="app.chubi.mac"
MIN_SYSTEM_VERSION="13.0"
# No update feed until Chubi has its own releases repo: Orc's feed would replace this app with Orc.
RELEASES_REPO="${CHUBI_RELEASES_REPO:-}"
FEED_URL="https://github.com/$RELEASES_REPO/releases/latest/download/appcast.xml"
SPARKLE_KEY_FILE="$ROOT_DIR/script/sparkle_public_key.txt"
SPARKLE_FRAMEWORK="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
SPARKLE_BIN="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin"

app_version() { tr -d '[:space:]' <"$ROOT_DIR/VERSION"; }
build_number() { git -C "$ROOT_DIR" rev-list --count HEAD; }

# Prints the real key, or nothing while the file is missing or still the placeholder.
sparkle_public_key() {
  [[ -f "$SPARKLE_KEY_FILE" ]] || return 0
  local key
  key="$(tr -d '[:space:]' <"$SPARKLE_KEY_FILE")"
  [[ -n "$key" && "$key" != "PLACEHOLDER_RUN_RELEASE_INIT_KEYS" ]] && printf '%s' "$key"
  return 0
}

# The current Command Line Tools macOS 27 SDK lacks SwiftUIMacros.
# Prefer the compatible SDK when available; allow an explicit override.
# Sets SDK_ARGS (possibly empty).
resolve_sdk_args() {
  SDK_ARGS=()
  local sdk_path="${ORC_SWIFT_SDK:-}"
  local compatible_sdk
  compatible_sdk="$(xcode-select -p)/SDKs/MacOSX26.5.sdk"
  if [[ -z "$sdk_path" && -d "$compatible_sdk" ]]; then
    sdk_path="$compatible_sdk"
  fi
  if [[ -n "$sdk_path" ]]; then
    SDK_ARGS=(--sdk "$sdk_path")
  fi
}

write_info_plist() {
  local plist="$1" sparkle_keys="" key
  key="$(sparkle_public_key)"
  if [[ -n "$key" && -n "$RELEASES_REPO" ]]; then
    sparkle_keys="  <key>SUFeedURL</key>
  <string>$FEED_URL</string>
  <key>SUPublicEDKey</key>
  <string>$key</string>"
  fi
  cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>$BUNDLE_ID</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>chubi</string>
      </array>
    </dict>
  </array>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>$APP_NAME.icns</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$(app_version)</string>
  <key>CFBundleVersion</key>
  <string>$(build_number)</string>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.productivity</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>$APP_NAME reads the title of YouTube and YouTube Music tabs in your browser to show the song in the notch.</string>
  <key>NSRemindersUsageDescription</key>
  <string>$APP_NAME shows the reminders that are due in the notch and marks them done when you press Done.</string>
  <key>NSRemindersFullAccessUsageDescription</key>
  <string>$APP_NAME shows the reminders that are due in the notch and marks them done when you press Done.</string>
  <key>NSCameraUsageDescription</key>
  <string>Mirror shows the camera in the notch while its page is open; mini apps use it only when you start them.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Screen Recorder records your voice when its microphone switch is on; mini apps use it only when you start them.</string>
  <key>NSCalendarsUsageDescription</key>
  <string>Calendar shows your events in the notch and counts down to the next one.</string>
  <key>NSCalendarsFullAccessUsageDescription</key>
  <string>Calendar shows your events in the notch and counts down to the next one.</string>
  <key>SUEnableAutomaticChecks</key>
  <true/>
  <key>SUScheduledCheckInterval</key>
  <integer>86400</integer>
$sparkle_keys
</dict>
</plist>
PLIST
}

# assemble_bundle <app_bundle> <built_binary>
# Lays out Chubi.app (Info.plist, icon, binary, Sparkle.framework) and ad-hoc signs it inside-out, with a designated
# requirement fixed to the bundle id so privacy grants survive rebuilds.
assemble_bundle() (
  local bundle="$1" binary="$2"
  local contents="$bundle/Contents"
  local fw="$contents/Frameworks/Sparkle.framework"

  [[ -d "$SPARKLE_FRAMEWORK" ]] || { echo "Sparkle.framework not found at $SPARKLE_FRAMEWORK (run swift build first)" >&2; return 1; }

  local extension_stage
  extension_stage="$(mktemp -d "${TMPDIR:-/tmp}/chubi-extension.XXXXXXXX")" || return 1
  trap 'rm -rf "$extension_stage"' EXIT
  bash "$ROOT_DIR/script/build_claude_desktop.sh" "$extension_stage/$APP_NAME.mcpb" || return 1

  bash "$ROOT_DIR/script/build_claude_plugin.sh" "$extension_stage/$APP_NAME.plugin" || return 1

  rm -rf "$bundle"
  mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks"
  cp "$ROOT_DIR/Assets/$APP_NAME.icns" "$contents/Resources/$APP_NAME.icns"
  cp "$binary" "$contents/MacOS/$APP_NAME"
  chmod +x "$contents/MacOS/$APP_NAME"
  # The browser extension's native messaging host, built by the same `swift build` next to the app's binary.
  local host="$(dirname "$binary")/ChubiMediaHost"
  if [[ -f "$host" ]]; then cp "$host" "$contents/MacOS/ChubiMediaHost"; chmod +x "$contents/MacOS/ChubiMediaHost"; fi
  # The unpacked extension, so Settings can show it for "Load unpacked".
  [[ -d "$ROOT_DIR/browser-extension/chromium" ]] && ditto "$ROOT_DIR/browser-extension/chromium" "$contents/Resources/BrowserExtension"
  # The Claude Code plugin also ships with the app for users without a source checkout.
  ditto "$ROOT_DIR/claude-plugin" "$contents/Resources/ClaudePlugin"
  cp "$extension_stage/$APP_NAME.mcpb" "$contents/Resources/$APP_NAME.mcpb"
  # The same plugin as one file, to drag from the notch into Claude's "Upload a plugin" window.
  cp "$extension_stage/$APP_NAME.plugin" "$contents/Resources/$APP_NAME.plugin"
  # The apps Chubi ships (island pages), read only inside the bundle.
  rm -rf "$contents/Resources/Apps"
  [[ -d "$ROOT_DIR/Apps" ]] && ditto "$ROOT_DIR/Apps" "$contents/Resources/Apps"
  write_info_plist "$contents/Info.plist"

  # ditto keeps the framework's symlinks. Orc is not sandboxed, so Sparkle's XPC services
  # are not needed (https://sparkle-project.org/documentation/sandboxing/); headers are build-time only.
  ditto "$SPARKLE_FRAMEWORK" "$fw"
  rm -rf "$fw/Versions/B/XPCServices" "$fw/XPCServices" \
         "$fw/Versions/B/Headers" "$fw/Headers" \
         "$fw/Versions/B/PrivateHeaders" "$fw/PrivateHeaders" \
         "$fw/Versions/B/Modules" "$fw/Modules"

  # Ad-hoc signing unless SIGN_IDENTITY names a Developer ID; then the hardened runtime and a secure timestamp
  # are on, which notarization requires. Innermost first.
  local target out identity="${SIGN_IDENTITY:--}" flags=()
  [[ "$identity" != "-" ]] && flags=(--options runtime --timestamp)
  local targets=("$fw/Versions/B/Autoupdate" "$fw/Versions/B/Updater.app" "$fw")
  [[ -f "$contents/MacOS/ChubiMediaHost" ]] && targets+=("$contents/MacOS/ChubiMediaHost")
  targets+=("$bundle")
  local own
  for target in "${targets[@]}"; do
    own=()
    # Under the hardened runtime the app itself must be entitled to the camera, the microphone and the calendars.
    [[ "$identity" != "-" && "$target" == "$bundle" ]] && own=(--entitlements "$ROOT_DIR/script/Chubi.entitlements")
    # An ad-hoc signature's default designated requirement is the build's own hash, so every rebuild looks like a new
    # app to TCC: the Screen Recording (and camera, microphone…) switch stays on in System Settings but no longer
    # applies. Pinning the requirement to the bundle id keeps one grant valid across rebuilds.
    [[ "$identity" == "-" && "$target" == "$bundle" ]] && own=("-r=designated => identifier \"$BUNDLE_ID\"")
    out="$(codesign --force --sign "$identity" ${flags[@]+"${flags[@]}"} ${own[@]+"${own[@]}"} "$target" 2>&1)" || { echo "$out" >&2; return 1; }
  done
)
