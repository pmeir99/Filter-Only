# Recognition and measurement

The imported-image entry point replaces the proxy's PAC, TLS, admission, Python worker pool and framed IPC. A macOS process decodes a local snapshot with Image I/O, Core Graphics, resvg, AVFoundation or the bundled FFmpeg 9.1 decoder, runs the requested detectors on an oriented analysis image, and composites at output resolution using Core Image. Compiled models are reused across files. Core ML may schedule CPU, GPU or Neural Engine work. The diagnostic log records requested compute policy. Per-device utilization requires Instruments.

## Profiles

| Profile | People detection | Main trade-off |
| --- | --- | --- |
| YOLO26 Nano | Native 640 px INT8 Core ML instance segmenter. First decode class-0 detections, then combine the 32 prototype planes only when needed. | Default speed profile. Product false positives remain possible. |
| YOLO26 Small | Same native input and mask decoder, larger weights. | Additional recall at higher inference cost. |
| Vision Fast | Apple Vision fast person segmentation with connected component validation. | No object classes. Performance varies with macOS and image composition. |
| Proxy reference | Vision bodies/faces, YuNet landmarks, YOLOv3 INT8 LUT, Vision or DeepLabV3 FP16 person matte, hand checks, cross-confirmation and bounded crop retries. | Keeps the proxy's recognition decisions available as a control. |
| Exposed skin | MediaPipe Selfie Multiclass 256, converted from the pinned TFLite graph to Core ML FP16. | Class probabilities for face skin and body skin are combined. The model was designed for selfie framing. Tiny figures, occlusions and lighting can change results. |

The skin detector runs independently of person boxes. In combined mode the person and skin detectors can run concurrently. Both must finish successfully. On images up to 128 pixels, independent anatomical evidence can recover a missed small person and reject unsupported skin-like patches. Skin findings in the raw trace are model proposals; the decision reason records how many were accepted. Skin components require a high-confidence seed and grow into lower-confidence neighboring pixels. The trace records probabilities, component bounds and thresholds. For the reference path, anchor boxes are evidence considered by the recognizer. Only confirmed mattes or faces authorize painting. Coordinates use a normalized lower-left origin. A clear decision means the configured detectors found no qualifying region.

The original proxy benchmark compared 128 labeled images and 49 empty-merchandise fixtures. Preview 189 took 397.4 ms median, found 52/61 positive scenes and falsely masked 0/67 negative scenes. YOLO26 Nano took 25.6 ms, found 56/61 and falsely masked 1/67. YOLO26 Small took 64.3 ms, found 58/61 and falsely masked 3/67. The faster models falsely masked 9/49 and 8/49 empty merchandise fixtures respectively. Those numbers came from a different Apple silicon runner, a Python comparison harness and people-only filtering. The new app's release measurements include its chosen skin path and full workflow. [Original benchmark and methodology](https://github.com/pmeir99/Mac-Proxy-Filter/blob/c9cfda0ec07b2e6c468569142bc06301cabb4856/docs/engineering-review.md#yolo26-comparison)

## Validation and limits

The build compares native skin probabilities to reference outputs from Google's original FP32 TFLite model on five source photographs. It tests the actual packaged app after extraction, checks byte preservation, positive and negative controls, later-frame detection, movie audio and duration, and unsupported input handling. Face and flight-suit patches on upright and rotated portraits exercise the actual solid, blur and pixelated outputs. The installer swap and failed-launch rollback run against disposable app copies. A small sample suite can catch regressions. Its image-level hit count does not measure complete pixel coverage or generalize to unseen subjects.

The highest working raster limit is 80 megapixels per frame. Static SVGs are rasterized at their native size up to a 4096 px long edge. Animation and video processing scales with frame count. Masked movies are SDR H.264 with audio preserved where compatible. For WebM, MKV and other additional containers, a temporary high-quality ProRes/PCM file preserves frame presentation timestamps for analysis. This requires extra disk space. Unsupported codecs and complex PDFs/SVGs return an explicit failure. Clear files retain their original bytes. Work files and per-frame reports are session-local and are removed on orderly quit. Manually exported reports contain filenames, decisions and geometry.

[Google skin model card](https://storage.googleapis.com/mediapipe-assets/Model%20Card%20Multiclass%20Segmentation.pdf) · [Ultralytics Core ML outputs](https://docs.ultralytics.com/integrations/coreml/) · [Apple Vision](https://developer.apple.com/documentation/vision/vngeneratepersonsegmentationrequest)
