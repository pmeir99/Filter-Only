"""Populate the build cache. A cached file must pass exactly the same hash check."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
import hashlib
import json
import subprocess
import sys

cache = Path(sys.argv[1])
cache.mkdir(parents=True, exist_ok=True)


def fetch(item):
    name, (url, expected) = item
    path = cache / name
    def valid(file):
        if not file.is_file():
            return False
        with file.open("rb") as stream:
            return hashlib.file_digest(stream, "sha256").hexdigest() == expected
    if valid(path):
        return
    tmp = path.with_suffix(".part-" + path.name)
    subprocess.run(["curl", "--fail", "--silent", "--show-error", "--location", "--retry", "3",
                    "--max-time", "180", url, "-o", str(tmp)], check=True)
    if not valid(tmp):
        raise ValueError("Wrong SHA-256 for " + name)
    tmp.replace(path)


with ThreadPoolExecutor(max_workers=4) as pool:
    list(pool.map(fetch, json.loads(Path("Tools/assets.json").read_text()).items()))
