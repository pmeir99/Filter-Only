# Verified release measurements

[v1.0.152](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.152) ran on **Apple M1 (Virtual)** with Version 26.7.2 (Build 25G332).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 137.9 ms | 400.5 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 213.3 ms | 472.9 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 400.4 ms | 636.1 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 410.7 ms | 833.3 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 630.5 ms | 748.9 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 141.4 ms | 393.6 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 514.2 ms | 745.9 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 11.6 ms | 25.9 ms |
| Nano inference | 35 | 29.7 ms | 51.1 ms |
| Adult inputs · on | 20 | 65.4 ms | 112.2 ms |
| Adult inputs · off | 20 | 132.5 ms | 219.2 ms |
| Ordinary inputs · on | 15 | 131.1 ms | 1476.3 ms |
| Ordinary inputs · off | 15 | 123.5 ms | 171.2 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 10.6 ms | 15.0 ms | 0.000 percentage points |
| FP16 comparison | 6.1 ms | 10.4 ms | 4.207 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 1.8 ms | 4.8 ms |
| Complete face analysis | 25 | 21.5 ms | 45.4 ms |
| Portrait, off | 25 | 149.5 ms | 740.7 ms |
| Portrait, on | 25 | 191.3 ms | 778.4 ms |
| Empty scene, off | 5 | 145.4 ms | 199.4 ms |
| Empty scene, on | 5 | 169.6 ms | 219.7 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.152/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.152/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 2768.4 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 1381.2 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 2088.9 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 890.8 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 913.6 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.152/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.152/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.152/benchmark.json)
