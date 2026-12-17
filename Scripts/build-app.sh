#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
project_dir="$PWD"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
arch="${BUILD_ARCH:-$(uname -m)}"
case "$arch" in arm64|x86_64) ;; *) echo "Unsupported architecture: $arch" >&2; exit 1 ;; esac
build_args=(-c release --arch "$arch" -Xswiftc -gnone)
# Local development builds show the debug panel on first launch. Public
# packages built by the release workflow start with logging disabled.
if [[ "${CI:-false}" != true && "${SKYFLOE_DEVELOPMENT:-1}" == 1 ]]; then
    build_args+=(-Xswiftc -DSKYFLOE_DEVELOPMENT)
fi
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then
    build_args+=(--scratch-path "$SWIFT_SCRATCH_PATH")
elif [[ "$project_dir" == /Volumes/* ]]; then
    # Use the Mac’s cache since some external volumes lack framework symlinks.
    build_args+=(--scratch-path "$HOME/Library/Caches/SkyFloe/swift-build-$(printf %s "$project_dir" | shasum | cut -c1-10)")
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
install -m 644 Resources/Whisper-LICENSE.txt "$bundle/Contents/Resources/Whisper-LICENSE.txt"
install -m 644 Resources/mark.png "$bundle/Contents/Resources/mark.png"
plutil -lint "$bundle/Contents/Info.plist"
# TCC remembers a signed app by its designated requirement. Keep the same
# developer identity and bundle identifier across incremental builds.
identity="${CODESIGN_IDENTITY:-}"
if [[ -z "$identity" && "${CI:-false}" != true ]]; then
    available="$(security find-identity -v -p codesigning | awk '/"Apple Development:/ {print $2}')"
    pin="$dist_dir/.development-identity"
    if [[ -s "$pin" ]]; then
        identity="$(cat "$pin")"
        if ! grep -Fxq "$identity" <<<"$available"; then
            echo "Saved development identity is unavailable. Set CODESIGN_IDENTITY to select a replacement." >&2
            exit 1
        fi
    elif [[ -n "$available" ]]; then
        identity="$(head -n 1 <<<"$available")"
        printf '%s\n' "$identity" > "$pin"
    else
        echo "No Apple Development identity. Ad hoc rebuilds can reset macOS permissions." >&2
    fi
fi
# Flatten the universal framework into an architecture-specific library. This
# also works on external volumes that cannot preserve framework symlinks.
mkdir -p "$bundle/Contents/Frameworks"
library="$bundle/Contents/Frameworks/libwhisper.dylib"
lipo "$binary_dir/whisper.framework/whisper" -thin "$arch" -output "$library"
install_name_tool -id @rpath/libwhisper.dylib "$library"
install_name_tool -change @rpath/whisper.framework/Versions/Current/whisper \
    @executable_path/../Frameworks/libwhisper.dylib "$bundle/Contents/MacOS/SkyFloe"
codesign --force --sign "${identity:--}" --timestamp=none "$library"
codesign --force --sign "${identity:--}" --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
lipo "$bundle/Contents/MacOS/SkyFloe" -verify_arch "$arch"

# Keep the app path stable between local builds for macOS permission prompts.
ditto --norsrc "$bundle" "$dist_dir/SkyFloe.app"
codesign --verify --strict "$dist_dir/SkyFloe.app"
ditto -c -k --norsrc --keepParent "$bundle" "$staging/$archive"
mv -f "$staging/$archive" "$dist_dir/$archive"
(cd "$dist_dir" && shasum -a 256 "$archive" > "$archive.sha256")
printf '%s\n' "$dist_dir/SkyFloe.app" "$dist_dir/$archive" "$dist_dir/$archive.sha256"
