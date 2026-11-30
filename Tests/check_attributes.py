"""Compare the actual shipped Core ML graph to the publisher's two ONNX heads."""
from pathlib import Path
import sys
import time

import coremltools as ct
import numpy as np
import onnxruntime as ort
from PIL import Image

# Fixed top-left boxes from the upstream ONNX YuNet detector isolate conversion
# accuracy from any Core ML or platform variation in the detector itself.
CASES = [
    ("astronaut.png", (.3485, .1224, .5275, .3412)),
    ("qa-child.jpg", (.2918, .1811, .8011, .6441)),
    ("qa-adult.jpg", (.5036, .2307, .6641, .4029)),
    ("qa-young-einstein.jpg", (.4309, .1933, .5615, .2984)),
]
MEAN = np.array([.485, .456, .406], dtype=np.float32)
STD = np.array([.229, .224, .225], dtype=np.float32)


def faces(directory):
    for filename, rectangle in CASES:
        with Image.open(directory / filename) as original:
            image = original.convert("RGB")
            box = tuple(round(value * (image.width if i % 2 == 0 else image.height))
                        for i, value in enumerate(rectangle))
            yield filename, image.crop(box).resize((128, 128), Image.Resampling.BILINEAR)


def source_values(session, image):
    normalized = (np.asarray(image, dtype=np.float32) / 255.0 - MEAN) / STD
    gender, ages, expectation = session.run(["gender_logits", "age_logits", "age"],
                                             {"image": normalized.transpose(2, 0, 1)[None]})
    def probabilities(logits):
        exp = np.exp(logits[0] - np.max(logits[0]))
        return exp / exp.sum()
    female, male = probabilities(gender)
    return np.array([expectation.item(), probabilities(ages)[:18].sum(), female, male])


if __name__ == "__main__":
    ref = ort.InferenceSession(sys.argv[1], providers=["CPUExecutionProvider"])
    native = ct.models.MLModel(sys.argv[2])
    for name, face in faces(Path(sys.argv[3])):
        expected = source_values(ref, face)
        start = time.monotonic_ns()
        actual = np.asarray(native.predict({"image": face})["scores"]).reshape(4)
        delta = np.abs(expected - actual)
        assert np.isfinite(actual).all() and delta[0] < .5 and max(delta[1:]) < .025, (name, actual, expected)
        print(name, "attribute age delta", round(float(delta[0]), 3),
              "probability delta", round(float(max(delta[1:])), 4),
              "model call ms", round((time.monotonic_ns() - start) / 1e6, 2))
