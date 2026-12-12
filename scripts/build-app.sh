#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

sign_identity="${SIGN_IDENTITY:--}"
sign_options=(--force --sign "$sign_identity")
if [[ "$sign_identity" != "-" ]]; then
    sign_options+=(--options runtime --timestamp)
fi

# Keep test packaging isolated from distribution artifacts when requested.
output_dir="${OUTPUT_DIR:-dist}"
build_options=(-c release --arch arm64 --arch x86_64)
if [[ -n "${SWIFT_SCRATCH_PATH:-}" ]]; then
    build_options+=(--scratch-path "$SWIFT_SCRATCH_PATH")
fi
swift build "${build_options[@]}"
binary_dir="$(swift build "${build_options[@]}" --show-bin-path)"
sparkle_artifact="${SWIFT_SCRATCH_PATH:-.build}/artifacts/sparkle/Sparkle"
app="$output_dir/MacTop.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/ThirdParty" "$app/Contents/Frameworks"
cp resources/Info.plist "$app/Contents/Info.plist"
cp resources/MacTop.icns "$app/Contents/Resources/MacTop.icns"
cp -R resources/{en,es}.lproj "$app/Contents/Resources/"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp "$binary_dir/MacTop" "$app/Contents/MacOS/MacTop"
# Remove local build paths from the Mach-O debug map before signing.
strip -S "$app/Contents/MacOS/MacTop"
SIGN_IDENTITY="$sign_identity" SIGN_TIMESTAMP=--timestamp scripts/build-helper.sh "$app/Contents/MacOS/spacectl"
cp Vendor/SpacePigeon/LICENSE Vendor/SpacePigeon/LICENSE.yabai Vendor/SpacePigeon/LICENSE.ferry "$app/Contents/Resources/ThirdParty/"
cp Vendor/Spaceballs/LICENSE "$app/Contents/Resources/ThirdParty/LICENSE.Spaceballs"
cp "$sparkle_artifact/LICENSE" "$app/Contents/Resources/ThirdParty/LICENSE.Sparkle"
# ditto preserves the versioned framework's symlinks, helpers and signatures.
framework="$app/Contents/Frameworks/Sparkle.framework"
if [[ -d "$framework" ]]; then
    rm -rf "$framework"
fi
ditto "$sparkle_artifact/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" "$framework"
for executable in MacTop spacectl; do
    for architecture in arm64 x86_64; do
        lipo "$app/Contents/MacOS/$executable" -verify_arch "$architecture"
    done
done
# Sign from the inside out; never rely on --deep to sign nested code.
sparkle_version="$framework/Versions/B"
for nested in \
    "$sparkle_version/Autoupdate" \
    "$sparkle_version/Updater.app" \
    "$sparkle_version/XPCServices/Installer.xpc"; do
    codesign "${sign_options[@]}" "$nested"
done
codesign "${sign_options[@]}" --preserve-metadata=entitlements "$sparkle_version/XPCServices/Downloader.xpc"
codesign "${sign_options[@]}" "$framework"
codesign "${sign_options[@]}" "$app/Contents/MacOS/MacTop"
codesign "${sign_options[@]}" "$app"
codesign --verify --deep --strict "$app"
version="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" resources/Info.plist)"
archive="$output_dir/MacTop-${version}-universal.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
cp "$archive" "$output_dir/MacTop-universal.zip"
printf '%s\n' "Created $app, $archive and $output_dir/MacTop-universal.zip."
if [[ "$sign_identity" = "-" ]]; then
    printf '%s\n' "Local ad hoc signing."
else
    printf '%s\n' "Signed with hardened runtime and a secure timestamp. Notarization is pending."
fi
