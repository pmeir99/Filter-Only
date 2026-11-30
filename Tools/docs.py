"""Regenerate the maintained GitHub reference from the shipping manifests."""
import argparse
import json
from pathlib import Path
import re

root = Path(__file__).resolve().parents[1]


def read(name):
    return json.loads((root / name).read_text())


policy = read("Configuration/filter.json")
media = read("Resources/media.json")
assets = read("Tools/assets.json")
runner_source = (root / ".github/scripts/race.cjs").read_text()
labels = re.search(r"const labels = \[([^\]]+)\]", runner_source).group(1)
lines = ["# Filter Only reference", "", "This reference is generated from the build and configuration files.", "",
         "## Supported media", "", "| Input | Behavior |", "| --- | --- |",
         *[f"| {k} | {v} |" for k,v in media.items()], "", "## Configuration", "",
         "| Setting | Shipped value |", "| --- | ---: |", *[f"| `{k}` | {v} |" for k,v in policy.items()],
         "", "## Packaged recognition assets", "", "| Build input | SHA-256 |", "| --- | --- |"]
for name, (url, sha) in assets.items():
    if name.endswith((".mlmodel", ".tflite", ".onnx", "-seg.zip")) or name == "adult-mobilenet.zip":
        lines.append(f"| [{name}]({url}) | `{sha}` |")
lines += ["", "## Apple silicon build runners", "", ", ".join(re.findall(r"'([\w-]+)'", labels)) + ".", ""]
text = "\n".join(lines)
path = root/"docs/reference.md"
p = argparse.ArgumentParser()
p.add_argument("--check", action="store_true")
if p.parse_args().check:
    if not path.exists() or path.read_text() != text:
        raise SystemExit("Regenerate docs/reference.md with python3 Tools/docs.py")
else:
    path.write_text(text)
