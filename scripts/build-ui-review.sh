#!/usr/bin/env bash
# Build only. Never replace or start the user's running app.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd -P)/.build/interface-checks"
mkdir -p "$ROOT"
xcodebuild -scheme OpenBotApp -configuration Debug -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$ROOT/Review" -disableAutomaticPackageResolution -quiet \
    'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) OPENBOT_UI_REVIEW' build
PRODUCTS="$ROOT/Review/Build/Products/Debug"
# A plain debug executable must never be packaged against a review profile.
strings "$PRODUCTS/OpenBotApp" | grep -F 'OPENBOT_CHECK_HOME' > /dev/null

OUT="$(mktemp -d "$ROOT/review.XXXXXXXX")"
PROFILE="$OUT/User"
APP="$OUT/OpenBot UI Review.app"
INFO="$APP/Contents/Info.plist"
mkdir -p "$PROFILE/Library/Application Support" "$PROFILE/Documents" \
    "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$PRODUCTS/OpenBotApp" "$APP/Contents/MacOS/OpenBotUIReview"
cp -R "$PRODUCTS/OpenBot_OpenBotApp.bundle" "$APP/Contents/Resources/"
cp Sources/OpenBotApp/Resources/AppIcon.icns "$APP/Contents/Resources/"

plutil -create xml1 "$INFO"
plutil -insert CFBundleDisplayName -string "OpenBot UI Review" "$INFO"
plutil -insert CFBundleName -string "OpenBot UI Review" "$INFO"
plutil -insert CFBundleExecutable -string OpenBotUIReview "$INFO"
plutil -insert CFBundleIdentifier -string "io.openbot.ui-review.$(basename "$OUT")" "$INFO"
plutil -insert CFBundleIconFile -string AppIcon "$INFO"
plutil -insert CFBundlePackageType -string APPL "$INFO"
plutil -insert CFBundleShortVersionString -string '0.1' "$INFO"
plutil -insert CFBundleVersion -string 1 "$INFO"
plutil -insert LSMinimumSystemVersion -string 26.0 "$INFO"
plutil -insert NSMicrophoneUsageDescription -string "OpenBot uses your microphone for local live dictation in chat." "$INFO"
plutil -insert NSPrincipalClass -string NSApplication "$INFO"
plutil -insert LSEnvironment -dictionary "$INFO"
for key in OPENBOT_CHECK_HOME CFFIXED_USER_HOME HOME; do
    plutil -insert "LSEnvironment.$key" -string "$PROFILE" "$INFO"
done
plutil -insert LSEnvironment.OPENBOT_SAMPLES -string 1 "$INFO"
plutil -insert LSEnvironment.LLVM_PROFILE_FILE -string "$OUT/review-%p.profraw" "$INFO"
plutil -lint "$INFO"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
printf 'Built %s\n' "$APP"
