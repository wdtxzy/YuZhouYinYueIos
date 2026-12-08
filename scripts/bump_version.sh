#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CFG="$ROOT_DIR/Config/Version.xcconfig"

CUR_VER="$(grep -E '^MARKETING_VERSION' "$CFG" | awk -F'=' '{gsub(/[[:space:]]/, "", $2); print $2}')"
CUR_CODE="$(grep -E '^CURRENT_PROJECT_VERSION' "$CFG" | awk -F'=' '{gsub(/[[:space:]]/, "", $2); print $2}')"

IFS='.' read -r MAJOR MINOR PATCH <<< "${CUR_VER:-0.1.0}"
PATCH=$(( ${PATCH:-0} + 1 ))
NEXT_VER="${MAJOR:-0}.${MINOR:-1}.${PATCH}"
NEXT_CODE=$(( ${CUR_CODE:-1000000} + 1 ))

cat > "$CFG" <<EOF
MARKETING_VERSION = ${NEXT_VER}
CURRENT_PROJECT_VERSION = ${NEXT_CODE}
APP_ARTIFACT_PREFIX = YuzhouYinyue
EOF

echo "[AutoVersion] Incremented iOS version -> v${NEXT_VER} (${NEXT_CODE})"
