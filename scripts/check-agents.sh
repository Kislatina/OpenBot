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

# Reuse one binary but start new processes on the same isolated home for restart checks.
if [[ "${WORK_PROBE:-}" == after ]]; then
    user="$root/Composer"
    mkdir -p "$user/Library/Application Support" "$user/Documents"
    env -u WORK_PROBE CFFIXED_USER_HOME="$user" HOME="$user" OPENBOT_CHECK_HOME="$user" "$root/Probe"
    for step in Restart:start Restart:resume Compact:start Compact:resumeCompact Lookup:lookup Lookup:answer Broken:brokenIndex Recovery:crash Recovery:recover; do
        user="$root/${step%:*}"
        phase="${step#*:}"
        mkdir -p "$user/Library/Application Support" "$user/Documents"
        status=0
        CFFIXED_USER_HOME="$user" HOME="$user" OPENBOT_CHECK_HOME="$user" WORK_PROBE="$phase" "$root/Probe" || status=$?
        if [[ "$phase" == crash ]]; then
            [[ "$status" == 86 ]] || exit 1
        elif [[ "$status" != 0 ]]; then
            exit "$status"
        fi
    done
fi
