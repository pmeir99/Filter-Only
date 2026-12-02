# Filter Only reference

This reference is generated from the build and configuration files.

## Supported media

| Input | Behavior |
| --- | --- |
| JPEG, PNG, HEIC, AVIF, WebP, BMP, camera RAW and other Image I/O stills | Use the codecs available on this Mac. Keep clear bytes. Export a masked still as PNG. |
| Static SVG and SVGZ | Render self-contained paths, static CSS and embedded raster images with resvg. A positive result becomes PNG. Dynamic elements and external dependencies report a failure. |
| GIF, APNG and timed multi-frame images | Inspect each frame. Masked animations are exported as APNG with frame delays and loop metadata. |
| Multi-page TIFF, ICO and other image collections | Inspect each representation. Export masked collections as multi-image TIFF. |
| PDF | Inspect every rendered static page. Masked PDFs flatten all pages at 144 dpi. Encrypted, annotated or interactive documents may require a flattened input. |
| MOV, MP4, M4V and other AVFoundation-decodable movies | Inspect every displayed source frame by default. Fast video filtration caps high-rate movies at 30 fps before inference. Masked and rate-converted copies use H.264 MOV with compatible audio on the source timeline. |
| Audio-only and unsupported streams | Report an explicit unsupported result. No filtered output is offered. |
| WebM, MKV, AVI, WMV, MPEG-TS, FLV, Ogg video and MXF | The bundled network-disabled FFmpeg 9.1 decoder handles AV1 via bundled dav1d 1.5.4, VP8/VP9, H.264, HEVC, MPEG, WMV and other supported tracks. A temporary ProRes/PCM movie feeds the same frame pipeline. |
| QOI, EXR, HDR, PCX, DPX, PFM and Netpbm stills | Decode locally to a working RGBA image. A clear result retains the original file and a masked result exports as PNG. |

## Configuration

| Setting | Shipped value |
| --- | ---: |
| `schema` | 1 |
| `revision` | 5 |
| `personConfidence` | 0.25 |
| `skinSeed` | 0.9 |
| `skinEdge` | 0.55 |
| `minimumSkinPixels` | 16 |
| `unanchoredSkinSeed` | 0.95 |
| `adultThreshold` | 0.5 |
| `adultReviewFraction` | 0.5 |
| `ageBoundaryMarginYears` | 5 |
| `ageGroupMinimumProbability` | 0.8 |
| `appearanceMinimumProbability` | 0.9 |
| `minimumFacePixels` | 32 |

## Packaged recognition assets

| Build input | SHA-256 |
| --- | --- |
| [classifier-image-model.mlmodel](https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947/mobileclip_blt_image.mlpackage/Data/com.apple.CoreML/model.mlmodel) | `3acaec5c9eca2f27b7dc6d3bffb19cbb94d34e97cdd8aec70987e4ae7de09fae` |
| [classifier-text-model.mlmodel](https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947/mobileclip_blt_text.mlpackage/Data/com.apple.CoreML/model.mlmodel) | `8a96162d32dcf3ba80c313d6126152a1f70e102a64547e4c8d1f69ce7f9b2384` |
| [router-image-model.mlmodel](https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947/mobileclip_s0_image.mlpackage/Data/com.apple.CoreML/model.mlmodel) | `2c1afa132c41c6535817cc67894bd7484bc2cbd084ed5e2f12b24f611af17591` |
| [router-text-model.mlmodel](https://huggingface.co/apple/coreml-mobileclip/resolve/3e0a7bfb9fe83da8a3efaa3fd8f7df24214bb947/mobileclip_s0_text.mlpackage/Data/com.apple.CoreML/model.mlmodel) | `81eba836ff4dbc8ae021d70006288b533ba7eed3c2973d245b0d5ea047305bfd` |
| [DeepLabV3FP16.mlmodel](https://ml-assets.apple.com/coreml/models/Image/ImageSegmentation/DeepLabV3/DeepLabV3FP16.mlmodel) | `6c2c8cbe1c2d765f231408458b8c273976039ae04a05b112d748fc21cb3bfe95` |
| [YOLOv3Int8LUT.mlmodel](https://ml-assets.apple.com/coreml/models/Image/ObjectDetection/YOLOv3/YOLOv3Int8LUT.mlmodel) | `0e32f297ad9cfc0ea8e67276867956488c7ee10dc87c057da4debc939e20b76d` |
| [yolo26n-seg.zip](https://github.com/ultralytics/yolo-ios-app/releases/download/v8.3.0/yolo26n-seg.mlpackage.zip) | `e825f3d544da635096f2e8185f7265924655205a4660ec93424469b2b79d67bd` |
| [yolo26s-seg.zip](https://github.com/ultralytics/yolo-ios-app/releases/download/v8.3.0/yolo26s-seg.mlpackage.zip) | `d7d80080343204e5d94520170b8550b214d6b61072d7c27cb99eebe54cb9bcc6` |
| [selfie.tflite](https://storage.googleapis.com/mediapipe-models/image_segmenter/selfie_multiclass_256x256/float32/1/selfie_multiclass_256x256.tflite) | `c6748b1253a99067ef71f7e26ca71096cd449baefa8f101900ea23016507e0e0` |
| [yunet.onnx](https://huggingface.co/opencv/face_detection_yunet/resolve/3cc26e7f1014a5ee5d74a42acee58bafc9d0a310/face_detection_yunet_2023mar.onnx) | `8f2383e4dd3cfbb4553ea8718107fc0423210dc964f9f4280604804ed2552fa4` |
| [yolo26m-seg.zip](https://github.com/ultralytics/yolo-ios-app/releases/download/v8.3.0/yolo26m-seg.mlpackage.zip) | `3ff04b5de93d67f58cfc45897355ed1d8e327921da0f1d8247db5943d2548ea1` |
| [yolo26l-seg.zip](https://github.com/ultralytics/yolo-ios-app/releases/download/v8.3.0/yolo26l-seg.mlpackage.zip) | `0bbd8fa0586eee0d63a62d96dddb62720c60dfaf4b1018e6be983ab13b419071` |
| [yolo26x-seg.zip](https://github.com/ultralytics/yolo-ios-app/releases/download/v8.3.0/yolo26x-seg.mlpackage.zip) | `abaa7a2fe6042879c6adcad0bf1483bcdbba24e477f0d7a4d99557b2aa7d78c0` |
| [adult-mobilenet.zip](https://github.com/GantMan/nsfw_model/releases/download/1.2.0/mobilenet_v2_140_224.1.zip) | `22c0892695929639c16ea302996b8f64df9c52e7a6c1d874c1de1047bfe109f7` |
| [fastface-large128.onnx](https://huggingface.co/iFurySt/fastface/resolve/15240f03bb257385305e5985e04e6d2477a242fa/models/fastface-large-128/model_fp32.onnx) | `359532121277eed67423c91b1b68eb45fbb80e2f6172ce0605da423afc6dced8` |

## Apple silicon build runners

self-hosted, macOS, ARM64.
