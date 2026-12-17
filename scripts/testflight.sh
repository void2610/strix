#!/usr/bin/env bash
set -euo pipefail

fail() { echo "::error::$*" >&2; exit 1; }
require_env() {
  local name
  for name in "$@"; do
    [[ -n "${!name:-}" ]] || fail "Set $name before requesting a TestFlight upload."
  done
}
mode="${1:-}"
: "${RUNNER_TEMP:?Set RUNNER_TEMP}"
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
umask 077

if [[ "$mode" == upload ]]; then
  require_env ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8_BASE64 IPA_PATH
  [[ "$ASC_KEY_ID" =~ ^[A-Z0-9]{10}$ &&
     "$ASC_ISSUER_ID" =~ ^[a-fA-F0-9-]{36}$ ]] || fail "Invalid App Store Connect key metadata."
  [[ "$IPA_PATH" == "$RUNNER_TEMP"/strix-testflight.*/export/Strix.ipa && -f "$IPA_PATH" ]] || fail "No exported Strix IPA."
  keys="$(mktemp -d "$RUNNER_TEMP/strix-asc.XXXXXX")"
  trap 'rm -rf "$keys"' EXIT
  key_path="$keys/AuthKey_$ASC_KEY_ID.p8"
  printf '%s' "$ASC_KEY_P8_BASE64" | /usr/bin/base64 -D > "$key_path"
  unset ASC_KEY_P8_BASE64
  /usr/bin/openssl pkey -in "$key_path" -noout >/dev/null
  xcrun altool --upload-app -f "$IPA_PATH" --type ios \
    --api-key "$ASC_KEY_ID" --api-issuer "$ASC_ISSUER_ID" --p8-file-path "$key_path"
  echo "Upload accepted for processing. This does not mean the build is installable yet."
  exit 0
fi

case "$mode" in
  validate) : "${BUILD_NUMBER:?Set BUILD_NUMBER}" ;;
  sign)
    require_env APPLE_TEAM_ID IOS_DISTRIBUTION_P12_BASE64 IOS_DISTRIBUTION_P12_PASSWORD \
      IOS_APP_PROFILE_BASE64 IOS_WIDGET_PROFILE_BASE64 GITHUB_OUTPUT
    BUILD_NUMBER="$(python3 scripts/testflight-build-number.py)"
    ;;
  *) fail "Usage: $0 validate|sign|upload" ;;
esac
[[ "$BUILD_NUMBER" =~ ^[1-9][0-9]*(\.[1-9][0-9]*)?$ ]] || fail "Invalid TestFlight build number"

