"""Convert Google's pinned Selfie Multiclass graph into a native Core ML image model.

Keep TFLite layout for attention reshapes. MIL's transpose optimizer collapses
adjacent NHWC/NCHW conversions around spatial operations. Return the sum of
face-skin and body-skin softmax probabilities, with no Swift-side softmax loop.
"""
import argparse
import hashlib
from pathlib import Path

import coremltools as ct
from coremltools.converters.mil import Builder as mb
import numpy as np
import tflite

DIGEST = "c6748b1253a99067ef71f7e26ca71096cd449baefa8f101900ea23016507e0e0"


def convert(source, destination):
    data = source.read_bytes()
    if hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError("Unexpected Selfie Multiclass source weights")
    model = tflite.Model.GetRootAs(data)
    graph = model.Subgraphs(0)
    ops = {v: k for k, v in vars(tflite.BuiltinOperator).items() if isinstance(v, int)}
    options = {v: k for k, v in vars(tflite.BuiltinOptions).items() if isinstance(v, int)}

    def constant(index):
        t = graph.Tensors(index)
        dtype = {tflite.TensorType.FLOAT32: "<f4", tflite.TensorType.INT32: "<i4"}[t.Type()]
        shape = t.ShapeAsNumpy().tolist() if t.ShapeLength() else ()
        return np.frombuffer(model.Buffers(t.Buffer()).DataAsNumpy(), dtype=dtype).reshape(shape)

    def nchw(x):
        return mb.transpose(x=x, perm=[0, 3, 1, 2])

    def nhwc(x):
        return mb.transpose(x=x, perm=[0, 2, 3, 1])

    @mb.program(input_specs=[mb.TensorSpec(shape=(1, 3, 256, 256))], opset_version=ct.target.macOS14)
    def program(image):
        values = {int(graph.Inputs(0)): nhwc(image)}
        for i in range(graph.OperatorsLength()):
            op = graph.Operators(i)
            name = ops[model.OperatorCodes(op.OpcodeIndex()).BuiltinCode()]
            ids = [int(v) for v in op.InputsAsNumpy()]
            args = [values[j] if j in values else constant(j) for j in ids]
            a = args[0]
            opt = None
            if op.BuiltinOptionsType():
                opt = getattr(tflite, options[op.BuiltinOptionsType()])()
                table = op.BuiltinOptions()
                opt.Init(table.Bytes, table.Pos)
            if name in ("CONV_2D", "DEPTHWISE_CONV_2D", "TRANSPOSE_CONV"):
                depth = name == "DEPTHWISE_CONV_2D"
                transpose = name == "TRANSPOSE_CONV"
                weights = args[1].transpose((3, 0, 1, 2) if depth or transpose else (0, 3, 1, 2))
                params = dict(weight=np.ascontiguousarray(weights), bias=args[3 if transpose else 2],
                              strides=[opt.StrideH(), opt.StrideW()], pad_type="same" if opt.Padding() == 0 else "valid")
                if transpose:
                    value = mb.conv_transpose(x=nchw(args[2]), **params)
                else:
                    value = mb.conv(x=nchw(a), groups=weights.shape[0] if depth else 1, **params)
                if opt.FusedActivationFunction() == tflite.ActivationFunctionType.RELU:
                    value = mb.relu(x=value)
                elif opt.FusedActivationFunction() != tflite.ActivationFunctionType.NONE:
                    raise ValueError("Unrecognized fused activation")
                value = nhwc(value)
            elif name in ("ADD", "MUL"):
                value = (mb.add if name == "ADD" else mb.mul)(x=a, y=args[1])
            elif name == "RESHAPE":
                value = mb.reshape(x=a, shape=args[1])
            elif name == "TRANSPOSE":
                value = mb.transpose(x=a, perm=args[1])
            elif name == "SOFTMAX":
                assert opt.Beta() == 1
                value = mb.softmax(x=a, axis=-1)
            elif name == "SUM":
                value = mb.reduce_sum(x=a, axes=args[1].reshape(-1), keep_dims=opt.KeepDims())
            elif name.startswith("RESIZE_"):
                assert opt.HalfPixelCenters() and not opt.AlignCorners()
                height, width = args[1]
                if name == "RESIZE_BILINEAR":
                    value = mb.resize_bilinear(x=nchw(a), target_size_height=int(height),
                                               target_size_width=int(width), sampling_mode="UNALIGN_CORNERS")
                elif name == "RESIZE_NEAREST_NEIGHBOR":
                    value = mb.resize_nearest_neighbor(x=nchw(a), target_size_height=int(height), target_size_width=int(width))
                else:
                    raise ValueError(name)
                value = nhwc(value)
            else:
                raise ValueError(name)
            values[int(op.Outputs(0))] = value
        probs = mb.softmax(x=nchw(values[int(graph.Outputs(0))]), axis=1)
        skin = mb.slice_by_index(x=probs, begin=[0, 2, 0, 0], end=[1, 4, 256, 256])
        return mb.reduce_sum(x=skin, axes=[1], keep_dims=True, name="skin")

    compiled = ct.convert(program, convert_to="mlprogram", minimum_deployment_target=ct.target.macOS14,
                          # NormalizationOptions embedded in Google's TFLite file: mean=std=127.5.
                          inputs=[ct.ImageType(name="image", shape=(1, 3, 256, 256),
                                               scale=1 / 127.5, bias=[-1.0, -1.0, -1.0])],
                          outputs=[ct.TensorType(name="skin", dtype=np.float32)])
    compiled.author = "Google MediaPipe (original weights)"
    compiled.short_description = "Probability of exposed body or face skin from Selfie Multiclass v1"
    compiled.save(str(destination))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    convert(args.source, args.destination)
