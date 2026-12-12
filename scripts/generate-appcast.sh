#!/bin/bash
# Generate locally from the final stapled ZIP; publishing is a separate step.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ $# -lt 2 || $# -gt 3 ]]; then
    printf 'Usage: %s <notarized-zip> <github-release-tag> [output-appcast.xml]\n' "$0" >&2
    exit 2
fi
archive="$1"
release_tag="$2"
output="${3:-appcast.xml}"
[[ -f "$archive" && "$archive" == *.zip ]] || { echo "Expected an existing ZIP archive." >&2; exit 1; }
[[ "$release_tag" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "Invalid GitHub release tag." >&2; exit 1; }
tools="${SPARKLE_TOOLS_DIR:-.build/artifacts/sparkle/Sparkle/bin}"
account="local.mactop.MacTop"
for tool in generate_keys generate_appcast; do
    [[ -x "$tools/$tool" ]] || { echo "Missing Sparkle tools; run swift package resolve first." >&2; exit 1; }
done

stage="$(mktemp -d "${TMPDIR:-/tmp}/mactop-appcast.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/archives" "$stage/validation"
ditto -x -k "$archive" "$stage/validation"
app="$stage/validation/MacTop.app"
[[ -d "$app" ]] || { echo "Archive must contain MacTop.app." >&2; exit 1; }
codesign --verify --deep --strict "$app"
xcrun stapler validate "$app"
plist="$app/Contents/Info.plist"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" == "local.mactop.MacTop" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print :SURequireSignedFeed' "$plist")" == "true" ]]
public_key="$(/usr/libexec/PlistBuddy -c 'Print :SUPublicEDKey' "$plist")"
[[ "$public_key" == "$("$tools/generate_keys" --account "$account" -p)" ]] || {
    echo "The archive's Sparkle public key does not match the signing account." >&2; exit 1;
}
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
filename="$(basename "$archive")"
cp "$archive" "$stage/archives/$filename"
if [[ -f "$output" ]]; then
    cp "$output" "$stage/archives/appcast.xml"
fi
download_prefix="https://github.com/CarlosCaceres86/MacTop/releases/download/$release_tag/"
"$tools/generate_appcast" --account "$account" --maximum-versions 0 --maximum-deltas 0 \
    --download-url-prefix "$download_prefix" "$stage/archives"
feed="$stage/archives/appcast.xml"
# Check the exact release URL, build, size and archive signature before replacing output.
signature="$(python3 - "$feed" "$version" "$download_prefix$filename" "$archive" <<'PY'
import os, sys, xml.etree.ElementTree as ET
feed, version, url, archive = sys.argv[1:]
sparkle = '{http://www.andymatuschak.org/xml-namespaces/sparkle}'
items = ET.parse(feed).findall('./channel/item')
matches = [item.find('enclosure') for item in items if item.findtext(sparkle + 'version') == version]
assert len(matches) == 1, 'Expected one appcast item for this build'
enclosure = matches[0]
assert enclosure is not None and enclosure.get('url') == url, 'Release download URL mismatch'
assert int(enclosure.get('length', '0')) == os.path.getsize(archive), 'Archive size mismatch'
signature = enclosure.get(sparkle + 'edSignature')
assert signature, 'Missing archive signature'
print(signature)
PY
)"
# Public-key verification avoids requesting private Keychain access a second time.
swift - "$feed" "$public_key" "$archive" "$signature" <<'SWIFT'
import Foundation
import CryptoKit

let args = CommandLine.arguments
let feed = try Data(contentsOf: URL(fileURLWithPath: args[1]))
let text = String(decoding: feed, as: UTF8.self)
let pattern = #"<!-- sparkle-signatures:\nedSignature: ([A-Za-z0-9+/=]+)\nlength: ([0-9]+)\n-->\n$"#
let regex = try NSRegularExpression(pattern: pattern)
guard let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
      let blockRange = Range(match.range, in: text),
      let signatureRange = Range(match.range(at: 1), in: text),
      let lengthRange = Range(match.range(at: 2), in: text),
      let signedLength = Int(text[lengthRange]),
      let signature = Data(base64Encoded: String(text[signatureRange])),
      let publicKeyData = Data(base64Encoded: args[2]),
      let archiveSignature = Data(base64Encoded: args[4]) else {
    fatalError("Missing or invalid appcast signature")
}
// Sparkle common_cli/Signing.swift appends this block after exactly length bytes.
precondition(text[..<blockRange.lowerBound].utf8.count == signedLength, "Signed length mismatch")
let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: publicKeyData)
precondition(publicKey.isValidSignature(signature, for: feed.prefix(signedLength)), "Invalid feed signature")
let archive = try Data(contentsOf: URL(fileURLWithPath: args[3]), options: .mappedIfSafe)
precondition(publicKey.isValidSignature(archiveSignature, for: archive), "Invalid archive signature")
SWIFT
mkdir -p "$(dirname "$output")"
cp "$feed" "$output"
printf 'Created and verified %s for %s (build %s). Nothing was published.\n' "$output" "$release_tag" "$version"
