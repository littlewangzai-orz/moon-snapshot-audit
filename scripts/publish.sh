#!/usr/bin/env bash
# Manual release from a clean copy of the current Git commit. Does not run in CI.
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$PATH:$HOME/.moon/bin"
case "${1:---check}" in
  --check|--publish) mode=${1:---check} ;;
  *) echo "Usage: bash scripts/publish.sh [--check|--publish]" >&2; exit 2 ;;
esac
if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
  echo 'Tracked changes found. Use a clean checkout for this release.' >&2
  exit 1
fi
command -v moon >/dev/null || { echo 'Install the MoonBit SDK first (see README).' >&2; exit 1; }
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
git archive HEAD | tar -x -C "$stage"
cd "$stage"
name=$(sed -n 's/^name = "\([^"]*\)".*/\1/p' moon.mod)
version=$(sed -n 's/^version = "\([^"]*\)".*/\1/p' moon.mod)
[[ "$name" == littlewangzai-orz/moon-snapshot-audit && -n "$version" ]] || {
  echo 'Unexpected package identity in moon.mod.' >&2; exit 1;
}
if [[ "$mode" == --publish ]]; then
  identity=$(moon whoami)
  if [[ "$identity" == "Not logged in" ]]; then
    echo 'Sign in to Mooncakes in this terminal. For a new account use moon register first.'
    moon login
    identity=$(moon whoami)
  fi
  if [[ "$identity" != "Logged in as ${name%%/*}" ]]; then
    echo "Check the Mooncakes account. This package requires ${name%%/*}." >&2
    exit 1
  fi
fi
echo "Checking $name@$version in a temporary checkout"
moon update
bash scripts/verify.sh
if [[ "$mode" == --check ]]; then
  echo 'Local checks passed. Nothing published.'
  exit 0
fi
moon publish --dry-run
moon publish
echo "Publication command succeeded. Checking registry metadata for $name@$version."
moon view "$name@$version" || {
  echo 'Could not confirm registry metadata yet. Check moon view again before retrying publication.' >&2
  exit 1
}
