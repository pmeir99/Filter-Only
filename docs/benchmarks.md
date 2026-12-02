# Verified release measurements

[v1.0.232](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.232) ran on **Apple M3** with Version 27.3 (Build 26C5056a).

**43 of 43 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **123/123** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 66.5 ms | 124.5 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 68.8 ms | 101.3 ms |
| YOLO26 Medium | 8/8 | 0 | 0 | 0 | 103.6 ms | 150.8 ms |
| YOLO26 Large | 8/8 | 0 | 0 | 0 | 92.0 ms | 122.4 ms |
| YOLO26 Extra Large | 8/8 | 0 | 0 | 0 | 117.8 ms | 146.9 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 84.9 ms | 109.3 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 143.1 ms | 187.0 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Adult-content screening

Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Adult check | 35 | 7.8 ms | 15.2 ms |
| Nano inference | 35 | 3.9 ms | 9.2 ms |
| Adult inputs · on | 20 | 40.7 ms | 55.2 ms |
| Adult inputs · off | 20 | 80.1 ms | 92.7 ms |
| Ordinary inputs · on | 15 | 69.5 ms | 83.6 ms |
| Ordinary inputs · off | 15 | 65.2 ms | 78.4 ms |

The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.

| Classifier precision | Median call | p95 | Maximum class-probability error against source |
| --- | ---: | ---: | ---: |
| FP32 (shipped) | 2.8 ms | 3.7 ms | 0.000 percentage points |
| FP16 comparison | 0.8 ms | 2.5 ms | 0.473 percentage points |

## Person details (Beta)

Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.

| Measurement | Observations | Median | p95 |
| --- | ---: | ---: | ---: |
| Face model | 25 | 0.8 ms | 7.3 ms |
| Complete face analysis | 25 | 11.2 ms | 34.7 ms |
| Portrait, off | 25 | 181.3 ms | 752.1 ms |
| Portrait, on | 25 | 195.6 ms | 943.0 ms |
| Empty scene, off | 5 | 103.0 ms | 338.2 ms |
| Empty scene, on | 5 | 104.9 ms | 321.4 ms |

| Historical portrait | Age group returned | Appearance returned |
| --- | --- | --- |
| Eileen Collins | Adult | Female |
| Mae Jemison | Adult | Unknown |
| Buzz Aldrin | Adult | Male |
| Shirley Temple, 1937 | Child | Female |
| Albert Einstein, age 5 | Child | Male |

These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.

[Age and appearance measurements](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.232/person-details-benchmark.json) · [Offline web samples and frame results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.232/web-media.json)

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 1024.6 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 595.8 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 587.8 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 419.6 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 374.8 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.232/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.232/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.232/benchmark.json)
