#!/usr/bin/env bash
cd "$(dirname "$0")"
source ./script/setup.sh

./script/install-dep.sh --swiftformat
# Its config is named: in a worktree below .claude, SwiftFormat takes the one of the main checkout, whose "--exclude .*" leaves out the whole worktree
./.deps/swiftformat/swiftformat --config "$PWD/.swiftformat" .
