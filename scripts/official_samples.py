#!/usr/bin/env python3
"""Optional audit of pinned upstream files as data. Never build or execute them."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory
from urllib.request import urlopen

# GitHub revisions under moonbitlang. --source-dir uses the same repo/path layout.
REVS = {
    "core": "ac6556a86464df0a802ca46a04ceec747106f36d",
    "moon": "8b0596dc673098e10c9abc0fa814c17e99479ffe",
    "moonbit-docs": "3646e7ec1a4c81ec2b786b0cc0cefc88bb1b2965",
    "moonlex": "87f7bb6f45eddc14bca35f7dfef277d2411c4047",
    "moonyacc": "63ad2ef8e22c44283636d98382c6c082e58fb517",
    "parser": "f02f71d3f0a8b55f0874bd02d1dda54de944ba05",
    "regexp.mbt": "24f7b7d2059638096a763773972cebb7379a5c37",
}
MOON = "moon/crates/moon/tests/test_cases/snapshot_testing.in/src/lib/"
BLACKBOX = MOON + "hello_test.mbt"
DOCS = "moonbit-docs/next/sources/error_codes/"
FIRST = DOCS + "0017_fixed/example_0.mbt"
SECOND = DOCS + "0018_fixed/example_0.mbt"
MOVED = DOCS + "0017_fixed/moved_example.mbt"

# Manually reviewed call sites (line numbers are one-based). Empty expectations
# cover a documentation example and a helper method outside a test block.
SAMPLES = {
    "core/test/test.mbt": (
        "3ae42c1fc91c36e9d9e3a103769c0e3c9c0c89b6b1db9b34650c9bc5b32752bc", {}),
    "parser/test/mbti_parser_test/helper_test.mbt": (
        "a4b41471fcfb50affa304e85e0cb717fa688a8d0a8e75e068b6a86a864e1d831", {}),
    MOON + "hello.mbt": (
        "04760d21be703fd717fce46a37b045e75c59a4aeae1de41b0dcc8a6402e8b345",
        {14: "001.txt", 26: "002.txt"}),
    BLACKBOX: (
        "b8edaa4e6b373dba452de8f1cf9fba5c6971a25895f322732c6a69c376ac2bf8",
        {9: "003.txt"}),
    FIRST: (
        "40ac4ddae4affe86078ea457404586cb9eeec77489209713cdba1eeab2ab59f8",
        {9: "snapshot_0"}),
    SECOND: (
        "a842a0b717e996e1a44ba5c12c7220c2aa51b3adac20f2f21b8ac34454834da1",
        {10: "snapshot_0"}),
    "moonlex/parser/parser_wbtest.mbt": (
        "918a67171702c25f5a1837303dfd1db491df6b38603578f173a6a63baab81c7d",
        {5: "spec.json"}),
    "moonyacc/parser/parser_test/test.mbt": (
        "2af0fce98d7feff9f5486fb2fa69df9041386faf63021c5dcafed655a488ea41",
        {32: "parser_spec.tokens", 44: "parser_spec.json",
         103: "parser_spec.mbty", 117: "ocaml.mly"}),
    "parser/untyped_cst/construction_regression_test.mbt": (
        "2ed594abcab49fb68d508f7a7fc013e5b4ba20e2b35ed0457b5a65f78dca3f6e",
        {41: "construction_expressions.txt", 64: "construction_declarations.txt",
         86: "construction_recovery.txt", 110: "construction_lexscan_and_tuples.txt"}),
    "regexp.mbt/internal/vm/impl_wbtest.mbt": (
        "0c9d6e566c2f87f72ae5a4fa1ef65a0a07be90e853fce68726a56c128e3d558e",
        {87: "priority.txt"}),
}


def stage(root, source_dir):
    for path, (digest, _) in SAMPLES.items():
        repo, name = path.split("/", 1)
        if source_dir is None:
            url = f"https://raw.githubusercontent.com/moonbitlang/{repo}/{REVS[repo]}/{name}"
            with urlopen(url, timeout=30) as response:
                data = response.read()
        else:
            data = (source_dir / path).read_bytes()
        if sha256(data).hexdigest() != digest:
            raise ValueError(f"SHA-256 mismatch for {path}")
        dest = root / path
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)


def check(cli, root, stage_name, changed=False):
    proc = run([cli, "--json", root], capture_output=True, timeout=30)
    if proc.returncode != int(changed):
        raise AssertionError((stage_name, proc.returncode, proc.stdout, proc.stderr))
    report = json.loads(proc.stdout)
    expected = []
    for path, (_, calls) in SAMPLES.items():
        source = MOVED if changed and path == SECOND else path
        for line, filename in calls.items():
            if changed and path == BLACKBOX:
                filename = "001.txt"
            target = Path(source).parent / "__snapshot__" / filename
            expected.append((target.as_posix(), source, line, 3))
    actual = [(t["path"], o["file"], c["line"], c["column"])
              for t in report["targets"] for o in t["owners"] for c in o["calls"]]
    if sorted(actual) != sorted(expected):
        raise AssertionError((stage_name, expected, actual))
    conflicts = [("SA001", MOON + "__snapshot__/001.txt"),
                 ("SA001", DOCS + "0017_fixed/__snapshot__/snapshot_0")] if changed else []
    found = sorted((d["code"], d.get("target")) for d in report["diagnostics"])
    if found != conflicts:
        raise AssertionError((stage_name, conflicts, found))
    totals = dict(files=len(SAMPLES), targets=len(expected) - len(conflicts),
                  conflicts=len(conflicts), hints=0, errors=0)
    if report["summary"] != totals:
        raise AssertionError((stage_name, totals, report["summary"]))
    print(f"{stage_name}: {len(actual)} calls, {len(conflicts)} conflicts, exit {proc.returncode}")
    return proc.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("--source-dir", type=Path, help="offline root containing repo/path files")
    args = parser.parse_args()
    cli = args.cli.resolve(strict=True)
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        stage(root, args.source_dir)
        original = check(cli, root, "Original")
        blackbox = root / BLACKBOX
        data = blackbox.read_bytes()
        # Same directory, new filename. Same filename, new directory.
        blackbox.write_bytes(data.replace(b'"003.txt"', b'"001.txt"'))
        (root / SECOND).rename(root / MOVED)
        check(cli, root, "Two collisions", changed=True)
        (root / MOVED).rename(root / SECOND)
        blackbox.write_bytes(data)
        if check(cli, root, "Restored") != original:
            raise AssertionError("Restored JSON differs from baseline")


if __name__ == "__main__":
    main()
