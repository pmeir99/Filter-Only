# Verified release measurements

[v1.0.227](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.227) ran on **Apple M3** with Version 27.3 (Build 26C5056a).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 55.1 ms | 94.3 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 57.0 ms | 79.6 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 58.3 ms | 85.6 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 78.8 ms | 126.6 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 82.1 ms | 113.7 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 55.7 ms | 103.0 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 84.7 ms | 113.2 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 8.1 ms | 16.0 ms |
| Nano inference | 35 | 3.6 ms | 4.1 ms |
| Adult inputs · on | 20 | 32.9 ms | 43.5 ms |
| Adult inputs · off | 20 | 63.5 ms | 69.2 ms |
| Ordinary inputs · on | 15 | 59.3 ms | 108.0 ms |
| Ordinary inputs · off | 15 | 49.6 ms | 61.7 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 3.9 ms | 6.7 ms | 0.000 percentage points |
| FP16 comparison | 0.8 ms | 1.0 ms | 0.473 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 0.4 ms | 0.5 ms |
| Complete face analysis | 25 | 5.4 ms | 9.9 ms |
| Portrait, off | 25 | 72.2 ms | 303.2 ms |
| Portrait, on | 25 | 71.1 ms | 313.8 ms |
| Empty scene, off | 5 | 53.9 ms | 56.0 ms |
| Empty scene, on | 5 | 55.0 ms | 59.0 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.227/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.227/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 861.2 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 392.3 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 458.7 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 302.9 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 200.8 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.227/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.227/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.227/benchmark.json)
