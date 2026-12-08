# Verified release measurements

[v1.0.241](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.241) ran on **Apple M3** with Version 27.3 (Build 26C5056a).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 59.4 ms | 94.0 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 58.3 ms | 82.2 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 68.5 ms | 89.5 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 63.7 ms | 90.2 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 86.7 ms | 178.5 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 55.2 ms | 80.4 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 97.3 ms | 129.6 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 8.2 ms | 21.2 ms |
| Nano inference | 35 | 4.2 ms | 6.2 ms |
| Adult inputs · on | 20 | 47.7 ms | 61.8 ms |
| Adult inputs · off | 20 | 93.8 ms | 143.8 ms |
| Ordinary inputs · on | 15 | 77.0 ms | 104.8 ms |
| Ordinary inputs · off | 15 | 74.6 ms | 96.2 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 5.3 ms | 8.5 ms | 0.000 percentage points |
| FP16 comparison | 0.9 ms | 1.4 ms | 0.473 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 0.6 ms | 1.0 ms |
| Complete face analysis | 25 | 7.5 ms | 13.0 ms |
| Portrait, off | 25 | 98.7 ms | 476.1 ms |
| Portrait, on | 25 | 103.1 ms | 466.8 ms |
| Empty scene, off | 5 | 79.0 ms | 123.3 ms |
| Empty scene, on | 5 | 78.2 ms | 120.2 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.241/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.241/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 750.8 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 424.9 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 504.1 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 334.2 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 233.8 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.241/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.241/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.241/benchmark.json)
