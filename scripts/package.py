"""Build dist/open-audio-router-v<version>.zip for the Chrome Web Store or sharing."""
import json, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
version = json.loads((ROOT / "manifest.json").read_text())["version"]
assert version == json.loads((ROOT / "package.json").read_text())["version"], "manifest.json and package.json versions differ"
out = ROOT / "dist" / f"open-audio-router-v{version}.zip"
out.parent.mkdir(exist_ok=True)
files = [ROOT / "manifest.json", *sorted((ROOT / "icons").glob("*.png")), *sorted(p for p in (ROOT / "src").rglob("*") if p.is_file() and not p.name.startswith('.'))]  # skip .DS_Store etc.
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    for f in files:
        z.write(f, f.relative_to(ROOT).as_posix())
print(f"{out.relative_to(ROOT)} ({len(files)} files, {out.stat().st_size} bytes)")
