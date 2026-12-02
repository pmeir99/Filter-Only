"""Build-time text encoding. Only the image encoder and normalized prompt vectors ship."""
import gzip
import json
import shutil
import sys
from pathlib import Path

import coremltools as ct
import numpy as np

cache, stage, resources = map(Path, sys.argv[1:4])
classifier = len(sys.argv) > 4
prompts = {
    "photo": ["a natural photograph", "a realistic photograph of a scene"],
    "drawing": ["a hand drawn anime illustration", "a flat color cartoon or comic book drawing"],
    "texture": ["a mosaic made from many small tiles", "a halftone portrait made of printed dots"],
    "pixel": ["pixel art made of square pixels", "a low resolution pixel art video game sprite"],
}
if classifier:
    prompts = {
        "Photograph": ["a realistic photograph taken with a camera", "a photographic scene in natural light"],
        "Cartoon": ["a colorful cartoon illustration", "a western cartoon character with flat colors"],
        "Anime": ["a frame from japanese anime", "an anime or manga illustration"],
        "Mosaic": ["a mosaic made of small tiles", "a portrait assembled from small repeating objects"],
        "Drawing": ["a finished ink drawing", "a hand drawn illustration in pen"],
        "Painting": ["an oil painting on canvas", "a watercolor painting with visible brush strokes"],
        "Sketch": ["a rough pencil sketch", "a graphite line sketch on paper"],
        "Pixel art": ["pixel art made of square pixels", "a retro pixel art sprite"],
        "3D render": ["a three dimensional computer rendering", "a scene from a three dimensional animated film"],
        "Graphic": ["a diagram with text and symbols", "a screenshot of a computer interface"]
    }
name = "Classifier" if classifier else "Router"
for kind in ("text", "image"):
    package = stage / (name + kind.title() + ".mlpackage")
    root = package / "Data/com.apple.CoreML"
    (root / "weights").mkdir(parents=True)
    for dst in (package / "Manifest.json", root / "model.mlmodel", root / "weights/weight.bin"):
        shutil.copyfile(cache / f"{name.lower()}-{kind}-{dst.name}", dst)

# The fixed prompts contain lowercase ASCII words only. Standard CLIP BPE IDs.
lines = gzip.open(cache / "router-bpe.gz", "rt").read().splitlines()[1:49152-256-2+1]
pairs = [tuple(line.split()) for line in lines]
ranks = {p: i for i, p in enumerate(pairs)}
byte_order = list(range(33, 127)) + list(range(161, 173)) + list(range(174, 256))
vocab = {chr(b): i for i, b in enumerate(byte_order)}
vocab.update({chr(b) + "</w>": 256+i for i, b in enumerate(byte_order)})
vocab.update({a+b: 512+i for i, (a,b) in enumerate(pairs)})
def tokenize(sentence):
    ids = [49406]
    for word in sentence.split():
        assert word.isascii() and word.isalpha() and word.islower()
        parts = list(word)
        parts[-1] += "</w>"
        while len(parts) > 1:
            pair = min(zip(parts, parts[1:]), key=lambda p: ranks.get(p, float("inf")))
            if pair not in ranks:
                break
            merged = []
            i = 0
            while i < len(parts):
                if tuple(parts[i:i+2]) == pair:
                    merged.append("".join(pair))
                    i += 2
                else:
                    merged.append(parts[i])
                    i += 1
            parts = merged
        ids.extend(vocab[p] for p in parts)
    ids.append(49407)
    return ids

encoder = ct.models.MLModel(str(stage / (name+"Text.mlpackage")))
shape = tuple(encoder.get_spec().description.input[0].type.multiArrayType.shape)
rows = []
for route, texts in prompts.items():
    for prompt in texts:
        tokens = np.zeros(shape, dtype=np.int32)
        ids = tokenize(prompt)
        tokens.reshape(-1)[:len(ids)] = ids
        v = encoder.predict({"text": tokens})["final_emb_1"].reshape(-1).astype(np.float32)
        v /= np.linalg.norm(v)
        assert len(v) == 512 and np.isfinite(v).all()
        rows.append(dict(route=route, prompt=prompt, vector=v.tolist()))
(resources / (name+"Prompts.json")).write_text(json.dumps(rows, separators=(",", ":")))
