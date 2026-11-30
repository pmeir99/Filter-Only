# Verified release measurements

[v1.0.108](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.108) ran on **Apple M1 (Virtual)** with Version 26.7.2 (Build 25G332).

**25 of 25 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **76/76** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 137.2 ms | 502.1 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 177.1 ms | 499.6 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 322.8 ms | 612.6 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 364.5 ms | 654.2 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 644.7 ms | 763.7 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 162.4 ms | 565.9 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 803.0 ms | 1193.9 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 10.0 ms | 23.4 ms |
| Nano inference | 35 | 29.9 ms | 46.9 ms |
| Adult inputs · on | 20 | 62.3 ms | 75.2 ms |
| Adult inputs · off | 20 | 121.5 ms | 157.8 ms |
| Ordinary inputs · on | 15 | 128.1 ms | 329.6 ms |
| Ordinary inputs · off | 15 | 126.1 ms | 162.7 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 11.3 ms | 17.2 ms | 0.000 percentage points |
| FP16 comparison | 7.9 ms | 12.4 ms | 4.207 percentage points |

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 3057.4 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 1475.5 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 2266.9 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 1051.1 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 1196.5 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.108/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.108/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.108/benchmark.json)
