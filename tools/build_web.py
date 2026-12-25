"""Compilează varianta web și completează lista de fișiere salvate offline.

Utilizare: python tools/build_web.py [--base-href /rodnei-explorer/]
"""
import argparse
import hashlib
import json
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "build" / "web"
# Nu sunt necesare la rulare: alte variante CanvasKit și fișiere de depanare.
UNUSED = ("canvaskit/*/*", "canvaskit/skwasm*", "canvaskit/wimp*", "canvaskit/*.symbols",
          "flutter_service_worker.js")
NOT_CACHED = {"sw.js", "version.json", "assets/NOTICES", ".last_build_id"}

args = argparse.ArgumentParser()
args.add_argument("--base-href", default="/")
base = args.parse_args().base_href

subprocess.run(["flutter", "build", "web", "--release", "--no-web-resources-cdn",
                "--no-wasm-dry-run", "--base-href", base], cwd=ROOT, check=True)
for pattern in UNUSED:
    for path in OUT.glob(pattern):
        path.unlink()

files = {}
for path in sorted(OUT.rglob("*")):
    name = path.relative_to(OUT).as_posix()
    if path.is_file() and name not in NOT_CACHED:
        data = path.read_bytes()
        files[name] = [hashlib.sha256(data).hexdigest()[:16], len(data)]

worker = OUT / "sw.js"
source = worker.read_text()
marker = "const FILES = {};"
assert source.count(marker) == 1
worker.write_text(source.replace(marker, f"const FILES = {json.dumps(files)};"))
print(len(files), "fișiere,", sum(size for _, size in files.values()) // 1024, "KB offline")
