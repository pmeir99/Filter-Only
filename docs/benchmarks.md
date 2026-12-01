# Verified release measurements

[v1.0.168](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.168) ran on **Apple M1 (Virtual)** with Version 26.7.2 (Build 25G332).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 143.7 ms | 406.5 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 219.4 ms | 399.5 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 326.4 ms | 813.5 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 462.1 ms | 1002.9 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 478.1 ms | 795.4 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 128.8 ms | 295.8 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 496.6 ms | 663.2 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 11.6 ms | 22.7 ms |
| Nano inference | 35 | 32.9 ms | 46.5 ms |
| Adult inputs · on | 20 | 65.9 ms | 93.4 ms |
| Adult inputs · off | 20 | 137.7 ms | 169.6 ms |
| Ordinary inputs · on | 15 | 138.7 ms | 195.6 ms |
| Ordinary inputs · off | 15 | 141.4 ms | 201.0 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 11.6 ms | 18.1 ms | 0.000 percentage points |
| FP16 comparison | 7.0 ms | 11.1 ms | 4.207 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 1.7 ms | 3.8 ms |
| Complete face analysis | 25 | 20.3 ms | 40.4 ms |
| Portrait, off | 25 | 178.6 ms | 648.1 ms |
| Portrait, on | 25 | 186.0 ms | 661.0 ms |
| Empty scene, off | 5 | 158.9 ms | 173.0 ms |
| Empty scene, on | 5 | 145.1 ms | 178.8 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.168/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.168/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 3276.2 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 1563.7 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 2612.9 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 1204.7 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 1343.3 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.168/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.168/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.168/benchmark.json)
