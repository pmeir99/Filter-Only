"""Run the packaged UI checks and preserve the Mac's stack sample if the window stalls."""
from pathlib import Path
import subprocess
import sys
import time

executable, destination = sys.argv[1], Path(sys.argv[2])
destination.parent.mkdir(parents=True, exist_ok=True)
checkpoint = destination.with_name("window-checkpoint.txt")
process = subprocess.Popen([executable, "--verify-window", str(destination)])
started = time.time()
while process.poll() is None:
    updated = checkpoint.stat().st_mtime if checkpoint.exists() else started
    if time.time() - updated > 100:
        stage = checkpoint.read_text().strip() if checkpoint.exists() else "opening the window"
        try:
            subprocess.run(["/usr/bin/sample", str(process.pid), "2", "-file",
                            str(destination.with_name("window-stacks.txt"))], timeout=12, check=False)
        finally:
            process.kill()
            process.wait()
        raise SystemExit(f"Window verification stalled during {stage}")
    time.sleep(1)
if process.returncode:
    raise SystemExit(process.returncode)
for name in (destination.name, "gallery.json", "sample-gallery.png", "movie-progress.png"):
    if not destination.with_name(name).is_file():
        raise SystemExit(f"Window verification did not produce {name}")
