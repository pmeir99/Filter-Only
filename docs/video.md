# Video Filters (Beta)

## Website video samples

The offline gallery covers fast-start H.264 MP4, fragmented H.264 MP4 with an initialization segment and multiple media fragments, an H.264 MPEG transport-stream segment, VP8/VP9/AV1 WebM, and looping GIF, WebP and APNG. The MDN flower excerpt provides a filmed scene for checking a clear decision. Other frames earlier in the source video produced skin-like scores above the standalone confidence cutoff during testing, so flowers can still trigger a false skin mask. The controlled clips put a person in known frames to test cuts, timing and the mask itself. The packaged verifier reopens the exports. A streaming playlist URL or an encrypted stream requires a different input path. [MDN video example](https://interactive-examples.mdn.mozilla.net/pages/tabbed/video.html) · [W3C fragmented MP4 byte stream format](https://www.w3.org/TR/mse-byte-stream-format-isobmff/)

## Following a movie from import to export

| Stage | What happens | Why |
| --- | --- | --- |
| Admission | A job snapshots the local file and settings. AVFoundation opens a single video track. For WebM and the other extra containers, the bundled, network-disabled FFmpeg writes an intermediate ProRes/PCM MOV using the demuxer's time base. | Source timing and audio offsets matter when choosing pictures. The same recognition path handles both kinds of input. |
| Rate decision | Full rate uses the source presentation timeline. In fast mode a nominal rate above 30 activates the cap. Otherwise a presentation-order sample cursor checks timestamps for a faster burst. A format without cursor support uses a cancellable reader for the timing pass. The probe tolerates 1 ms of clock rounding and accumulates sustained excess. | A variable-rate movie can average below 30 fps and still contain a fast section. Millisecond timestamps can make ordinary 30 fps alternate between 33 and 34 ms. |
| Frame selection | The first displayed picture anchors a 30 Hz grid. For each source picture, look ahead one timestamp and select it only if a grid tick falls within its display interval. Write it at the first such tick using rational Core Media time. A picture spanning several ticks is held once. The track end closes the last interval. | Frame number modulo two would give the wrong cadence for 50 or 59.94 fps. Holding sparse pictures avoids extra inference and duplicate frames. An appearance entirely between ticks disappears from the fast copy. |
| Detection | Every retained picture is oriented, scaled to the existing analysis size and processed with the chosen people/skin settings. YOLO takes a letterboxed 640 px input and the skin model takes 256 px. Core Video pools reuse those input buffers across predictions. The full-resolution source stays available for painting. | Frame selection precedes analysis raster creation and inference. Reusing input storage keeps the existing color conversion, letterbox geometry and thresholds. The decoder still reads source frames needed by the codec. |
| Output | A capped run opens the H.264 writer on its first picture, even when all retained pictures are clear. An uncapped run opens it on the first mask and replays any inspected clear prefix from the snapshot. Compatible audio tracks are inserted at their original times. Decode, detection, encode or mux failure withholds the output. | A clear high-rate original could contain a discarded picture. Returning the original would bypass the selection. A clear, uncapped file can keep its original bytes and container. |

The cap reduces visual samples and keeps playback speed. A constant 60 fps source ordinarily needs half as many frame decisions and a 120 fps source one quarter. End-to-end speed also includes decoding, model execution, masks, encoding and audio. Re-encoding a clear source can cost more than preserving it. Masked and rate-converted movies use SDR H.264. HDR, alpha, captions, chapters and alternate video tracks are outside this export path. [Movie implementation](../Sources/Video.swift) · [Codec fallback](../Sources/ExtraMedia.swift) · [Apple asset writer sessions](https://developer.apple.com/documentation/avfoundation/avassetwriter/endsession%28atsourcetime%3A%29)

## Reading a run

Choose **Compare full rate and fast** on an imported movie. Both runs use the same input, mask settings and policy. The sidebar identifies each mode. In the inspector, expand **Model timings** or **File stages**, or export the full JSON. For a speed study, warm the models first and repeat in both orders on the target Mac.

| JSON field | Interpretation |
| --- | --- |
| `summary.settings.fastVideoFiltration`, `summary.video.limitedTo30FPS` | What the user requested and whether the file needed conversion. |
| `video.nominalFPS`, `video.durationSeconds` | The track's reported rate when available and the length of its visual track. Audio may extend farther. |
| `video.sourceFrames`, `video.droppedFrames`, `summary.frames`, `summary.maskedFrames` | Decoded source pictures in the main pass, pictures omitted before analysis, pictures inspected, and pictures painted. In a successful video scan, source equals dropped plus inspected. A summary marked Failed can contain partial counts. |
| `video.clearFramesReplayed` | Inspected clear pictures reread to produce the prefix of an uncapped, masked movie. The detector is not rerun. |
| `frames[].sourceFrame`, `timestampSeconds`, `outputTimestampSeconds` | One-based source index, source presentation time and intended output time. The trace index counts inspected pictures. Gallery labels refer to source frame indices. |
| `summary.totalMS`, `stages`, `models` | File wall time, accumulated file stages and per-model totals. Parallel skin and people timings overlap. Use wall time for speed comparisons. |

### Progress while a movie is running

The footer shows progress for an open file, rerun or comparison pass. Each active sample movie has its own bar in the gallery. Filtering advances when a source picture has been inspected and written if needed, or omitted by the 30 fps cap. The numerator is the covered source presentation time relative to the start of the visual track. The denominator is that track's duration. Variable-rate and sparse inputs therefore use the same scale. The approximate time left appears after two seconds when enough of the scan has completed to estimate throughput.

For extra containers, FFmpeg reports its decoded media time. When the container supplies a duration the decoding stage also has a percentage. Clear-prefix replay counts written frames, and audio export uses the export session's own progress. Preparation and encoder finalization show an activity bar when their duration is unknown. A scan can reach 100% before its output is ready to open. Each comparison pass starts its own counters. [Progress implementation](../Sources/MovieProgress.swift)

## Release evidence and decision log

| Decision | Fixture and pass condition |
| --- | --- |
| Preserve the full-rate baseline | Old saved settings retain their model and mask choices, with fast mode off. Clear 24, 29.97 and 30 fps clips in fast mode keep their bytes. |
| Exercise new appearances and cuts | A 24-picture, 60 fps MP4 includes motion, a hard cut and isolated one-picture portraits. Full rate inspects 24 pictures and fast mode inspects 12. The tests reopen both MOVs and check presentation times, mask pixels, labels and audio. |
| Remove between-tick subjects from a clear export | A 120 fps WebM puts a portrait in the second of 24 source pictures. All six exported pictures must resemble the clear reference. Its audio extends beyond the picture track and must keep its duration. |
| Preserve sparse sections | A seven-picture variable-rate MP4 has a short 120 fps burst. Its five expected output timestamps are 0, 0.2, 7/30, 0.4 and 0.6 seconds. The last partial frame keeps the source end time. |
| Control fractional-rate drift | A nonzero time origin and 3,000 synthetic timestamp intervals exercise 48, 50, 60, 90, 120 and 60000/1001 fps. Each emitted picture must cover its exact assigned tick. |

The release repeats the 60 fps fast scan with YOLO26 Nano and Small, with skin detection enabled in both. These fixtures measure exported frame decisions and visible paint. They do not measure silhouette accuracy on natural footage. [Verified measurements](benchmarks.md) · [Fixture generator](../Tools/video_samples.py) · [Shipping-app checks](../Sources/VerifyVideo.swift)

## Measured in the beta build

The Apple silicon verification run for build 37 used a virtual M1 on macOS 26.7.2. Times are wall time for one pass per row with the models warm. The 60 fps clip is 0.4 seconds long.

| Clip and mode | People model with skin | Source → inspected | Masked | Frame mismatches | Total |
| --- | --- | ---: | ---: | ---: | ---: |
| 60 fps MP4, full rate | YOLO26 Nano | 24 → 24 | 8 | 0 | 3,137.8 ms |
| 60 fps MP4, fast | YOLO26 Nano | 24 → 12 | 4 | 0 | 1,453.4 ms |
| 60 fps MP4, fast | YOLO26 Small | 24 → 12 | 4 | 0 | 1,982.1 ms |
| 120 fps WebM, fast | YOLO26 Nano | 24 → 6 | 0 | 0 | 808.5 ms |
| Variable-rate MP4, fast | YOLO26 Nano | 7 → 5 | 2 | 0 | 726.7 ms |

On the 60 fps clip, fast Nano reduced wall time by 54%. Small took 36% longer than fast Nano and produced the same frame decisions. These clips favor clear-cut subjects. The release check reopens exports, verifies mask pixels, checks all six WebM pictures against a separately encoded clear movie and verifies audio timing even when audio outlasts the visual track. The full gallery matched 25 of 25 file labels and 76 of 76 frame or page labels. [Verified Mac run](https://github.com/pmeir99/Filter-Only/actions/runs/46352918287) · [Per-frame evidence and measurements](https://github.com/pmeir99/Filter-Only/actions/runs/46352918287/artifacts/15346998354)

## Experiments to run next on the M4

| Priority | Experiment | How to decide |
| --- | --- | --- |
| 1. Find costly stages | Use the same 1080p and 4K clips at 30/60/120 fps. Include a mostly clear clip, a person appearing late, and continuous motion. Measure cold and warmed runs, median and p95 end-to-end time, peak memory, and model vs. decoder/encoder time. Profile Core ML and the Neural Engine with Instruments. | Try direct pixel-buffer preprocessing or overlapping decode with one inference job only if those stages dominate. Compare output masks, rotation, colors and peak memory against the current path. Apple describes hardware-specific performance reports and Instruments measurements. [Apple Core ML performance](https://developer.apple.com/videos/play/wwdc2022/10027/) |
| 2. Improve recall with the existing models | Label small, occluded and newly entering people across cuts. Compare Nano, Small and Vision Fast on identical output timestamps. Evaluate a Small second pass on uncertain Nano proposals, and include confident misses where no proposal would trigger a retry. | Count missed person-frames, painted background, uncovered subject pixels and p95 added time. Choose a threshold from held-out clips. Additional inference needs a measured gain on these cases. [Recognition profiles](recognition.md) |
| 3. Reduce mask flicker | Try a short Vision track seeded from a confirmed detection to support the current frame's mask. Continue full-frame detection on retained frames, reset tracking at cuts and measure rapid entrances and exits. | Compare consecutive uncovered frames, mask persistence after departure and false masks across cuts. Tracking alone only follows previously identified objects. [Apple Vision tracking](https://developer.apple.com/documentation/vision/tracking-multiple-objects-or-rectangles-in-video) |
| 4. Tune compute placement | On the same M4 compare Core ML's current all-units scheduling against CPU/Neural Engine and CPU/GPU, with people/skin run concurrently and serially. Keep weights, inputs and thresholds fixed. | Record warmed inference, whole-file time and peak memory for each combination. Choose device-specific settings only after repeatable whole-file gains. [Apple async prediction and memory](https://developer.apple.com/videos/play/wwdc2023/10049/) |

The paired release numbers include the full movie pipeline on the named build Mac. Pixel-buffer pool savings, tracking accuracy and M4 throughput still require separate measurements.

### A video-specific model worth comparing

Robust Video Matting offers a MobileNetV3 Core ML model that estimates a human foreground matte and carries four tensors of temporal state between frames. Its published Core ML variants use fixed input dimensions. In a separate branch, fit a retained frame to one supported size, map the matte back to the original geometry, and clear the state at a shot change or new movie. Keep the existing skin-only detector for exposed-skin decisions. The model authors provide the input and output contract. [Robust Video Matting inference guide](https://github.com/PeterL1n/RobustVideoMatting/blob/master/documentation/inference.md#coreml)

Compare against Nano on the same output timestamps. Label hair and hands in motion, an occluded person returning, two people crossing, a person entering from the edge, and the first clear frames after a cut. Record missed subject pixels, background pixels painted, the longest run of exposed frames, peak memory and end-to-end time on the M4. Those measurements would justify adding another profile to the UI.
