#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [[ "${1:-}" == "--bump" ]]; then
  bash "$ROOT_DIR/scripts/bump_version.sh"
fi

VERSION="$(grep -E '^MARKETING_VERSION' Config/Version.xcconfig | awk -F'=' '{gsub(/[[:space:]]/, "", $2); print $2}')"
BUILD_NUM="$(grep -E '^CURRENT_PROJECT_VERSION' Config/Version.xcconfig | awk -F'=' '{gsub(/[[:space:]]/, "", $2); print $2}')"
PREFIX="$(grep -E '^APP_ARTIFACT_PREFIX' Config/Version.xcconfig | awk -F'=' '{gsub(/[[:space:]]/, "", $2); print $2}')"
PREFIX="${PREFIX:-YuzhouYinyue}"
IPA_NAME="${PREFIX}-v${VERSION}-unsigned.ipa"
OUTPUT_DIR="${IPA_OUTPUT_DIR:-$HOME/Desktop/ipa/YuZhouYinYue}"
mkdir -p "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
IPA_PATH="$OUTPUT_DIR/$IPA_NAME"

echo "[BuildIPA] Building ${PREFIX} v${VERSION} (${BUILD_NUM})..."
echo "[BuildIPA] Output -> $IPA_PATH"

if command -v xcodegen >/dev/null 2>&1; then
  echo "[BuildIPA] Syncing Xcode project via XcodeGen..."
  xcodegen generate --spec project.yml
fi

rm -rf build/DerivedData

xcodebuild \
  -project YuzhouYinyue.xcodeproj \
  -scheme YuzhouYinyue \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  AD_HOC_CODE_SIGNING_ALLOWED=YES \
  MARKETING_VERSION="$VERSION" \
  CURRENT_PROJECT_VERSION="$BUILD_NUM" \
  build

APP_PATH="build/DerivedData/Build/Products/Release-iphoneos/YuzhouYinyue.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "[BuildIPA] ERROR: Compiled .app not found at $APP_PATH" >&2
  exit 1
fi

IPA_STAGING_DIR="$(mktemp -d "$OUTPUT_DIR/.yuzhou-ipa.XXXXXX")"
trap 'rm -rf "$IPA_STAGING_DIR"' EXIT
mkdir "$IPA_STAGING_DIR/Payload"
cp -R "$APP_PATH" "$IPA_STAGING_DIR/Payload/"
(
  cd "$IPA_STAGING_DIR"
  zip -qry "$IPA_NAME" Payload
)
mv -f "$IPA_STAGING_DIR/$IPA_NAME" "$IPA_PATH"

echo "[BuildIPA] Done -> $IPA_PATH"
ls -lh "$IPA_PATH"
