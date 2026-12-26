#!/usr/bin/env bash
# The conformance test of the MCP server (`marspace mcp`). It's a gate for merges: .claude/gates.json
cd "$(dirname "$0")"
source ./script/setup.sh

targets=$(swift package dump-package | jq -r '.targets[].name')

# `Mcp` is the planned name of the target of the server. Whoever names it otherwise changes it here: under another name it isn't noticed
if ! grep -qx Mcp <<< "$targets"; then
    echo "NOTHING WAS TESTED: Package.swift has no target named Mcp"
    exit 0
fi

echo "Package.swift has a target named Mcp, but there is no conformance test here yet: it belongs on the same branch" > /dev/stderr
exit 1
