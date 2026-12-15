#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
project_dir="$PWD"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
arch="${BUILD_ARCH:-$(uname -m)}"
case "$arch" in arm64|x86_64) ;; *) echo "Unsupported architecture: $arch" >&2; exit 1 ;; esac
build_args=(-c release --arch "$arch" -Xswiftc -gnone)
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
staging="$(mktemp -d "${TMPDIR:-/tmp}/skyfloe-build.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT

bundle="$staging/SkyFloe.app"
archive="SkyFloe-${version}-macOS-${arch}.zip"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
install -m 755 "$binary_dir/SkyFloe" "$bundle/Contents/MacOS/SkyFloe"
install -m 644 Resources/Info.plist "$bundle/Contents/Info.plist"
install -m 644 Resources/SkyFloe.icns "$bundle/Contents/Resources/SkyFloe.icns"
install -m 644 Resources/mark.png "$bundle/Contents/Resources/mark.png"
plutil -lint "$bundle/Contents/Info.plist"
codesign --force --sign "${CODESIGN_IDENTITY:--}" --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
lipo -verify_arch "$arch" "$bundle/Contents/MacOS/SkyFloe"

# Keep the app path stable between local builds for macOS permission prompts.
ditto --norsrc "$bundle" "$dist_dir/SkyFloe.app"
codesign --verify --strict "$dist_dir/SkyFloe.app"
ditto -c -k --norsrc --keepParent "$bundle" "$staging/$archive"
mv -f "$staging/$archive" "$dist_dir/$archive"
(cd "$dist_dir" && shasum -a 256 "$archive" > "$archive.sha256")
printf '%s\n' "$dist_dir/SkyFloe.app" "$dist_dir/$archive" "$dist_dir/$archive.sha256"
