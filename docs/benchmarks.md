# Verified release measurements

[v1.0.231](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.231) ran on **Apple M3** with Version 27.3 (Build 26C5056a).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 131.0 ms | 239.2 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 94.7 ms | 136.7 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 145.5 ms | 216.9 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 143.4 ms | 200.1 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 187.3 ms | 247.1 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 93.2 ms | 121.8 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 162.8 ms | 226.5 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 9.9 ms | 20.2 ms |
| Nano inference | 35 | 6.3 ms | 15.4 ms |
| Adult inputs · on | 20 | 58.0 ms | 78.6 ms |
| Adult inputs · off | 20 | 118.4 ms | 150.0 ms |
| Ordinary inputs · on | 15 | 107.2 ms | 149.4 ms |
| Ordinary inputs · off | 15 | 100.9 ms | 137.4 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 2.6 ms | 3.4 ms | 0.000 percentage points |
| FP16 comparison | 0.7 ms | 2.0 ms | 0.473 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 0.6 ms | 1.1 ms |
| Complete face analysis | 25 | 8.9 ms | 16.2 ms |
| Portrait, off | 25 | 113.8 ms | 503.9 ms |
| Portrait, on | 25 | 128.4 ms | 505.7 ms |
| Empty scene, off | 5 | 95.9 ms | 101.3 ms |
| Empty scene, on | 5 | 92.9 ms | 105.3 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.231/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.231/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 3279.8 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 1278.6 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 1210.7 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 642.3 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 570.7 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.231/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.231/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.231/benchmark.json)
