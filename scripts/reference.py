#!/usr/bin/env python3
"""Compare real CLI results with a source-independent plan for 128 projects."""

import argparse
import json
from pathlib import Path
from random import Random
from subprocess import run
from tempfile import TemporaryDirectory

SEED = 2839
PROJECTS = 128
# Each entry maps a known target to equivalent source spellings. The oracle
# never parses a source file or tries to normalize a filename.
SPELLINGS = {
    "a.txt": ("a.txt", "./a.txt", r"a\u{2e}txt"),
    "A.txt": ("A.txt", "./A.txt"),
    "d/b.txt": ("d/b.txt", "d///b.txt", "./d/./b.txt"),
    "海.txt": ("海.txt", "./海.txt", r"\u{6d77}.txt"),
}


def plan(rng):
    files = {}
    for i in range(rng.randint(1, 4)):
        folder = rng.choice(["", "", "lib/", "lib/sub/"])
        file = folder + str(i) + rng.choice([".mbt", "_test.mbt", "_wbtest.mbt"])
        tests = []
        for j in range(rng.randint(1, 3)):
            name = rng.choice([None, "same", "红色", f"test {i}-{j}"])
            target = rng.choice(list(SPELLINGS))
            calls = [target]
            if rng.randrange(3) == 0:
                calls.append(rng.choice([target, rng.choice(list(SPELLINGS))]))
            ctx = rng.choice(["t", "ctx", "writer"])
            styles = ["plain", "multiline", "branch", "unicode"]
            tests.append((name, ctx, [(path, rng.choice(styles)) for path in calls]))
        files[file] = (folder, tests)
    return files


def expected(files):
    # Test identity comes from file and ordinal. Each seven-line block has
    # call slots on lines 3 and 5. A second use adds a site, never an owner.
    targets = {}
    for file, (folder, tests) in files.items():
        for ordinal, (name, ctx, calls) in enumerate(tests):
            declaration = 7 * ordinal + 1
            columns = {"plain": 3, "multiline": 3, "branch": 13,
                       "unicode": 1 + len(f'  {ctx}.writeln("中文😀"); ')}
            for slot, (filename, style) in enumerate(calls):
                path = folder + "__snapshot__/" + filename
                key = (file, declaration, 1, name)
                targets.setdefault(path, {}).setdefault(key, []).append(
                    (declaration + 2 + 2 * slot, columns[style])
                )
    return targets


def render(files, root, rng):
    order = list(files)
    rng.shuffle(order)
    for file in order:
        lines = []
        for name, ctx, calls in files[file][1]:
            title = "" if name is None else f' "{name}"'
            lines.extend([f"test{title} ({ctx} : @test.Test) {{", "  // output"])
            for filename, style in calls:
                arg = 'filename="' + rng.choice(SPELLINGS[filename]) + '"'
                call = f"{ctx}.snapshot"
                lines.extend({
                    "plain": [f"  {call}({arg})", ""],
                    "multiline": [f"  {call}( // file", f"    {arg})"],
                    "branch": [f"  if true {{ {call}({arg}) }}", ""],
                    "unicode": [f'  {ctx}.writeln("中文😀"); {call}({arg})', ""],
                }[style])
            if len(calls) == 1:
                lines.extend(["", ""])
            lines.append("}")
        path = root / file
        path.parent.mkdir(parents=True, exist_ok=True)
        newline = rng.choice(["\n", "\r\n"])
        path.write_bytes((newline.join(lines) + newline).encode())


def check(cli, root, files, want):
    conflicts = sorted(path for path, owners in want.items() if len(owners) > 1)
    proc = run([cli, "--json", root], capture_output=True, timeout=15)
    if proc.returncode != int(bool(conflicts)):
        raise AssertionError((root.name, conflicts, proc.returncode, proc.stdout, proc.stderr))
    # Recreate the exact same bytes in an independent insertion order.
    contents = [(root / name, (root / name).read_bytes()) for name in files]
    Random(f"{SEED}-{root.name}").shuffle(contents)
    for path, _ in contents:
        path.unlink()
    for path, data in contents:
        path.write_bytes(data)
    repeated = run([cli, "--json", root], capture_output=True, timeout=15)
    if (repeated.returncode, repeated.stdout) != (proc.returncode, proc.stdout):
        raise AssertionError((root.name, "unstable code or JSON after shuffling"))
    report = json.loads(proc.stdout)
    got = {}
    for item in report["targets"]:
        path = item["path"]
        if path in got:
            raise AssertionError(f"{root.name}: duplicate target {path}")
        owners = got[path] = {}
        for owner in item["owners"]:
            pos = owner["declaration"]
            key = (owner["file"], pos["line"], pos["column"], owner["name"])
            if key in owners:
                raise AssertionError(f"{root.name}: duplicate owner {key}")
            owners[key] = [(c["line"], c["column"]) for c in owner["calls"]]
    if want != got:
        raise AssertionError((root.name, want, got))
    codes = sorted((d["code"], d["target"]) for d in report["diagnostics"])
    if codes != [("SA001", path) for path in conflicts]:
        raise AssertionError((root.name, conflicts, codes))
    summary = dict(files=len(files), targets=len(want), conflicts=len(conflicts),
                   errors=0, hints=0)
    if report["schema_version"] != 1 or any(
        report["summary"][k] != v for k, v in summary.items()
    ):
        raise AssertionError((root.name, summary, report))
    return len(conflicts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    cli = parser.parse_args().cli.resolve(strict=True)
    rng = Random(SEED)
    with TemporaryDirectory() as tmp:
        counts = []
        for case in range(PROJECTS):
            root = Path(tmp) / f"case-{case:03}"
            files = plan(rng)
            want = expected(files)
            render(files, root, rng)
            counts.append(check(cli, root, files, want))
    clean = counts.count(0)
    if clean in (0, PROJECTS):
        raise AssertionError("Expected both 0 and 1 exit cases")
    print(f"Reference seed {SEED}: {PROJECTS} projects, {clean} clean, "
          f"{PROJECTS - clean} with {sum(counts)} conflict groups")


if __name__ == "__main__":
    main()
