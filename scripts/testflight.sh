#!/usr/bin/env bash
set -euo pipefail

mode="${1:-}"
case "$mode" in
  validate | upload | upload-local | export-local) ;;
  *) echo "Usage: $0 validate|upload|upload-local|export-local" >&2; exit 2 ;;
esac
: "${RUNNER_TEMP:?Set RUNNER_TEMP}"
if [[ "$mode" == upload ]]; then
  for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8_BASE64 APPLE_TEAM_ID; do
    if [[ -z "${!name:-}" ]]; then
      echo "::error::Set $name before requesting a TestFlight upload." >&2
      exit 2
    fi
  done
fi
if [[ "$mode" == upload-local || "$mode" == export-local ]]; then
  : "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID}"
fi
if [[ "$mode" != validate ]]; then
  BUILD_NUMBER="$(python3 "$(dirname "${BASH_SOURCE[0]}")/testflight-build-number.py")"
else
  : "${BUILD_NUMBER:?Set BUILD_NUMBER}"
fi
if [[ ! "$BUILD_NUMBER" =~ ^[1-9][0-9]*(\.[1-9][0-9]*)?$ ]]; then
  echo "Invalid TestFlight build number" >&2
  exit 2
fi
project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
scratch="$(mktemp -d "$RUNNER_TEMP/strix-testflight.XXXXXX")"
key_path="$scratch/AppStoreConnect.p8"
trap 'rm -f "$key_path"' EXIT
archive_path="$scratch/Strix.xcarchive"

authentication=()
signing=(CODE_SIGNING_ALLOWED=NO)
if [[ "$mode" == upload ]]; then
  umask 077
  printf '%s' "$ASC_KEY_P8_BASE64" | /usr/bin/base64 -D > "$key_path"
  unset ASC_KEY_P8_BASE64
  /usr/bin/openssl pkey -in "$key_path" -check -noout >/dev/null
  authentication=(-allowProvisioningUpdates -authenticationKeyPath "$key_path"
    -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
fi
if [[ "$mode" == upload-local || "$mode" == export-local ]]; then
  authentication=(-allowProvisioningUpdates)
fi
if [[ "$mode" != validate ]]; then
  signing=(DEVELOPMENT_TEAM="$APPLE_TEAM_ID" CODE_SIGN_STYLE=Automatic)
fi

xcodebuild archive -project Strix.xcodeproj -scheme Strix \
  -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$archive_path" -derivedDataPath "$scratch/DerivedData" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" "${signing[@]}" \
  ${authentication[@]+"${authentication[@]}"}

app="$archive_path/Products/Applications/Strix.app"
for bundle in "$app" "$app"/PlugIns/*.appex; do
  [[ -f "$bundle/Info.plist" ]] || { echo "Missing Info.plist: $bundle" >&2; exit 1; }
  actual="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$bundle/Info.plist")"
  [[ "$actual" == "$BUILD_NUMBER" ]] || { echo "Build number mismatch: $bundle" >&2; exit 1; }
done
if [[ "$mode" == validate ]]; then
  echo "Unsigned archive validated; nothing was uploaded."
  exit 0
fi

options="$scratch/ExportOptions.plist"
cat > "$options" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>method</key><string>app-store-connect</string>
    <key>destination</key><string>upload</string>
    <key>signingStyle</key><string>automatic</string>
    <key>testFlightInternalTestingOnly</key><true/>
    <key>uploadSymbols</key><true/>
    <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
/usr/bin/plutil -insert teamID -string "$APPLE_TEAM_ID" "$options"
if [[ "$mode" == export-local ]]; then
  : "${STRIX_LOCAL_EXPORT_DIR:?Set STRIX_LOCAL_EXPORT_DIR}"
  /usr/bin/plutil -replace destination -string export "$options"
  export_path="$STRIX_LOCAL_EXPORT_DIR"
else
  export_path="$scratch/export"
fi
/usr/bin/plutil -lint "$options"
xcodebuild -exportArchive -archivePath "$archive_path" \
  -exportPath "$export_path" -exportOptionsPlist "$options" "${authentication[@]}"
if [[ "$mode" == export-local ]]; then
  echo "Signed local export completed; nothing was uploaded."
else
  echo "Upload accepted for processing. This does not mean the build is installable yet."
fi
