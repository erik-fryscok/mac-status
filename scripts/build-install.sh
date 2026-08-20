#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h:h}"
DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DERIVED_DATA="${ROOT}/.build/ReleaseDerivedData"
SOURCE_APP="${DERIVED_DATA}/Build/Products/Release/Mac Status.app"
DESTINATION_DIR="${HOME}/Applications"
DESTINATION_APP="${DESTINATION_DIR}/Mac Status.app"

if [[ ! -x "${DEVELOPER_DIR}/usr/bin/xcodebuild" ]]; then
  print -u2 "Full Xcode is required at ${DEVELOPER_DIR}. Set DEVELOPER_DIR to its Contents/Developer directory."
  exit 1
fi

DEVELOPER_DIR="${DEVELOPER_DIR}" xcodebuild \
  -project "${ROOT}/MacStatus.xcodeproj" \
  -scheme MacStatus \
  -configuration Release \
  -derivedDataPath "${DERIVED_DATA}" \
  build

if [[ ! -d "${SOURCE_APP}" ]]; then
  print -u2 "Release build did not produce ${SOURCE_APP}"
  exit 1
fi

mkdir -p "${DESTINATION_DIR}"
rm -rf "${DESTINATION_APP}"
ditto "${SOURCE_APP}" "${DESTINATION_APP}"
codesign --verify --deep --strict --verbose=2 "${DESTINATION_APP}"
open "${DESTINATION_APP}"

print "Installed and launched ${DESTINATION_APP}"