scratch="$(mktemp -d "$RUNNER_TEMP/strix-testflight.XXXXXX")"
archive_path="$scratch/Strix.xcarchive"
keychain=""
profile_paths=()
cleanup() {
  local path
  for path in ${profile_paths[@]+"${profile_paths[@]}"}; do rm -f "$path"; done
  if [[ -n "$keychain" ]]; then /usr/bin/security delete-keychain "$keychain" >/dev/null 2>&1 || true; fi
  rm -f "$scratch"/distribution.p12 "$scratch"/*.mobileprovision "$scratch"/*.plist
}
trap cleanup EXIT
signing=(CODE_SIGNING_ALLOWED=NO)
app_bundle=void2610.Strix
widget_bundle=void2610.Strix.StrixWidgetExtension
if [[ "$mode" == sign ]]; then
  printf '%s' "$IOS_DISTRIBUTION_P12_BASE64" | /usr/bin/base64 -D > "$scratch/distribution.p12"
  printf '%s' "$IOS_APP_PROFILE_BASE64" | /usr/bin/base64 -D > "$scratch/app.mobileprovision"
  printf '%s' "$IOS_WIDGET_PROFILE_BASE64" | /usr/bin/base64 -D > "$scratch/widget.mobileprovision"
  unset IOS_DISTRIBUTION_P12_BASE64 IOS_APP_PROFILE_BASE64 IOS_WIDGET_PROFILE_BASE64
  pass="$(/usr/bin/openssl rand -hex 32)"
  keychain="$scratch/signing.keychain-db"
  /usr/bin/security create-keychain -p "$pass" "$keychain"
  /usr/bin/security set-keychain-settings -lut 3600 "$keychain"
  /usr/bin/security unlock-keychain -p "$pass" "$keychain"
  /usr/bin/security import "$scratch/distribution.p12" -k "$keychain" -f pkcs12 \
    -P "$IOS_DISTRIBUTION_P12_PASSWORD" -T /usr/bin/codesign -T /usr/bin/security >/dev/null
  unset IOS_DISTRIBUTION_P12_PASSWORD
  rm -f "$scratch/distribution.p12"
  /usr/bin/security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$keychain" >/dev/null
  unset pass
  original_keychains=()
  while IFS= read -r entry; do
    if [[ "$entry" =~ \"([^\"]+)\" ]]; then original_keychains+=("${BASH_REMATCH[1]}"); fi
  done < <(/usr/bin/security list-keychains -d user)
  /usr/bin/security list-keychains -d user -s "$keychain" ${original_keychains[@]+"${original_keychains[@]}"}
  identities="$(/usr/bin/security find-identity -v -p codesigning "$keychain" |
    awk '/^[[:space:]]*[0-9]+\)/ { if ($3 == "\"Apple" && $4 == "Distribution:") print $2; else print "unexpected"; }')"
  [[ "$identities" =~ ^[0-9A-F]{40}$ ]] || fail "P12 must contain exactly one valid Apple Distribution signing identity."
  certificate="$identities"

  for part in app widget; do
    /usr/bin/security cms -D -i "$scratch/$part.mobileprovision" -o "$scratch/$part.plist"
  done
  options="$scratch/ExportOptions.plist"
  uuids="$(python3 scripts/testflight-signing.py "$APPLE_TEAM_ID" "$certificate" "$options" \
    "$scratch/app.plist" "$scratch/widget.plist")"
  app_uuid="${uuids%%$'\n'*}"
  widget_uuid="${uuids##*$'\n'}"
  profile_dir="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  mkdir -p "$profile_dir"
  for part in app widget; do
    var="${part}_uuid"
    profile="$profile_dir/${!var}.mobileprovision"
    [[ ! -e "$profile" && ! -L "$profile" ]] || fail "Refusing to overwrite an existing provisioning profile."
    profile_paths+=("$profile")
    cp "$scratch/$part.mobileprovision" "$profile"
  done
  signing=(DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$certificate"
    OTHER_CODE_SIGN_FLAGS="--keychain $keychain" STRIX_APP_PROFILE="$app_uuid" STRIX_WIDGET_PROFILE="$widget_uuid")
fi

xcodebuild archive -project Strix.xcodeproj -scheme Strix \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$archive_path" -derivedDataPath "$scratch/DerivedData" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${signing[@]}"

app="$archive_path/Products/Applications/Strix.app"
widget="$app/PlugIns/StrixWidgetExtensionExtension.appex"
for bundle in "$app" "$widget"; do
  [[ -f "$bundle/Info.plist" ]] || fail "Missing Info.plist: $bundle"
  actual="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$bundle/Info.plist")"
  [[ "$actual" == "$BUILD_NUMBER" ]] || fail "Build number mismatch: $bundle"
done
if [[ "$mode" == validate ]]; then
  echo "Unsigned archive validated; nothing was uploaded."
  exit 0
fi

for bundle in "$app" "$widget"; do
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/Info.plist")"
  case "$bundle:$id" in
    "$app:$app_bundle") uuid="$app_uuid" ;;
    "$widget:$widget_bundle") uuid="$widget_uuid" ;;
    *) fail "Unexpected signed bundle identifier." ;;
  esac
  /usr/bin/codesign --verify --strict "$bundle"
  /usr/bin/cmp -s "$bundle/embedded.mobileprovision" "$profile_dir/$uuid.mobileprovision" ||
    fail "Archive did not embed the expected profile for $id."
done
xcodebuild -exportArchive -archivePath "$archive_path" \
  -exportPath "$scratch/export" -exportOptionsPlist "$options"
ipa="$scratch/export/Strix.ipa"
[[ -f "$ipa" ]] || fail "No signed Strix IPA was exported."
echo "ipa=$ipa" >> "$GITHUB_OUTPUT"
echo "Internal-only IPA exported; nothing was uploaded."
