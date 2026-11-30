"""Compare all five native probabilities against the original float32 TFLite model."""
import json
from pathlib import Path
import sys
import subprocess

import coremltools as ct
import numpy as np
import imageio_ffmpeg
from PIL import Image, ImageOps

model = ct.models.MLModel(sys.argv[1])
# The CPU reference runs the same exported graph in full precision; only the accelerated
# half-precision graph is bundled. Test graph correctness separately from rounding.
reference = ct.models.MLModel(sys.argv[3], compute_units=ct.ComputeUnit.CPU_ONLY)
errors = []
for case in json.loads(Path("Tests/adult-reference.json").read_text()):
    with Image.open(Path(sys.argv[2]) / case["photo"]) as source:
        image = ImageOps.exif_transpose(source).convert("RGB").resize((224, 224), Image.Resampling.BILINEAR)
    actual = np.asarray(model.predict({"image": image})["probabilities"]).reshape(5)
    expected = np.asarray(case["probabilities"])
    full = np.asarray(reference.predict({"image": image})["probabilities"]).reshape(5)
    np.testing.assert_allclose(full, expected, atol=0.004, rtol=0, err_msg=case["photo"] + " FP32 conversion")
    difference = np.abs(actual - full)
    errors.extend(difference)
    score = lambda values: float(values[[1, 3, 4]].sum())
    assert np.argmax(full) == np.argmax(actual) and (score(full) >= 0.5) == (score(actual) >= 0.5), case["photo"]
    np.testing.assert_allclose(actual, full, atol=0.02, rtol=0, err_msg=case["photo"] + " FP16 execution")
    print(case["photo"], "max FP16 probability error", round(float(difference.max()), 5))
assert np.mean(errors) < 0.004, ("mean FP16 probability error", np.mean(errors))

# Encode real cuts for the packaged app's decoder, classifier and movie-export check.
fixtures = Path(sys.argv[2])
frames = []
for name in ["coffee.png", "coffee.png", "qa-maja.jpg", "qa-maja.jpg", "astronaut.png", "coffee.png"]:
    with Image.open(fixtures / name) as source:
        frames.append(source.convert("RGB").resize((256, 256), Image.Resampling.BILINEAR).tobytes())
subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-y", "-f", "rawvideo",
                "-pix_fmt", "rgb24", "-s", "256x256", "-r", "30", "-i", "pipe:0", "-c:v", "libx264",
                "-pix_fmt", "yuv420p", str(fixtures / "qa-mixed.mp4")], input=b"".join(frames), check=True)
