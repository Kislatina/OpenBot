#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="OpenBot"
EXECUTABLE_NAME="OpenBotApp"
BUNDLE_ID="io.openbot.macos"
APP_DIR="${APP_DIR:-${ROOT_DIR}/${APP_NAME}.app}"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "${ROOT_DIR}"

if [[ "${SKIP_BUILD:-0}" != "1" ]]; then
    echo "Building ${EXECUTABLE_NAME} (release)..."
    swift build -c release --product "${EXECUTABLE_NAME}"
fi

BIN_PATH="$(swift build -c release --show-bin-path)/${EXECUTABLE_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
    echo "Error: Binary not found at ${BIN_PATH}" >&2
    exit 1
fi

echo "Assembling ${APP_DIR}..."
rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"

cp "${BIN_PATH}" "${MACOS_DIR}/${EXECUTABLE_NAME}"
chmod +x "${MACOS_DIR}/${EXECUTABLE_NAME}"

# Copy app icon and SwiftPM resource bundle (if built)
if [[ -f "${ROOT_DIR}/Sources/OpenBotApp/Resources/AppIcon.icns" ]]; then
    cp "${ROOT_DIR}/Sources/OpenBotApp/Resources/AppIcon.icns" "${RESOURCES_DIR}/AppIcon.icns"
fi
SPM_BUNDLE="$(swift build -c release --show-bin-path)/OpenBot_OpenBotApp.bundle"
if [[ -d "${SPM_BUNDLE}" ]]; then
    cp -R "${SPM_BUNDLE}" "${RESOURCES_DIR}/"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>26.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>OpenBot uses your microphone for local live dictation in chat.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>OpenBot reads your Apple Calendar events when the Mail, Calendar &amp; Notes plugin is enabled.</string>
    <key>NSCalendarsUsageDescription</key>
    <string>OpenBot reads your Apple Calendar events when the Mail, Calendar &amp; Notes plugin is enabled.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>OpenBot controls Music on your request when Apple Music Control is enabled. OpenBot connects to Apple Mail and Apple Notes locally when the Mail, Calendar &amp; Notes plugin is enabled.</string>
</dict>
</plist>
EOF

ENTITLEMENTS_FILE="${ROOT_DIR}/OpenBot.entitlements"
echo "Ad-hoc signing ${APP_DIR} with virtualization entitlements..."
if [[ -f "${ENTITLEMENTS_FILE}" ]]; then
    codesign --force --deep --sign - --entitlements "${ENTITLEMENTS_FILE}" "${APP_DIR}"
else
    codesign --force --deep --sign - "${APP_DIR}"
fi

echo "Done: ${APP_DIR}"
