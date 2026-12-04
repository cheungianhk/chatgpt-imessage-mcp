#!/bin/sh
# Installs only an explicitly selected, verified release. Read README.md first.
set -eu

fail() { echo "error: $*" >&2; exit 1; }
[ "$(uname)" = Darwin ] || fail "iMessage MCP only runs on macOS."

# These must come from an independently trusted release record. Never infer
# the trusted signer or digest from the file we are about to execute.
version=${IMESSAGE_MCP_VERSION:-}
sha256=${IMESSAGE_MCP_SHA256:-}
team=${IMESSAGE_MCP_EXPECTED_TEAM_ID:-}
case "$version" in *[!0-9.]*|'') fail "Set IMESSAGE_MCP_VERSION to a numeric release version." ;; esac
printf '%s\n' "$version" | LC_ALL=C grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail "Set IMESSAGE_MCP_VERSION to a specific release (for example 1.1.0)."
[ "${#sha256}" -eq 64 ] || fail "Set IMESSAGE_MCP_SHA256 to a 64-character trusted digest."
printf '%s\n' "$sha256" | LC_ALL=C grep -Eq '^[a-f0-9]{64}$' || fail "Set IMESSAGE_MCP_SHA256 to the trusted release SHA-256."
[ "${#team}" -eq 10 ] || fail "Set IMESSAGE_MCP_EXPECTED_TEAM_ID to the 10-character trusted Team ID."
printf '%s\n' "$team" | LC_ALL=C grep -Eq '^[A-Z0-9]{10}$' || fail "Set IMESSAGE_MCP_EXPECTED_TEAM_ID to the trusted Apple developer Team ID."

url="https://github.com/cheungianhk/chatgpt-imessage-mcp/releases/download/v$version/iMessage-MCP.dmg"
tmp=$(mktemp -d)
mount="$tmp/mount"
stage=""
cleanup() {
    hdiutil detach "$mount" -quiet >/dev/null 2>&1 || true
    if [ -n "$stage" ]; then rm -rf "$stage"; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL "$url" -o "$tmp/iMessage-MCP.dmg"
actual=$(shasum -a 256 "$tmp/iMessage-MCP.dmg" | awk '{print $1}')
[ "$actual" = "$sha256" ] || fail "Release checksum mismatch; nothing installed."
hdiutil attach "$tmp/iMessage-MCP.dmg" -nobrowse -readonly -quiet -mountpoint "$mount"

verify_app() {
    codesign --verify --deep --strict --verbose=2 \
        -R "anchor apple generic and certificate leaf[subject.OU] = \"$team\" and identifier \"com.shivgodhia.imessage-mcp\"" "$1"
    spctl --assess --type execute --verbose=2 "$1"
    actual_version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist")
    [ "$actual_version" = "$version" ] || fail "App version does not match the selected release."
}
verify_app "$mount/iMessage MCP.app"

dest="/Applications"
[ -w "$dest" ] || { dest="$HOME/Applications"; mkdir -p "$dest"; }
app="$dest/iMessage MCP.app"
# Refuse to delete an existing install. Replacement should be deliberate.
[ ! -e "$app" ] && [ ! -L "$app" ] || fail "An installation already exists at $app. Move it aside before installing."
stage=$(mktemp -d "$dest/.imessage-mcp.XXXXXX")
ditto "$mount/iMessage MCP.app" "$stage/iMessage MCP.app"
verify_app "$stage/iMessage MCP.app"
# -n prevents overwriting an install created while verification was running.
mv -n "$stage/iMessage MCP.app" "$dest/"
[ ! -e "$stage/iMessage MCP.app" ] || fail "The destination appeared during installation. Nothing replaced."
"$app/Contents/MacOS/imessage-mcp" setup "$@"
