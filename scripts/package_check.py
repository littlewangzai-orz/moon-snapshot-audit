"""Check the actual distribution and import it in a separate local module."""

from pathlib import Path
import re
import shutil
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
manifest = (ROOT / "moon.mod").read_text()
name, version = [re.search(rf'^{key} = "([^"]+)"', manifest, re.M)[1]
                 for key in ("name", "version")]
archive = ROOT / "_build/publish" / (name.replace("/", "-") + "-" + version + ".zip")
allowed = {
    "LICENSE", "NOTICE", "README.md", "moon.mod", "moon.pkg", "pkg.generated.mbti",
    "audit.mbt", "audit_wbtest.mbt", "group.mbt", "model.mbt", "scope.mbt", "literal.mbt",
    "cmd/audit/main.mbt", "cmd/audit/scan.mbt", "cmd/audit/moon.pkg",
    "cmd/audit/pkg.generated.mbti", "docs/proposal.zh.md",
    "docs/research.zh.md", "docs/acceptance.zh.md",
}

with TemporaryDirectory(prefix="moon-package-") as tmp:
    root = Path(tmp)
    with ZipFile(archive) as package:
        names = package.namelist()
        if set(names) != allowed or len(names) != len(allowed):
            raise AssertionError(("unexpected package manifest", sorted(set(names) ^ allowed)))
        for path in names:
            if package.read(path) != (ROOT / path).read_bytes():
                raise AssertionError(f"Stale entry {path}")
        package.extractall(root / "library")
    app = root / "app"
    app.mkdir()
    for part in ["main.mbt", "moon.pkg"]:
        shutil.copyfile(ROOT / "examples/consumer" / part, app / part)
    (app / "moon.mod").write_text(
        'name = "local/consumer"\nversion = "0.1.0"\npreferred_target = "native"\n'
        f'import {{ "{name}@{version}" }}\n')
    subprocess.run(["moon", "work", "init", "library", "app"], cwd=root, check=True)
    result = subprocess.run(["moon", "run", "--target", "native", "."],
                            cwd=app, text=True, stdout=subprocess.PIPE, check=True)
    if result.stdout.strip() != "0 -> 1: lib/__snapshot__/log.txt (2 owners)":
        raise AssertionError(result.stdout)
    print(f"Package OK: {len(allowed)} files, independent module: {result.stdout.strip()}")
