"""Observe moon's snapshot behavior on the two original fixtures in isolation."""

import argparse
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import tempfile

FIXTURES = Path(__file__).resolve().parents[1] / "fixtures"
PALETTE = "__snapshot__/palette.txt"
OCEAN = "__snapshot__/ocean.txt"


def run(root, *args):
    print("$", shlex.join(args))
    result = subprocess.run(args, cwd=root, capture_output=True, text=True, timeout=90)
    print(result.stdout + result.stderr, end="")
    print(f"[exit {result.returncode}]")
    return result


def audit(root, binary, shared, red_column=3):
    result = run(root, binary, "--json", ".")
    report = json.loads(result.stdout)
    conflicts = int(shared)
    expected = dict(files=2, targets=2 - conflicts, conflicts=conflicts, errors=0, hints=0)
    if result.returncode != conflicts or report["schema_version"] != 1:
        raise AssertionError("Unexpected audit exit code or schema")
    if any(report["summary"][key] != n for key, n in expected.items()):
        raise AssertionError(f"Expected audit counts {expected}")
    diagnostics = [(d["code"], d["target"]) for d in report["diagnostics"]]
    if diagnostics != [("SA001", PALETTE)] * conflicts:
        raise AssertionError(f"Unexpected diagnostics {diagnostics}")
    calls = sorted(
        (t["path"], o["file"], o["name"], c["line"], c["column"])
        for t in report["targets"] for o in t["owners"] for c in o["calls"]
    )
    if calls != sorted([
        (PALETTE, "a_test.mbt", "red", 3, red_column),
        (PALETTE if shared else OCEAN, "b_test.mbt", "blue", 3, 3),
    ]):
        raise AssertionError(f"Unexpected references {calls}")


def observe(root, shared):
    for flags in (["--update"], []):
        result = run(root, "moon", "test", "--target", "native", *flags)
        output = result.stdout + result.stderr
        counts = re.search(r"Total tests: 2, passed: (\d+), failed: (\d+)", output)
        if not counts or sum(map(int, counts.groups())) != 2:
            raise RuntimeError("No two-test result. Inspect build and runner output above.")
        failed = int(counts[2])
        if result.returncode < 0 or bool(result.returncode) != bool(failed):
            raise RuntimeError("Inconsistent exit status and test counts")
        if failed and (not shared or "expect test failed" not in output):
            raise RuntimeError("Unexpected failure. Inspect the output above.")
        snapshots = {p.name: p.read_bytes() for p in sorted((root / "__snapshot__").glob("*.txt"))}
        for name, data in snapshots.items():
            print(f"{name} = {data!r}")
        if not shared and snapshots != {"palette.txt": b"apple\n", "ocean.txt": b"ocean\n"}:
            raise AssertionError(f"Unexpected fixed snapshots {snapshots}")


# Each expression invokes exactly one snapshot on the outer test context.
# The ^ marker anchors expected positions independently of the parser.
VARIANTS = {
    'foreach': 'for t in { ^t.snapshot(filename="palette.txt"); [1] } { ignore(t) }',
    'foreach-init': 'for t in [1]; i = { ^t.snapshot(filename="palette.txt"); 0 } { ignore(t); continue i+1 } nobreak { ignore(i) }',
    'foreach-end': 'for t in [1] { ignore(t) } nobreak { ^t.snapshot(filename="palette.txt") }',
    'classic': 'for t = 0, i = { ^t.snapshot(filename="palette.txt"); 0 }; t < 1; t = t + 1, i = i + 1 {ignore(t); ignore(i)}',
    'classic-end': 'for i = 0; Some(1) is Some(t) && i < 1; i = i + 1 { ignore(t) } nobreak { ^t.snapshot(filename="palette.txt") }',
    'comp-in': 'ignore([for t in { ^t.snapshot(filename="palette.txt"); [1] } => t])',
    'comp-for': 'ignore([for t = { ^t.snapshot(filename="palette.txt"); 1 }; t < 2; t = t + 1 => t])',
    'comp-guard': 'ignore([for i in [1] if { ^t.snapshot(filename="palette.txt"); Some(i) } is Some(t) => t])',
    'comp-let': 'ignore([for i in [1] => { ^t.snapshot(filename="palette.txt"); let t = i; t }])',
    'method': '^@test.Test::snapshot(t, filename="palette.txt")',
    'method-order': '^@test.Test::snapshot(filename="palette.txt", (t : @test.Test))',
    'pipe': '^t |> @test.Test::snapshot(filename="palette.txt")',
    'revpipe': '^@test.Test::snapshot(filename="palette.txt") <| t',
}


def exercise(binary, expression=None):
    with tempfile.TemporaryDirectory(prefix="moon-upstream-") as directory:
        root = Path(directory)
        (root / "moon.mod").write_text('name = "local/snapshot-probe"\nversion = "0.1.0"\n')
        (root / "moon.pkg").write_text('import { "moonbitlang/core/test" } for "test"\n')
        for filename in ("a_test.mbt", "b_test.mbt"):
            shutil.copyfile(FIXTURES / (filename + ".txt"), root / filename)
        red_column = 3
        if expression is not None:
            red = root / "a_test.mbt"
            before, call = expression.split("^")
            red_column += len(before)
            red.write_text(red.read_text().replace(
                't.snapshot(filename="palette.txt")', before + call))
        print("\nShared target")
        audit(root, binary, True, red_column)
        observe(root, True)
        print("\nSeparate targets")
        blue = root / "b_test.mbt"
        blue.write_text(blue.read_text().replace('"palette.txt"', '"ocean.txt"'))
        audit(root, binary, False, red_column)
        observe(root, False)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--variants", action="store_true",
                        help="Also check loops, comprehensions, qualified calls and pipes")
    args = parser.parse_args()
    binary = str(args.binary.resolve(strict=True))
    run(Path.cwd(), "moon", "version", "--all").check_returncode()
    exercise(binary)
    if args.variants:
        for name, expression in VARIANTS.items():
            print(f"\nCase: {name}")
            exercise(binary, expression)


if __name__ == "__main__":
    main()
