#!/bin/bash
# Build this source for the current Mac, without SwiftPM or release publishing.
# IMESSAGE_MCP_SDK may select a toolchain-compatible SDK explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
SDK="${IMESSAGE_MCP_SDK:-$(xcrun --show-sdk-path)}"
ARCH=$(uname -m)
OUT=build/local
APP="$OUT/iMessage MCP.app"
mkdir -p "$OUT" "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -sdk "$SDK" -target "$ARCH-apple-macosx12.0" -O \
  -emit-library -static -emit-module -module-name IMessageMCPCore \
  Sources/IMessageMCPCore/*.swift \
  -emit-module-path "$OUT/IMessageMCPCore.swiftmodule" -o "$OUT/libIMessageMCPCore.a"
swiftc -sdk "$SDK" -target "$ARCH-apple-macosx12.0" -O -I "$OUT" -L "$OUT" \
  -lIMessageMCPCore -lsqlite3 Sources/imessage-mcp/main.swift \
  -o "$APP/Contents/MacOS/imessage-mcp"
VERSION=$(sed -n 's/^public let version = "\(.*\)"$/\1/p' Sources/IMessageMCPCore/Config.swift)
sed "s/__VERSION__/$VERSION/g" app/Info.plist > "$APP/Contents/Info.plist"
cp app/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
python3 - "$APP" "$SDK" <<'PY'
import hashlib, json, pathlib, subprocess, sys
app = pathlib.Path(sys.argv[1])
paths = sorted(pathlib.Path('Sources').rglob('*.swift'))
paths += [pathlib.Path('Package.swift'), pathlib.Path('app/entitlements.plist'), pathlib.Path('scripts/build-local.sh')]
provenance = {
    'description': 'Local security-patched build with Dot tunnel support',
    'source_commit': subprocess.run(['git', 'rev-parse', '--verify', 'HEAD'], text=True, capture_output=True).stdout.strip() or None,
    'sdk': sys.argv[2],
    'sources_sha256': {str(p): hashlib.sha256(p.read_bytes()).hexdigest() for p in paths},
}
(app / 'Contents/Resources/BuildProvenance.json').write_text(json.dumps(provenance, indent=2)+'\n')
PY
codesign --force --options runtime --entitlements app/entitlements.plist --sign - "$APP"
codesign --verify --deep --strict "$APP"
"$APP/Contents/MacOS/imessage-mcp" version
echo "Built $APP"
