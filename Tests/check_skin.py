"""Compare native FP16 Core ML probabilities to original FP32 TFLite on real photos."""
import base64
import json
from pathlib import Path
import sys
import coremltools as ct
import numpy as np
from PIL import Image, ImageOps

model = ct.models.MLModel(sys.argv[1])
for case in json.loads(Path("Tests/skin-reference.json").read_text()):
    original = ImageOps.exif_transpose(Image.open(Path(sys.argv[2])/case["photo"])).convert("RGB")
    image = original.resize((256,256),Image.Resampling.BILINEAR)
    probs = np.asarray(model.predict({"image":image})["skin"]).reshape(256,256)
    grid = probs.reshape(32,8,32,8).mean((1,3))
    reference = np.frombuffer(base64.b64decode(case["grid"]),np.uint8).reshape(32,32)/255
    mae = float(np.abs(grid-reference).mean())
    assert mae < 0.015, (case["photo"],mae)
    print(case["photo"],"mean absolute probability error",round(mae,5))
