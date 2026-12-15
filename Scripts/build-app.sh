#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
project_dir="$PWD"
build_args=(-c release -Xswiftc -gnone)
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then
    build_args+=(--scratch-path "$SWIFT_SCRATCH_PATH")
fi
if [[ "${SWIFT_DISABLE_MANIFEST_SANDBOX:-0}" == 1 ]]; then
    build_args+=(--disable-sandbox --build-system native)
fi

swift build "${build_args[@]}"
binary_dir="$(swift build "${build_args[@]}" --show-bin-path)"
dist_dir="$project_dir/dist"
mkdir -p "$dist_dir"
staging="$(mktemp -d "${TMPDIR:-/tmp}/open-skydive-build.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT

bundle="$staging/Open Skydive.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$binary_dir/OpenSkydive" "$bundle/Contents/MacOS/OpenSkydive"
install -m 644 Resources/Info.plist "$bundle/Contents/Info.plist"
install -m 644 Resources/Skydive.icns "$bundle/Contents/Resources/Skydive.icns"
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign "${CODESIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --strict "$bundle"

# Copy over the existing bundle to keep its path and bundle ID stable for macOS permissions.
ditto --norsrc "$bundle" "$dist_dir/Open Skydive.app"
codesign --verify --strict "$dist_dir/Open Skydive.app"
ditto -c -k --norsrc --keepParent "$bundle" "$staging/Open-Skydive-macOS.zip"
mv -f "$staging/Open-Skydive-macOS.zip" "$dist_dir/Open-Skydive-macOS.zip"
printf '%s\n' "$dist_dir/Open Skydive.app" "$dist_dir/Open-Skydive-macOS.zip"
