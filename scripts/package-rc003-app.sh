#!/bin/zsh
set -euo pipefail

repo="${0:A:h:h}"
project="$repo"
name='回声盒'
version='1.0.0'
build_number=45
stage="${1:-$project/builds/$version-build$build_number}"
stage="${stage:a}"
scratch="$project/work/current-swiftpm/build"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export CLANG_MODULE_CACHE_PATH="$project/work/current-swiftpm/module-cache"
export SWIFT_MODULECACHE_PATH="$CLANG_MODULE_CACHE_PATH"

cd "$repo"
# Pin the local certificate. Never silently fall back to ad hoc signing.
[[ -f config/rc003-signing.sha1 ]] || { print -u2 "Missing config/rc003-signing.sha1. See DOCUMENTATION.md."; exit 1; }
identity="$(<config/rc003-signing.sha1)"
[[ "$identity" =~ '^[0-9A-F]{40}$' ]] || { print -u2 "Invalid RC003 signing certificate fingerprint"; exit 1; }
if ! /usr/bin/security find-identity -p codesigning "$HOME/Library/Keychains/login.keychain-db" |
  awk -v expected="$identity" '$2 == expected && /"EchoBox RC003 Local Signing"/ { ok=1 } END {exit !ok}'; then
  print -u2 "EchoBox RC003 Local Signing is unavailable or does not match the pinned identity"
  exit 1
fi
requirement="identifier \"local.xiaomi.bluetoothremote\" and certificate leaf = H\"$identity\""
mkdir -p "$stage" "$CLANG_MODULE_CACHE_PATH"
archive="$stage/$name-$version.zip"
if [[ -e "$archive" ]]; then
  print -u2 "Build already exists at $archive"
  exit 1
fi

temp="$(mktemp -d "${TMPDIR:-/private/tmp}/echobox.XXXXXXXX")"
trap 'rm -rf -- "$temp"' EXIT

build=(xcrun swift build --disable-keychain --configuration release
  --scratch-path "$scratch"
  --cache-path "$project/work/current-swiftpm/cache"
  --config-path "$project/work/current-swiftpm/config"
  --security-path "$project/work/current-swiftpm/security")
"${build[@]}" --product RemoteMic -j 4
"${build[@]}" --product SayAllMCP -j 4
bin="$("${build[@]}" --show-bin-path)"

# File Provider can attach FinderInfo to app bundles in Documents.
# Sign in the system temporary directory, then move the complete bundle.
app="$temp/$name.app"
resources="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$resources" "$app/Contents/Helpers"
cp -X "$bin/RemoteMic" "$app/Contents/MacOS/"
cp -X "$bin/SayAllMCP" "$app/Contents/Helpers/"
ditto --norsrc --noextattr --noacl "$repo/Resources/Fonts" "$resources/Fonts"
for item in "$repo"/Resources/XiaomiStatusItem/*.png; do
  cp -X "$item" "$resources/"
done
cp -X "$repo/LICENSE.md" "$repo/THIRD_PARTY_NOTICES.md" "$resources"
python3 "$repo/scripts/prepare-echobox-resources.py" "$repo/Resources" "$app/Contents" "$version" "$build_number"
icon="$repo/Resources/XiaomiRemote.icon"
if [[ -d "$icon" ]]; then
  xcrun actool "$icon" --compile "$resources" --platform macosx \
    --minimum-deployment-target 14.0 --app-icon XiaomiRemote \
    --output-partial-info-plist "$temp/icon-info.plist" --output-format human-readable-text
  python3 - "$app/Contents/Info.plist" "$temp/icon-info.plist" <<'PY'
import plistlib
import sys

app_path, icon_path = sys.argv[1:]
with open(app_path, "rb") as file:
    app = plistlib.load(file)
with open(icon_path, "rb") as file:
    icon = plistlib.load(file)
app.update(icon)
with open(app_path, "wb") as file:
    plistlib.dump(app, file)
PY
else
  print -u2 "EchoBox icon source missing"
  exit 1
fi
# The staging folder can inherit Finder metadata from the project. It is not app content.
xattr -dr com.apple.FinderInfo "$app" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$app" 2>/dev/null || true
if ! /usr/bin/codesign --verbose=3 --force --deep --timestamp=none --sign "$identity" "$app"; then
  xattr -r "$app" | head -60 || true
  exit 1
fi
/usr/bin/codesign --verify --deep --strict -R="$requirement" "$app"
/usr/bin/plutil -lint "$app/Contents/Info.plist"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "$temp/app.zip"
mkdir "$temp/archive-check"
ditto -x -k --norsrc --noextattr --noacl "$temp/app.zip" "$temp/archive-check"
/usr/bin/codesign --verify --deep --strict -R="$requirement" "$temp/archive-check/$name.app"
mv "$temp/app.zip" "$archive"
print -r -- "$archive"
