#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.moon/bin"
moon version --all
moon fmt --check
moon check --target native --deny-warn
moon build --target native
moon test --target native
moon info --target native
cli=_build/native/debug/build/cmd/audit/audit.exe
python3 scripts/e2e.py "$cli"
python3 scripts/reference.py "$cli"
moon package --list
python3 scripts/package_check.py
