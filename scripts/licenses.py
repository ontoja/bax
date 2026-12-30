import json
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
found = re.compile(r"^(licen[cs]e|copying|notice|unlicense|copyright)", re.I)


def texts(folder):
    files = [f for f in sorted(folder.iterdir()) if f.is_file() and found.match(f.name) and f.suffix != ".rs"]
    for extra in ("LICENSES", "license", "licenses"):
        if (folder / extra).is_dir():
            files += [f for f in sorted((folder / extra).iterdir()) if f.is_file()]
    return [f.read_text(errors="replace").strip() for f in files]


meta = json.loads(
    subprocess.run(
        ["cargo", "metadata", "--format-version", "1", "--locked", "--filter-platform", "aarch64-apple-darwin"],
        cwd=root,
        capture_output=True,
        check=True,
    ).stdout
)
used = {node["id"] for node in meta["resolve"]["nodes"]}
own = set(meta["workspace_members"])
parts = [("bax", "MIT", "https://github.com/ontoja/bax", texts(root))]
for swift in sorted((root / "app/.build/checkouts").glob("*")):
    parts.append((swift.name, "", "", texts(swift)))
for package in sorted(meta["packages"], key=lambda p: p["name"].lower()):
    if package["id"] in used and package["id"] not in own:
        folder = Path(package["manifest_path"]).parent
        name = f"{package['name']} {package['version']}"
        parts.append((name, package["license"] or "", package["repository"] or "", texts(folder)))

shared = {}
for name, license, link, bodies in parts:
    for body in bodies:
        shared.setdefault(body, []).append(name)

out = ["Bax includes the parts below. Each one keeps its own license.\n"]
for name, license, link, bodies in parts:
    out.append("  ".join(x for x in (name, license, link) if x) + ("" if bodies else "  (no license file in the package)"))
for body, names in shared.items():
    out.append("\n" + "=" * 72 + "\n" + ", ".join(names) + "\n" + "=" * 72 + "\n\n" + body)
Path(sys.argv[1]).write_text("\n".join(out) + "\n")
missing = [name for name, _, _, bodies in parts if not bodies]
print(f"{len(parts)} parts, {len(shared)} license texts, {len(missing)} without a file: {', '.join(missing)}")
