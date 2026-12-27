#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.moon/bin"
moon build --target native -q cmd/audit >/dev/null
cli=_build/native/debug/build/cmd/audit/audit.exe
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
mkdir "$work/demo"
cp fixtures/a_test.mbt.txt "$work/demo/a_test.mbt"
cp fixtures/b_test.mbt.txt "$work/demo/b_test.mbt"
echo 'Before'
code=0
"$cli" "$work/demo" || code=$?
echo "exit $code"
if [ "$code" -ne 1 ]; then
  echo 'Expected exactly exit 1 for the shared target.' >&2
  exit 2
fi
sed 's/palette\.txt/ocean.txt/' fixtures/b_test.mbt.txt > "$work/demo/b_test.mbt"
echo 'After renaming the temporary blue fixture'
"$cli" --list "$work/demo"
echo 'exit 0'
