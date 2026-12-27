"""Black-box contract for the native scanner. No input module is built."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

if not __debug__:
    raise RuntimeError("Run the CLI tests with Python assertions enabled")

ROOT = Path(__file__).resolve().parents[1]
CLI = Path(sys.argv[1]).resolve()
SKIP = {".git", ".mooncakes", "_build", "target", "node_modules", "__snapshot__"}


def inventory(root, ignored=()):
    result = {}
    for parent, dirs, files in os.walk(root, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in ignored)
        for name in dirs + files:
            path = Path(parent) / name
            info = path.lstat()
            data = (os.readlink(path) if path.is_symlink() else
                    path.read_bytes() if path.is_file() else None)
            result[str(path.relative_to(root))] = (info.st_mode, info.st_mtime_ns, data)
    return result


def run(folder, status, *args):
    before = inventory(folder)
    proc = subprocess.run([CLI, *args], cwd=folder, timeout=15, capture_output=True)
    assert inventory(folder) == before, "scan modified input"
    assert proc.returncode == status, (args, status, proc.returncode, proc.stdout, proc.stderr)
    return proc.stdout


def report(folder, status, *args):
    data = run(folder, status, "--json", *args)
    assert data == run(folder, status, "--json", *args)
    assert str(folder).encode() not in data
    doc = json.loads(data)
    assert doc["schema_version"] == 1
    names = [t["path"] for t in doc["targets"]]
    assert names == sorted(set(names))
    assert doc["summary"]["targets"] == len(names)
    assert doc["summary"]["conflicts"] == sum(d["code"] == "SA001" for d in doc["diagnostics"])
    return doc


def demo(root):
    folder = root / "demo"
    folder.mkdir()
    a, b = [folder / n for n in ("a_test.mbt", "b_test.mbt")]
    for path in [a, b]:
        shutil.copy(ROOT / "fixtures" / (path.name + ".txt"), path)
    doc = report(folder, 1, str(folder))
    assert doc["summary"] == dict(files=2, targets=1, conflicts=1, errors=0, hints=0)
    target, = doc["targets"]
    assert target["path"] == "__snapshot__/palette.txt"
    assert target["owners"] == [
        dict(file=f, name=n, declaration=dict(line=1, column=1), calls=[dict(line=3, column=3)])
        for f, n in [(a.name, "red"), (b.name, "blue")]]
    conflict, = doc["diagnostics"]
    assert conflict["code"] == "SA001" and conflict["target"] == target["path"]
    assert conflict["owners"] == target["owners"] and conflict["suggestion"]
    output = run(folder, 1).decode()
    assert all(s in output for s in ("SA001", "red", "blue", "a_test.mbt:3:3", "b_test.mbt:3:3",
                                     "__snapshot__/palette.txt", conflict["suggestion"]))
    assert report(folder, 0, str(a))["targets"][0]["owners"] == target["owners"][:1]
    original = b.read_text()
    b.write_text(original.replace("palette.txt", "ocean.txt"))
    assert [t["path"] for t in report(folder, 0)["targets"]] == [
        "__snapshot__/ocean.txt", "__snapshot__/palette.txt"]
    listing = run(folder, 0, "--list").decode()
    assert all(s in listing for s in ("ocean.txt", "palette.txt", "red", "blue"))
    b.write_text(original)
    (folder / "other").mkdir()
    moved = b.rename(folder / "other" / b.name)
    assert [t["path"] for t in report(folder, 0)["targets"]] == [
        "__snapshot__/palette.txt", "other/__snapshot__/palette.txt"]
    moved.rename(b)
    assert report(folder, 1) == doc  # changed directory insertion order
    (folder / "broken.mbt").write_text(original + "\nlet bad = ")
    mixed = report(folder, 2)
    assert mixed["targets"] == [target] and mixed["summary"]["errors"] >= 1
    assert set(d["code"] for d in mixed["diagnostics"]) == {"SA001", "SA004"}
    assert any(d["file"] == "broken.mbt" and d["line"] >= 5 for d in mixed["diagnostics"])


def traversal(root):
    folder = root / "empty"
    folder.mkdir()
    assert report(folder, 0)["notice"] and run(folder, 0).strip()
    for name in SKIP:
        (folder / name).mkdir()
        (folder / name / "bad.mbt").write_text("let =")
    os.mkfifo(folder / "pipe.mbt")
    (folder / "test.mbt.md").write_text("let =")
    (folder / "loop").symlink_to(folder)
    (folder / "alias.mbt").symlink_to(root / "demo" / "a_test.mbt")
    assert report(folder, 0)["summary"]["files"] == 0
    for path in ["missing", "alias.mbt", "loop/alias.mbt", "loop/", "test.mbt.md"]:
        assert report(folder, 2, path)["summary"]["files"] == 0
    bad = folder / "invalid.mbt"
    bad.write_bytes(b"\xff")
    assert report(folder, 2)["diagnostics"][0]["code"] == "SA004"
    bad.unlink()
    run(folder, 2, "--unknown")
    run(folder, 2, ".", ".")
    assert all(s in run(folder, 0, "--help") for s in [b"--list", b"--json"])
    for name in ["plain.mbt", "foo_wbtest.mbt", 'a"b_test.mbt']:
        (folder / name).write_text('test "same" (x : @test.Test) { x.snapshot(filename="p") }')
    doc = report(folder, 1, "--list", ".")
    assert len(doc["diagnostics"]) == 1 and len(doc["targets"][0]["owners"]) == 3


def order_and_encoding(root):
    folder = root / "order"
    folder.mkdir()
    for name in ["z", "abc"]:
        (folder / (name + ".mbt")).write_text(
            'test (t : @test.Test) { t.snapshot(filename="' + name +
            '"); t.snapshot(filename="common") }')
    doc = report(folder, 1)
    assert [o["file"] for o in doc["targets"][1]["owners"]] == ["abc.mbt", "z.mbt"]
    # Linux permits undecodable names. x/fs cannot distinguish these two.
    (folder / "n\ufffd.mbt").touch()
    with open(os.fsencode(folder) + b"/n\xff.mbt", "wb") as f:
        f.write(b'test (t : @test.Test) { t.snapshot(filename="abc") }')
    mixed = report(folder, 2)
    assert mixed["summary"]["errors"] > 0 and mixed["summary"]["conflicts"] == 1


with tempfile.TemporaryDirectory() as temp:
    demo(Path(temp))
    traversal(Path(temp))
    order_and_encoding(Path(temp))
before = inventory(ROOT, {".git", "_build", ".mooncakes"})
proc = subprocess.run([CLI, "--json", str(ROOT)], capture_output=True, timeout=30)
assert proc.returncode == 0 and json.loads(proc.stdout)["summary"]["files"] > 0, proc.stdout
assert inventory(ROOT, {".git", "_build", ".mooncakes"}) == before
print("CLI OK: demo, traversal, JSON stability, exit 0/1/2, read-only tree and inputs")
