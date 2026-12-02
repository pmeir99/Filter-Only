# Verified release measurements

[v1.0.228](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.228) ran on **Apple M3** with Version 27.3 (Build 26C5056a).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 52.3 ms | 88.3 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 53.2 ms | 83.6 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 64.4 ms | 89.0 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 59.6 ms | 83.3 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 81.2 ms | 105.0 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 54.1 ms | 79.9 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 78.9 ms | 103.0 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 7.5 ms | 24.4 ms |
| Nano inference | 35 | 3.4 ms | 4.2 ms |
| Adult inputs · on | 20 | 34.9 ms | 52.7 ms |
| Adult inputs · off | 20 | 61.1 ms | 68.3 ms |
| Ordinary inputs · on | 15 | 56.1 ms | 66.7 ms |
| Ordinary inputs · off | 15 | 48.2 ms | 60.3 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 2.8 ms | 4.6 ms | 0.000 percentage points |
| FP16 comparison | 0.7 ms | 0.9 ms | 0.473 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 0.4 ms | 0.5 ms |
| Complete face analysis | 25 | 5.2 ms | 9.4 ms |
| Portrait, off | 25 | 62.4 ms | 285.5 ms |
| Portrait, on | 25 | 65.2 ms | 301.2 ms |
| Empty scene, off | 5 | 57.0 ms | 61.2 ms |
| Empty scene, on | 5 | 54.1 ms | 66.1 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.228/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.228/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 743.3 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 423.8 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 491.1 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 361.3 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 270.3 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.228/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.228/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.228/benchmark.json)
