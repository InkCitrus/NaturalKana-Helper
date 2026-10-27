#!/bin/zsh
# Opens a guided permission repair entry; never resets or grants TCC access.
set -eu

guide_usage() {
  cat <<'USAGE'
Usage: open_standalone_permissions.command [--app APP_PATH] [--dry-run] [--help]

Locate NaturalKana Helper and show the steps for repairing permission after an update.
Without --dry-run, reveal the app in Finder and open the macOS privacy settings.
No app is launched, re-signed, or granted permission by this guide.
USAGE
}

guide_app=''
guide_dry_run=0
while (( $# > 0 )); do
  case "$1" in
    --help|-h) guide_usage; exit 0 ;;
    --dry-run) guide_dry_run=1; shift ;;
    --app)
      if (( $# < 2 )) || [[ -z "$2" ]]; then
        print -u2 -- 'Error: --app requires an application path.'
        exit 2
      fi
      guide_app="$2"
      shift 2
      ;;
    *) print -u2 -- "Error: unknown argument: $1"; guide_usage >&2; exit 2 ;;
  esac
done

if [[ -z "$guide_app" ]]; then
  guide_candidates=()
  for guide_candidate in "$HOME/Applications/NaturalKana Helper.app" '/Applications/NaturalKana Helper.app'; do
    if [[ -d "$guide_candidate" ]]; then guide_candidates+=("$guide_candidate"); fi
  done
  if (( ${#guide_candidates[@]} != 1 )); then
    print -u2 -- 'Error: expected one installed NaturalKana Helper; use --app to choose its exact path.'
    exit 1
  fi
  guide_app="${guide_candidates[1]}"
fi
if [[ "$guide_app" != /* ]]; then guide_app="$PWD/$guide_app"; fi
guide_info="$guide_app/Contents/Info.plist"
if [[ ! -d "$guide_app" || ! -f "$guide_info" ]]; then
  print -u2 -- 'Error: application or Contents/Info.plist not found.'
  exit 1
fi
if ! guide_bundle_id=$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$guide_info" 2>/dev/null); then
  print -u2 -- 'Error: cannot read the application bundle identifier.'
  exit 1
fi
if [[ "$guide_bundle_id" != 'com.inkorange.naturalkana.helper.standalone' ]]; then
  print -u2 -- 'Error: this is not the standalone NaturalKana Helper application.'
  exit 1
fi
guide_version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$guide_info" 2>/dev/null) || guide_version='unknown'
guide_settings_url='x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility'

print -- 'NaturalKana Helper — permission repair guide / 权限修复指引'
print -- "App / 应用：$guide_app"
print -- "Version / 版本：$guide_version"
print -- ''
print -- '1. Quit NaturalKana Helper / 先退出小助手。'
print -- '2. Privacy & Security → Device Control and Data Access (older macOS: Accessibility).'
print -- '   如果没有定位到具体分类，请在“隐私与安全性”中手动选择该项。'
print -- '3. Remove only the old NaturalKana Helper entry, then add the app shown above and enable it.'
print -- '   仅移除旧的 NaturalKana Helper 记录，再添加上方路径的应用并开启。'
print -- '4. Complete Touch ID/password yourself if asked; restart the helper and press Control + Option + J.'
print -- '   如需验证请自行确认，随后重新打开小助手并测试快捷键。'
print -- ''
print -- 'This guide locates the app; it does not check or grant the helper’s permission.'
print -- '本指引仅定位应用，不代表已经检查或授予小助手权限。'

if (( guide_dry_run )); then
  print -- 'DRY RUN: reveal application in Finder and open privacy settings; no UI was opened.'
else
  /usr/bin/open -R "$guide_app"
  if ! /usr/bin/open "$guide_settings_url"; then
    /usr/bin/open -b com.apple.systempreferences
  fi
fi
