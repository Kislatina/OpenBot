#!/bin/bash
# Run after swift test. Compile the app with startup services off and real chat entry points.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d "$PWD/.build/developer-check.XXXXXXXX")"
mkdir -p "$root/User/Library/Application Support" "$root/User/Documents"
cp -R Sources/OpenBotApp "$root/Sources"
sed '/^@main$/d' "$root/Sources/OpenBotApp.swift" > "$root/App.swift"
find "$root/Sources" -name '*.swift' ! -name OpenBotApp.swift > "$root/sources.txt"
swiftc -parse-as-library -swift-version 6 -DOPENBOT_AGENT_CHECK -module-name DeveloperProbe \
    -target "$(uname -m)-apple-macosx26.0" -I .build/debug .build/debug/OpenBotCore.o \
    -whole-module-optimization -num-threads 6 @"$root/sources.txt" "$root/App.swift" scripts/DeveloperProbe.swift -o "$root/Probe"
CFFIXED_USER_HOME="$root/User" HOME="$root/User" OPENBOT_CHECK_HOME="$root/User" "$root/Probe"
CFFIXED_USER_HOME="$root/User" HOME="$root/User" OPENBOT_CHECK_HOME="$root/User" "$root/Probe" --restore
