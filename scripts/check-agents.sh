#!/bin/bash
# Run after swift test. Compile the app with startup services off and real chat entry points.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d "$PWD/.build/agent-check.XXXXXXXX")"
mkdir -p "$root/User/Library/Application Support" "$root/User/Documents"
sed '/^@main$/d' Sources/OpenBotApp/OpenBotApp.swift > "$root/App.swift"
find Sources/OpenBotApp -name '*.swift' ! -name OpenBotApp.swift > "$root/sources"
swiftc -parse-as-library -swift-version 6 -DOPENBOT_AGENT_CHECK -module-name AgentProbe \
    -target "$(uname -m)-apple-macosx26.0" -I .build/debug .build/debug/OpenBotCore.o \
    -whole-module-optimization -num-threads 6 @"$root/sources" "$root/App.swift" scripts/AgentProbe.swift -o "$root/Probe"
CFFIXED_USER_HOME="$root/User" HOME="$root/User" OPENBOT_CHECK_HOME="$root/User" "$root/Probe"
