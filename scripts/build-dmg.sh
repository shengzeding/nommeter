#!/bin/bash
# Build a locally signed disk image for the host architecture.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh "$@"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/image"
ditto --noextattr --noqtn build/Nommeter.app "$stage/image/Nommeter.app"
codesign --verify --deep --strict "$stage/image/Nommeter.app"
ln -s /Applications "$stage/image/Applications"
cp LICENSE "$stage/image/LICENSE.txt"
image="Nommeter-$(uname -m).dmg"
hdiutil create -volname Nommeter -srcfolder "$stage/image" -fs HFS+ -format UDZO "$stage/$image"
hdiutil verify "$stage/$image"
mv "$stage/$image" "build/$image"
(cd build && shasum -a 256 "$image" > "$image.sha256" && cat "$image.sha256")
