"""Compare all five native probabilities against the original float32 TFLite model."""
import json
from pathlib import Path
import sys
import subprocess
import time

import coremltools as ct
import numpy as np
import imageio_ffmpeg
from PIL import Image, ImageOps

# Benchmark both candidates on the same decoded pixels and compute units. Only
# the FP32 graph is shipped. Its output must track the original TFLite scores.
models = {"FP32": ct.models.MLModel(sys.argv[1]), "FP16": ct.models.MLModel(sys.argv[3])}
cases = []
for case in json.loads(Path("Tests/adult-reference.json").read_text()):
    with Image.open(Path(sys.argv[2]) / case["photo"]) as source:
        image = ImageOps.exif_transpose(source).convert("RGB").resize((224, 224), Image.Resampling.BILINEAR)
    cases.append((case["photo"], image, np.asarray(case["probabilities"])))

measurements = {name: {"time": [], "errors": []} for name in models}
for run in range(6):
    for name in (list(models) if run % 2 == 0 else reversed(models)):
        for photo, image, expected in cases:
            started = time.perf_counter_ns()
            output = models[name].predict({"image": image})
            elapsed = (time.perf_counter_ns() - started) / 1_000_000
            if run:
                measurements[name]["time"].append(elapsed)
            else:
                actual = np.asarray(output["probabilities"]).reshape(5)
                measurements[name]["errors"].extend(np.abs(actual - expected))
                if name == "FP32":
                    np.testing.assert_allclose(actual, expected, atol=0.004, rtol=0, err_msg=photo + " FP32 conversion")
                    assert np.argmax(actual) == np.argmax(expected), photo
                    assert (actual[[1, 3, 4]].sum() >= 0.5) == (expected[[1, 3, 4]].sum() >= 0.5), photo

report = {}
for name, values in measurements.items():
    report[name] = {"calls": len(values["time"]), "medianMS": float(np.median(values["time"])),
                    "p95MS": float(np.percentile(values["time"], 95, method="inverted_cdf")),
                    "maxProbabilityError": float(np.max(values["errors"])),
                    "meanProbabilityError": float(np.mean(values["errors"]))}
    print(name, report[name])
destination = Path(sys.argv[4])
destination.parent.mkdir(parents=True, exist_ok=True)
destination.write_text(json.dumps(report, indent=2) + "\n")

# Encode real cuts for the packaged app's decoder, classifier and movie-export check.
fixtures = Path(sys.argv[2])
frames = []
for name in ["coffee.png", "coffee.png", "qa-maja.jpg", "qa-maja.jpg", "astronaut.png", "coffee.png"]:
    with Image.open(fixtures / name) as source:
        frames.append(source.convert("RGB").resize((256, 256), Image.Resampling.BILINEAR).tobytes())
subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-y", "-f", "rawvideo",
                "-pix_fmt", "rgb24", "-s", "256x256", "-r", "30", "-i", "pipe:0", "-c:v", "libx264",
                "-pix_fmt", "yuv420p", str(fixtures / "qa-mixed.mp4")], input=b"".join(frames), check=True)
