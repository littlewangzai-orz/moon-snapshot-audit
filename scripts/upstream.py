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


def audit(root, binary, shared):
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
        (PALETTE, "a_test.mbt", "red", 3, 3),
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    binary = str(parser.parse_args().binary.resolve(strict=True))
    with tempfile.TemporaryDirectory(prefix="moon-upstream-") as directory:
        root = Path(directory)
        (root / "moon.mod").write_text('name = "local/snapshot-probe"\nversion = "0.1.0"\n')
        (root / "moon.pkg").write_text('import { "moonbitlang/core/test" } for "test"\n')
        for filename in ("a_test.mbt", "b_test.mbt"):
            shutil.copyfile(FIXTURES / (filename + ".txt"), root / filename)
        run(root, "moon", "version", "--all").check_returncode()
        print("\nShared target")
        audit(root, binary, True)
        observe(root, True)
        print("\nSeparate targets")
        blue = root / "b_test.mbt"
        blue.write_text(blue.read_text().replace('"palette.txt"', '"ocean.txt"'))
        audit(root, binary, False)
        observe(root, False)


if __name__ == "__main__":
    main()
