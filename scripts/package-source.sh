#!/bin/bash
# Export only committed, checked source; never recursively zip the working folder.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ -z "$(git status --porcelain)" ]] || { echo "Commit reviewed changes before packaging." >&2; exit 1; }
python3 scripts/check-publication.py --ref HEAD
version=$(sed -n 's/^public let version = "\(.*\)"$/\1/p' Sources/IMessageMCPCore/Config.swift)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Invalid version" >&2; exit 1; }
mkdir -p dist
name="chatgpt-imessage-mcp-$version-source"
git archive --format=tar.gz --prefix="$name/" -o "dist/$name.tar.gz" HEAD
(cd dist && shasum -a 256 "$name.tar.gz" > "$name.tar.gz.sha256")
echo "Created dist/$name.tar.gz and checksum"
