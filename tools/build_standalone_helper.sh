#!/bin/bash
# Local companion-only build; no input method, App Group or developer account required.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
# Resolve before compiling. Missing or invalid local identity must not silently change signers.
sign_identity="$(python3 "$root/tools/standalone_signing.py")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-$(xcode-select -p)}"
sdk="${NATURALKANA_SDK:-$DEVELOPER_DIR/SDKs/MacOSX26.5.sdk}"
use_custom_sdk=0
if [[ -d "$sdk" ]]; then
  use_custom_sdk=1
else
  sdk="$(xcrun --show-sdk-path)"
fi
scratch="$root/.build-local/standalone-build"
cache="$root/.build-local"
export CLANG_MODULE_CACHE_PATH="$cache/modules26"
export SWIFTPM_MODULECACHE_OVERRIDE="$cache/modules26"
args=(--disable-sandbox --package-path "$root/NaturalSuggestCore"
      --scratch-path "$scratch" --cache-path "$cache/cache" --config-path "$cache/config"
      --security-path "$cache/security" -c release --arch arm64)
if [[ "$use_custom_sdk" -eq 1 ]]; then
  args+=(--build-system swiftbuild --sdk "$sdk")
fi
swift build "${args[@]}" --product NaturalKanaHelper
bin="$(swift build "${args[@]}" --show-bin-path)"
app="${NATURALKANA_HELPER_OUT:-$root/.build-local/standalone}/NaturalKana Helper.app"
if [[ -e "$app" ]]; then
  echo "Output already exists: $app. Move it aside before rebuilding." >&2
  exit 1
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin/NaturalKanaHelper" "$app/Contents/MacOS/"
cp -R "$bin/NaturalSuggestCore_NaturalSuggestCore.bundle" "$app/Contents/Resources/"
cp "$root/NaturalSuggestCore/Sources/NaturalKanaHelper/Info.plist" "$app/Contents/Info.plist"
cp "$root/LICENSE" "$root/THIRD_PARTY_NOTICES.md" "$app/Contents/Resources/"
cp -R "$root/licenses" "$app/Contents/Resources/"
cp "$root/tools/nk_history.py" "$app/Contents/Resources/nk_history.py"
chmod 755 "$app/Contents/Resources/nk_history.py"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier com.inkorange.naturalkana.helper.standalone' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleShortVersionString 2.0.1' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleVersion 26' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :NaturalKanaAppGroup' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Delete :NaturalKanaInputMethodBundleID' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Add :NaturalKanaStandalone bool true' "$app/Contents/Info.plist"
swift -sdk "$sdk" -module-cache-path "$cache/modules26" "$root/tools/make_macos_helper_icon.swift" "$cache/helper-icon"
iconutil -c icns "$cache/helper-icon/NaturalKana.iconset" -o "$app/Contents/Resources/NaturalKana.icns"
/usr/libexec/PlistBuddy -c 'Add :CFBundleIconFile string NaturalKana' "$app/Contents/Info.plist"
plutil -lint "$app/Contents/Info.plist"
/usr/bin/codesign --force --timestamp=none --sign "$sign_identity" "$app"
/usr/bin/codesign --verify --strict "$app"
echo "Standalone helper: $app"
