#!/usr/bin/env bash
# What AI agents cost (docs/rules/mcp.md): `marspace mcp` against the same commands from a script, `marspace mcp` that waits, and every other command of
# `marspace` against the one before this branch. A test process answers, with windows of its own: nothing happens on the desktop. About 4 minutes without the builds
cd "$(dirname "$0")"
source ./script/setup.sh

folder="$PWD/.build/measure"
before="$folder/source-before"
mkdir -p "$folder"
trap 'git worktree remove --force "$before" 2> /dev/null || true' EXIT
git worktree remove --force "$before" 2> /dev/null || true
git worktree add --quiet --detach "$before" "$(git merge-base origin/main HEAD)"

# Optimized, but a debug build: it has a socket of its own, and never talks to the MarSpace that the user runs
swift build --package-path "$before" --scratch-path "$folder/before" --product marspace -Xswiftc -O
swift build --scratch-path "$folder/now" --build-tests -Xswiftc -O
MEASURED_CLIENT="$(swift build --scratch-path "$folder/now" --show-bin-path)/marspace"
MEASURED_CLIENT_BEFORE="$(swift build --scratch-path "$folder/before" --show-bin-path)/marspace"
MEASURED_IDLE_CONTROL="$folder/idle-control"
swiftly run swiftc -O script/idle-control.swift -o "$MEASURED_IDLE_CONTROL"
export MEASURED_CLIENT MEASURED_CLIENT_BEFORE MEASURED_IDLE_CONTROL

log="$folder/measured.log"
swift test --scratch-path "$folder/now" --skip-build --filter AgentCostTest 2>&1 | tee "$log" | grep -E "COST|✘|error|Test run with" | sed 's/^COST //'
# A test that is renamed or that doesn't find the clients is skipped, and that is no failure for SwiftPM
for row in a b d; do grep -q "^COST $row " "$log" || { echo "FAILED: row $row wasn't measured" > /dev/stderr; exit 1; }; done
echo "✅ Every row is within its limit"
