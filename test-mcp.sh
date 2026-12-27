#!/usr/bin/env bash
# The conformance test of the MCP server (`marspace mcp`). It's a gate for merges: .claude/gates.json
#
# Two official tools, in the versions of script/mcp-test-tools/package-lock.json, of both kinds of revisions:
# - the Inspector, an independent client, starts the real `marspace mcp` over stdio;
# - the conformance suite takes only a URL: McpTestHost serves the same server there, with answers of its own. What we don't offer, the suite can't find:
#   that is in test-fixtures/mcp-expected-failures, each with its reason. An entry that passes is an error too
cd "$(dirname "$0")"
source ./script/setup.sh

package=$(swift package dump-package)
# The folders of everything that the two processes are built from. Not a list: a new dependency is in it by itself
sources=$(jq -r '
    .targets as $all
    | def needs: [.dependencies[] | (.target // .byName // empty)[0]] | map(. as $name | $all[] | select(.name == $name));
      [$all[] | select(.name == ("Cli", "McpTestHost")) | recurse(needs[]) | .path // "Sources/\(.name)"] | unique[]
' <<< "$package")
mapfile -t inputs <<< "$sources"
inputs+=(Package.swift Package.resolved Sources/AppBundle/agents test-mcp.sh script/mcp-test-tools test-fixtures/mcp-expected-failures)

base=$(git merge-base origin/main HEAD)
if git diff --quiet "$base" -- "${inputs[@]}"; then
    echo "NOTHING WAS TESTED: the branch changes nothing that the MCP server is made of: ${inputs[*]}"
    exit 0
fi

for tool in node npm; do
    command -v $tool > /dev/null || { echo "$tool is not installed: brew install node" > /dev/stderr; exit 1; }
done
tools="$PWD/.deps/mcp-test-tools"
if ! cmp -s script/mcp-test-tools/package-lock.json "$tools/installed.json"; then
    rm -rf "$tools" && mkdir -p "$tools"
    cp script/mcp-test-tools/package.json script/mcp-test-tools/package-lock.json "$tools"
    npm ci --prefix "$tools" --ignore-scripts --no-audit --no-fund
    cp script/mcp-test-tools/package-lock.json "$tools/installed.json"
fi

swift build --product marspace
swift build --product McpTestHost
bin=$(swift build --show-bin-path)

results=$(mktemp -d)
coproc host { exec "$bin/McpTestHost"; } # It ends when our end of its input closes, however this script ends
trap 'rm -rf "$results"' EXIT
read -r url <&"${host[0]}"

inspector() { # era, arguments
    # It keeps files in the home folder
    HOME="$results" node "$tools/node_modules/@modelcontextprotocol/inspector/clients/launcher/build/index.js" --cli --quiet --format json --protocol-era "$1" "${@:2}"
}

expect() { # what, arguments of jq; the answer comes on stdin
    if ! jq -e "${@:2}" > /dev/null; then echo "FAILED: $1" > /dev/stderr; exit 1; fi
    echo "passed: $1"
}

# The Inspector ignores lines that are no messages, other clients don't
meta='"_meta": {"io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": {}}'
"$bin/marspace" mcp << EOF | expect "stdio: nothing but messages on stdout" --slurp 'map([.jsonrpc, .id]) == [["2.0", 1], ["2.0", 2], ["2.0", null]]'
{"jsonrpc": "2.0", "id": 1, "method": "server/discover", "params": {$meta}}
{"jsonrpc": "2.0", "method": "notifications/initialized"}
{"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {$meta}}
not JSON
EOF

expect_failure() { # what, how its message on stderr begins, the message, the exit code
    if [[ $4 != 2 || $3 != "$2"* ]]; then echo "FAILED: $1 ended with $4: $3" > /dev/stderr; exit 1; fi
    echo "passed: $1"
}

# With 0 and no word, whoever set it up wrongly looks for the reason elsewhere
code=0; message=$("$bin/marspace" mcp 2>&1 <&-) || code=$?
expect_failure "stdio: a closed input" "Can't read from the client: " "$message" $code
code=0; message=$("$bin/marspace" mcp 2>&1 >&- <<< "{\"jsonrpc\": \"2.0\", \"id\": 1, \"method\": \"server/discover\", \"params\": {$meta}}") || code=$?
expect_failure "stdio: a closed output" "Can't write to the client: " "$message" $code

for era in legacy modern; do
    stdio() { inspector $era "$@" -- "$bin/marspace" mcp; }
    stdio --method tools/list --strict | expect "$era, stdio: the tools, without a problem in their schemas" '[.. | .tools? // empty | .[].name] | index("list_windows")'
    stdio --method resources/list | expect "$era, stdio: the resources" '[.. | .resources? // empty | .[].uri] | index("marspace://windows")'
    # It checks the answer against the output schema of the tool
    inspector $era --method tools/call --tool-name list_windows "$url" | expect "$era: a list fits its schema" '[.. | .structuredContent? // empty | .windows | length] == [2]'
    inspector $era --method resources/read --uri marspace://apps "$url" | expect "$era: a resource" '[.. | .contents? // empty | .[0].text | fromjson | .apps | length] == [2]'
done

for revision in 2025-11-25 2026-07-28; do
    echo "The conformance suite, $revision"
    node "$tools/node_modules/@modelcontextprotocol/conformance/dist/index.js" server --url "$url" --requirements $revision \
        --expected-failures "test-fixtures/mcp-expected-failures/$revision.yml" --output-dir "$results/$revision" > "$results/$revision.log" 2>&1 \
        || { cat "$results/$revision.log" > /dev/stderr; exit 1; }
    grep "^Total" "$results/$revision.log"
    # The suite says nothing about an entry that it never tried, nor if it tried nothing at all
    entries=$(grep -c '^  - ' "test-fixtures/mcp-expected-failures/$revision.yml")
    failed=$(grep -c '^  ~ ' "$results/$revision.log") || true
    [[ $failed == "$entries" ]] || { echo "FAILED: $entries checks are expected to fail, and $failed did" > /dev/stderr; exit 1; }
    echo "$failed failed as expected. The others are of scenarios that the suite runs, but that the revision doesn't require (not_scored)"
done
echo "✅ marspace mcp conforms in what it offers"
