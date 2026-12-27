#!/usr/bin/env python3
"""Scan pinned MoonBit core sources as data, change one call and restore it."""

import argparse
from hashlib import sha256
import json
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory
from urllib.request import urlopen

REV = "ac6556a86464df0a802ca46a04ceec747106f36d"
BASE = f"https://raw.githubusercontent.com/moonbitlang/core/{REV}/diff/"
HTML = "diff_html_test.mbt"
WORD = "diff_word_test.mbt"
HASHES = {
    HTML: "41bfdcb490d47444225bf0696ca580dfeab4da34829f841c8ac0264196e7a206",
    WORD: "87acbb50db4dc26fc982853de8cfef7f8b9cd572d629696a41195a2b13f37dcb",
}
REAL_PATH = "__snapshot__/real_world.html"
WORD_PATH = "__snapshot__/word_diff.html"


def download(file):
    with urlopen(BASE + file, timeout=30) as response:
        data = response.read()
    if sha256(data).hexdigest() != HASHES[file]:
        raise ValueError(f"Unexpected contents for {file} at {REV}")
    return data


def check(cli, root, stage, shared):
    proc = run([cli, "--json", root], capture_output=True, timeout=15)
    if proc.returncode != int(shared):
        raise AssertionError((stage, proc.returncode, proc.stdout, proc.stderr))
    report = json.loads(proc.stdout)
    want = [
        (REAL_PATH, HTML, "real-world HTML diff page", 161, 1, [(340, 3)]),
        (REAL_PATH if shared else WORD_PATH, WORD,
         "intraline word diff as a styled HTML page", 221, 1, [(244, 3)]),
    ]
    got = sorted(
        (t["path"], o["file"], o["name"], o["declaration"]["line"],
         o["declaration"]["column"], [(c["line"], c["column"]) for c in o["calls"]])
        for t in report["targets"] for o in t["owners"]
    )
    if got != want or len(report["targets"]) != 2 - int(shared):
        raise AssertionError((stage, want, got))
    codes = [(d["code"], d["target"]) for d in report["diagnostics"]]
    if codes != ([("SA001", REAL_PATH)] if shared else []):
        raise AssertionError((stage, codes))
    summary = dict(files=2, targets=len(report["targets"]), conflicts=int(shared),
                   errors=0, hints=0)
    if report["schema_version"] != 1 or any(
        report["summary"][k] != v for k, v in summary.items()
    ):
        raise AssertionError((stage, summary, report))
    print(f"{stage}: {len(report['targets'])} targets, {len(codes)} conflicts, "
          f"exit {proc.returncode} ({HTML}:340:3, {WORD}:244:3)")
    return proc.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    cli = parser.parse_args().cli.resolve(strict=True)
    html, word = download(HTML), download(WORD)
    lines = word.splitlines(keepends=True)
    if (html.splitlines()[339] != b'  t.snapshot(filename="real_world.html")'
            or lines[243].rstrip() != b'  t.snapshot(filename="word_diff.html")'):
        raise AssertionError("Pinned snapshot calls moved")
    # The filename also occurs in a comment on line 222. Keep it intact.
    lines[243] = lines[243].replace(b"word_diff.html", b"real_world.html")
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        (root / HTML).write_bytes(html)
        (root / WORD).write_bytes(word)
        baseline = check(cli, root, "Original", False)
        (root / WORD).write_bytes(b"".join(lines))
        check(cli, root, "Renamed", True)
        (root / WORD).write_bytes(word)
        if check(cli, root, "Restored", False) != baseline:
            raise AssertionError("Restored JSON differs from the original")


if __name__ == "__main__":
    main()
