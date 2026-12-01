# Verified release measurements

[v1.0.160](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.160) ran on **Apple M1 (Virtual)** with Version 15.8.2 (Build 24H232).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 233.7 ms | 547.7 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 327.3 ms | 802.8 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 731.1 ms | 1132.9 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 808.2 ms | 1227.9 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 1676.4 ms | 1916.8 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 290.7 ms | 650.1 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 1530.8 ms | 1957.0 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 22.2 ms | 39.7 ms |
| Nano inference | 35 | 59.2 ms | 89.1 ms |
| Adult inputs · on | 20 | 69.6 ms | 83.5 ms |
| Adult inputs · off | 20 | 156.0 ms | 207.8 ms |
| Ordinary inputs · on | 15 | 180.0 ms | 309.2 ms |
| Ordinary inputs · off | 15 | 154.1 ms | 251.5 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 23.2 ms | 32.4 ms | 0.000 percentage points |
| FP16 comparison | 16.9 ms | 22.5 ms | 1.522 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 3.5 ms | 5.3 ms |
| Complete face analysis | 25 | 35.5 ms | 50.7 ms |
| Portrait, off | 25 | 236.5 ms | 709.5 ms |
| Portrait, on | 25 | 256.4 ms | 842.6 ms |
| Empty scene, off | 5 | 234.9 ms | 279.1 ms |
| Empty scene, on | 5 | 234.2 ms | 261.4 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.160/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.160/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 5453.1 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 2989.7 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 5067.1 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 1852.5 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 1911.2 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.160/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.160/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.160/benchmark.json)
