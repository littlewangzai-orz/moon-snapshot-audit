#!/usr/bin/env bash
# Isolated x86-64 SDK install for CI or a clean Linux/WSL2 checkout.
set -euo pipefail
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) ;;
  *) echo 'This pinned SDK is for x86-64 Linux only.' >&2; exit 2 ;;
esac
root=$1
mkdir -- "$root"  # Refuse to modify an existing SDK.
root=$(cd "$root" && pwd)
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
base=https://cli.moonbitlang.com
version=1.0.0-rc3%2B59b6157b9
curl -fsSL --retry 3 --max-time 180 "$base/binaries/$version/moonbit-linux-x86_64.tar.gz" -o sdk.tgz
curl -fsSL --retry 3 --max-time 180 "$base/cores/core-$version.tar.gz" -o core.tgz
sha256sum --check <<'HASHES'
578dae6dfa7abb5d2a3e7c5072457daeacfeb0ae025623a987a576d43cc10e74  sdk.tgz
29b5deb23d0deee17dfac59f71a68e74df41d5c6fc3a94a8029a50404c88c5e8  core.tgz
HASHES
tar -xzf sdk.tgz -C "$root"
tar -xzf core.tgz -C "$root/lib"
chmod +x "$root"/bin/* "$root/bin/internal/tcc"
ln -s moon "$root/bin/moonx"
unset MOON_HOME MOON_TOOLCHAIN_ROOT
"$root/bin/moon" -C "$root/lib/core" bundle --warn-list -a --all
"$root/bin/moon" version --all
