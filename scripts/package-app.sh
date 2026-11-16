#!/bin/sh
set -eu

cd "$(dirname "$0")/.."
swift build -c release "$@"
bin_dir=$(swift build -c release "$@" --show-bin-path)

mkdir -p dist
staging_dir=$(mktemp -d "$PWD/dist/.tasker-package.XXXXXX")
trap 'rm -rf "$staging_dir"' EXIT
bundle="$staging_dir/Tasker.app"
resources="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$resources"
cp scripts/Info.plist "$bundle/Contents/Info.plist"
cp "$bin_dir/Tasker" "$bin_dir/tasker-cli" "$bundle/Contents/MacOS/"
swiftc -module-cache-path "$staging_dir/module-cache" \
    Sources/TaskerApp/TaskerIcon.swift scripts/render-app-icon.swift -o "$staging_dir/render-app-icon"
"$staging_dir/render-app-icon" "$resources/Tasker.icns"
codesign --force --sign - "$bundle/Contents/MacOS/tasker-cli"
codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
rm -rf dist/Tasker.app
mv "$bundle" dist/Tasker.app
printf '%s\n' "$PWD/dist/Tasker.app"
