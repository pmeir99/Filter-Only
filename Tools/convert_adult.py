"""Convert the pinned five-class MobileNetV2 to one native 224 px RGB prediction."""

import argparse
from pathlib import Path
from zipfile import ZipFile

import coremltools as ct
from coremltools.converters.mil import Builder as mb
import numpy as np
import tflite


def convert(archive, destination, *, reference=False):
    with ZipFile(archive) as source:
        data = source.read("mobilenet_v2_140_224/saved_model.tflite")
        labels = source.read("mobilenet_v2_140_224/class_labels.txt").decode().split()
    if labels != ["drawings", "hentai", "neutral", "porn", "sexy"]:
        raise ValueError("Unexpected adult classifier label order")
    model = tflite.Model.GetRootAs(data)
    graph = model.Subgraphs(0)
    ops = {v: k for k, v in vars(tflite.BuiltinOperator).items() if isinstance(v, int)}
    options = {v: k for k, v in vars(tflite.BuiltinOptions).items() if isinstance(v, int)}

    def constant(index):
        tensor = graph.Tensors(index)
        dtype = {tflite.TensorType.FLOAT32: "<f4", tflite.TensorType.INT32: "<i4"}[tensor.Type()]
        shape = tensor.ShapeAsNumpy().tolist() if tensor.ShapeLength() else ()
        return np.frombuffer(model.Buffers(tensor.Buffer()).DataAsNumpy(), dtype=dtype).reshape(shape)

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 224, 224))], opset_version=ct.target.macOS14)
    def program(image):
        values = {int(graph.Inputs(0)): image}
        for i in range(graph.OperatorsLength()):
            op = graph.Operators(i)
            name = ops[model.OperatorCodes(op.OpcodeIndex()).BuiltinCode()]
            args = [values[j] if j in values else constant(j) for j in op.InputsAsNumpy()]
            x = args[0]
            opt = None
            if op.BuiltinOptionsType():
                opt = getattr(tflite, options[op.BuiltinOptionsType()])()
                table = op.BuiltinOptions()
                opt.Init(table.Bytes, table.Pos)
            if name in ("CONV_2D", "DEPTHWISE_CONV_2D"):
                depth = name == "DEPTHWISE_CONV_2D"
                weights = args[1].transpose((3, 0, 1, 2) if depth else (0, 3, 1, 2))
                y = mb.conv(x=x, weight=np.ascontiguousarray(weights), bias=args[2],
                            groups=weights.shape[0] if depth else 1, strides=[opt.StrideH(), opt.StrideW()],
                            dilations=[opt.DilationHFactor(), opt.DilationWFactor()],
                            pad_type="same" if opt.Padding() == tflite.Padding.SAME else "valid")
            elif name in ("ADD", "MUL", "SUB"):
                y = {"ADD": mb.add, "MUL": mb.mul, "SUB": mb.sub}[name](x=x, y=args[1])
            elif name == "AVERAGE_POOL_2D":
                y = mb.avg_pool(x=x, kernel_sizes=[opt.FilterHeight(), opt.FilterWidth()],
                                strides=[opt.StrideH(), opt.StrideW()], pad_type="valid")
            elif name == "RESHAPE":
                y = mb.reshape(x=x, shape=args[1])
            elif name == "FULLY_CONNECTED":
                y = mb.linear(x=x, weight=args[1], bias=args[2])
            elif name == "SOFTMAX" and opt.Beta() == 1:
                y = mb.softmax(x=x, axis=-1, name="probabilities")
            else:
                raise ValueError("Unsupported classifier operation " + name)
            activation = opt.FusedActivationFunction() if hasattr(opt, "FusedActivationFunction") else 0
            if activation == tflite.ActivationFunctionType.RELU6:
                y = mb.clip(x=y, alpha=0.0, beta=6.0)
            elif activation != tflite.ActivationFunctionType.NONE:
                raise ValueError("Unsupported classifier activation")
            values[int(op.Outputs(0))] = y
        return values[int(graph.Outputs(0))]

    compiled = ct.convert(program, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS14,
                          inputs=[ct.ImageType(name="image", shape=(1, 3, 224, 224), scale=1 / 255.0)],
                          compute_precision=ct.precision.FLOAT32 if reference else ct.precision.FLOAT16,
                          outputs=[ct.TensorType(name="probabilities", dtype=np.float32)])
    compiled.author = "GantMan/nsfw_model"
    compiled.short_description = "MobileNetV2 1.4 · " + ", ".join(labels)
    compiled.save(str(destination))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("destination", type=Path)
    parser.add_argument("--reference", action="store_true", help="Write a full-precision verification model")
    args = parser.parse_args()
    convert(args.archive, args.destination, reference=args.reference)
