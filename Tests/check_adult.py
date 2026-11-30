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
for case in json.loads(Path("Tests/adult-reference.json").read_text()):
    with Image.open(Path(sys.argv[2]) / case["photo"]) as source:
        image = ImageOps.exif_transpose(source).convert("RGB").resize((224, 224), Image.Resampling.BILINEAR)
    actual = np.asarray(model.predict({"image": image})["probabilities"]).reshape(5)
    np.testing.assert_allclose(actual, case["probabilities"], atol=0.015, rtol=0,
                               err_msg=case["photo"])

# Encode real cuts for the packaged app's decoder, classifier and movie-export check.
fixtures = Path(sys.argv[2])
frames = []
for name in ["coffee.png", "coffee.png", "qa-maja.jpg", "qa-maja.jpg", "astronaut.png", "coffee.png"]:
    with Image.open(fixtures / name) as source:
        frames.append(source.convert("RGB").resize((256, 256), Image.Resampling.BILINEAR).tobytes())
subprocess.run([imageio_ffmpeg.get_ffmpeg_exe(), "-loglevel", "error", "-y", "-f", "rawvideo",
                "-pix_fmt", "rgb24", "-s", "256x256", "-r", "30", "-i", "pipe:0", "-c:v", "libx264",
                "-pix_fmt", "yuv420p", str(fixtures / "qa-mixed.mp4")], input=b"".join(frames), check=True)
