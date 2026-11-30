"""Convert the pinned dual-head FastFace ONNX to a static 128 px RGB Core ML model."""
import sys

import coremltools as ct
from coremltools.converters.mil import Builder as mb
import numpy as np
import onnx
from onnx import helper, numpy_helper

graph = onnx.load(sys.argv[1]).graph
weights = {weight.name: numpy_helper.to_array(weight) for weight in graph.initializer}


@mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 128, 128))], opset_version=ct.target.macOS14)
def network(image):
    mean = np.asarray([.485, .456, .406], np.float32).reshape(1, 3, 1, 1)
    std = np.asarray([.229, .224, .225], np.float32).reshape(1, 3, 1, 1)
    rgb = mb.mul(x=image, y=np.float32(1 / 255))
    values = {**weights, "image": mb.mul(x=mb.sub(x=rgb, y=mean), y=1 / std)}
    for node in graph.node:
        args = [values[key] for key in node.input]
        attr = {a.name: helper.get_attribute_value(a) for a in node.attribute}
        op = node.op_type
        if op == "Conv":
            top, left, bottom, right = attr["pads"]
            out = mb.conv(x=args[0], weight=args[1], bias=args[2], groups=attr["group"],
                          strides=attr["strides"], dilations=attr["dilations"],
                          pad_type="custom", pad=[top, bottom, left, right])
        elif op == "HardSwish":
            gate = mb.sigmoid_hard(x=args[0], alpha=1 / 6, beta=.5)
            out = mb.mul(x=args[0], y=gate)
        elif op == "HardSigmoid":
            out = mb.sigmoid_hard(x=args[0], alpha=attr["alpha"], beta=attr.get("beta", .5))
        elif op == "GlobalAveragePool":
            out = mb.reduce_mean(x=args[0], axes=[2, 3], keep_dims=True)
        elif op == "Relu":
            out = mb.relu(x=args[0])
        elif op in ("Add", "Mul"):
            out = (mb.add if op == "Add" else mb.mul)(x=args[0], y=args[1])
        elif op == "Flatten" and attr["axis"] == 1:
            out = mb.reshape(x=args[0], shape=[1, -1])
        elif op == "Gemm" and attr == {"alpha": 1., "beta": 1., "transB": 1}:
            out = mb.linear(x=args[0], weight=args[1], bias=args[2])
        else:
            raise ValueError(f"Unsupported FastFace graph operation: {op} {attr}")
        values[node.output[0]] = out
        if "gender_logits" in values and "age_logits" in values:
            break

    # Return only the four values used at runtime. Avoid transferring all 101 age bins.
    ages = mb.softmax(x=values["age_logits"], axis=1)
    age = mb.reduce_sum(x=mb.mul(x=ages, y=np.arange(101, dtype=np.float32)), axes=[1], keep_dims=True)
    under18 = mb.reduce_sum(x=mb.slice_by_index(x=ages, begin=[0, 0], end=[1, 18]), axes=[1], keep_dims=True)
    genders = mb.softmax(x=values["gender_logits"], axis=1)
    return mb.concat(values=[age, under18, genders], axis=1, name="scores")


model = ct.convert(network, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS14,
                   inputs=[ct.ImageType(name="image", shape=(1, 3, 128, 128))],
                   outputs=[ct.TensorType(name="scores", dtype=np.float32)],
                   compute_precision=ct.precision.FLOAT16)
model.author = "FastFace"
model.short_description = "MobileNetV3-Large-128 joint age and appearance estimates for a cropped face."
model.save(sys.argv[2])
