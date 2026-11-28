#!/usr/bin/env bash
# Builds a Developer ID-signed, notarized, stapled disk image of Latchkee
# (Decision 17, design item 54). Runs on the owner's Mac only; signing
# identities and notary credentials never go to CI (Non-Goal 9).
#
# Usage: tag the commit (git tag v0.1.0), then run scripts/release.sh.
# Output: build/Latchkee-X.Y.Z.dmg
#
# One-time setup is in README.md ("Making a release").
set -euo pipefail
cd "$(dirname "$0")/.."

NOTARY_PROFILE=latchkee-notary
PROFILE_NAME="Latchkee Developer ID"
BUILD=build

fail() { echo "release: $*" >&2; exit 1; }
step() { echo; echo "== $*"; }

# --- Preconditions ---------------------------------------------------------

[[ -z "$(git status --porcelain)" ]] || fail "the working tree has uncommitted changes."
tag=$(git describe --exact-match --tags HEAD 2>/dev/null) || fail "HEAD has no tag; tag it first, for example: git tag v0.1.0"
[[ "$tag" =~ ^v([0-9]+\.[0-9]+\.[0-9]+)$ ]] || fail "tag $tag is not vX.Y.Z."
version=${BASH_REMATCH[1]}
# Build number: the larger of the commit count and the committed
# CURRENT_PROJECT_VERSION, so a release never numbers below the Xcode builds
# that scripts/increment_build_number.sh has already counted up to.
commit_count=$(git rev-list --count HEAD)
xcconfig_build=$(sed -nE 's/^CURRENT_PROJECT_VERSION *= *([0-9]+).*/\1/p' scripts/Version.xcconfig)
[[ "$xcconfig_build" =~ ^[0-9]+$ ]] || fail "no CURRENT_PROJECT_VERSION in scripts/Version.xcconfig."
build_number=$(( commit_count > xcconfig_build ? commit_count : xcconfig_build ))

identities=$(security find-identity -v -p codesigning)
grep -q '"Developer ID Application:' <<<"$identities" ||
  fail "no Developer ID Application certificate in the keychain (see README.md)."
profile_found=false
for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
  [[ -d "$dir" ]] || continue
  for file in "$dir"/*.provisionprofile "$dir"/*.mobileprovision; do
    [[ -f "$file" ]] || continue
    name=$(security cms -D -i "$file" 2>/dev/null | plutil -extract Name raw - 2>/dev/null || true)
    [[ "$name" == "$PROFILE_NAME" ]] && profile_found=true
  done
done
$profile_found || fail "provisioning profile \"$PROFILE_NAME\" is not installed (see README.md)."
[[ -f scripts/Signing.local.xcconfig ]] ||
  fail "scripts/Signing.local.xcconfig is missing; copy the .example and set DEVELOPMENT_TEAM (see README.md)."
command -v xcodegen >/dev/null || fail "xcodegen is not installed (brew install xcodegen)."

# The committed project must match project.yml: CI builds the committed one.
step "Regenerate the Xcode project"
xcodegen generate --quiet
[[ -z "$(git status --porcelain)" ]] ||
  fail "xcodegen changed the project; commit the regenerated Latchkee.xcodeproj and tag again."

echo "Releasing Latchkee $version (build $build_number) from $tag"
rm -rf "$BUILD"
mkdir -p "$BUILD"

# --- Build, export, check the signature -------------------------------------

step "Archive"
xcodebuild archive -project Latchkee.xcodeproj -scheme Latchkee -configuration Release \
  -archivePath "$BUILD/Latchkee.xcarchive" \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build_number" \
  | tee "$BUILD/archive.log" | grep -E "^(\*\*|error:)" || true
[[ -d "$BUILD/Latchkee.xcarchive" ]] || fail "archive failed; see $BUILD/archive.log."

step "Export (Developer ID)"
xcodebuild -exportArchive -archivePath "$BUILD/Latchkee.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD/export" \
  | tee "$BUILD/export.log" | grep -E "^(\*\*|error:)" || true
app="$BUILD/export/Latchkee.app"
[[ -d "$app" ]] || fail "export failed; see $BUILD/export.log."

step "Check the app's signature"
codesign --verify --deep --strict --verbose=2 "$app"
# Captured first: with pipefail, grep -q closing the pipe early would make
# codesign's broken pipe fail the check.
entitlements=$(codesign -d --entitlements - --xml "$app" 2>/dev/null)
grep -q "keychain-access-groups" <<<"$entitlements" ||
  fail "the app is missing keychain-access-groups; Touch ID would not work (check the profile)."
details=$(codesign -d --verbose=2 "$app" 2>&1)
grep -q "flags=.*runtime" <<<"$details" || fail "Hardened Runtime is off."
grep -q "Authority=Developer ID Application" <<<"$details" || fail "the app is not signed with Developer ID."

# --- Disk image, notarization, stapling -------------------------------------

dmg="$BUILD/Latchkee-$version.dmg"
step "Build $dmg"
mkdir -p "$BUILD/dmg"
cp -R "$app" "$BUILD/dmg/"
ln -s /Applications "$BUILD/dmg/Applications"
hdiutil create -volname "Latchkee $version" -srcfolder "$BUILD/dmg" -fs HFS+ -format UDZO -ov "$dmg" >/dev/null
codesign --timestamp --sign "Developer ID Application" "$dmg"

step "Notarize (this waits for Apple, usually a few minutes)"
submission=$(xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait --output-format plist) ||
  fail "notarytool could not submit; is the \"$NOTARY_PROFILE\" profile stored? (see README.md)"
status=$(plutil -extract status raw - <<<"$submission")
id=$(plutil -extract id raw - <<<"$submission")
if [[ "$status" != "Accepted" ]]; then
  xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" || true
  fail "notarization status: $status (submission $id)."
fi

step "Staple"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"

step "Gatekeeper check"
assessment=$(spctl -a -t open --context context:primary-signature -v "$dmg" 2>&1 || true)
echo "$assessment"
grep -q "accepted" <<<"$assessment" && grep -q "source=Notarized Developer ID" <<<"$assessment" ||
  fail "Gatekeeper did not accept the disk image as notarized Developer ID."

echo
echo "Done: $dmg"
shasum -a 256 "$dmg"
