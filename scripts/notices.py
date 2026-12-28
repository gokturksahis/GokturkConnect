"""Bundle the licenses of the resolved dependency tree for the target Mac."""
import json
from pathlib import Path
import shutil
import subprocess
import sys

out = Path(sys.argv[1])
out.mkdir(exist_ok=True, parents=True)
for name in ("GPL-3.0-or-later.txt", "MPL-2.0.txt", "APP-STORE-EXCEPTION.md"):
    shutil.copy(Path("upstream/LICENSES") / name, out)
for name in ("LICENSE", "THIRD_PARTY.md", "upstream.rev"):
    shutil.copy(name, out)
packages = {}
for target in sys.argv[2:]:
    metadata = json.loads(subprocess.check_output([
        "cargo", "metadata", "--locked", "--offline", "--format-version", "1",
        "--filter-platform", target
    ]))
    packages.update({p["id"]: p for p in metadata["packages"]})
with (out / "Index.txt").open("w") as index:
    for key, p in sorted(packages.items()):
        name = p["name"] + "-" + p["version"]
        print(name, p["license"], p["repository"], ", ".join(p["authors"]), file=index)
        root = Path(p["manifest_path"]).parent
        for file in root.iterdir():
            if file.name.upper().startswith(("LICENSE", "COPYING", "NOTICE", "COPYRIGHT")):
                dest = out / name / file.name
                dest.parent.mkdir(exist_ok=True)
                if file.is_file():
                    shutil.copy(file, dest)
                elif file.is_dir():
                    shutil.copytree(file, dest, dirs_exist_ok=True)
