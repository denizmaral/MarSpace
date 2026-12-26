#!/usr/bin/env bash
# The conformance test of the MCP server (`marspace mcp`). It's a gate for merges: .claude/gates.json
cd "$(dirname "$0")"
source ./script/setup.sh

targets=$(swift package dump-package | jq -r '.targets[].name')

if ! grep -qx Mcp <<< "$targets"; then
    echo "NOTHING WAS TESTED: there is no target Mcp in Package.swift, so there is no MCP server that could conform"
    exit 0
fi

echo "There is a target Mcp, but no test of it here: the branch that brings the server brings the conformance test too" > /dev/stderr
exit 1
