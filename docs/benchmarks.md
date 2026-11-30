# Verified release measurements

[v1.0.48](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.48) ran on **Apple M1 (Virtual)** with Version 27.0.1 (Build 26A434).

**25 of 25 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **76/76** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 114.2 ms | 506.7 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 180.3 ms | 723.5 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 127.2 ms | 543.2 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 609.0 ms | 1039.2 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

## Video filtration

The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.

| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| motion-60.mp4 | YOLO26 Nano | Full rate | 24 → 24 | 8 | 0 | 2109.3 ms |
| motion-60.mp4 | YOLO26 Nano | 30 fps cap | 24 → 12 | 4 | 0 | 1116.2 ms |
| motion-60.mp4 | YOLO26 Small | 30 fps cap | 24 → 12 | 4 | 0 | 1648.3 ms |
| burst-120.webm | YOLO26 Nano | 30 fps cap | 24 → 6 | 0 | 0 | 724.0 ms |
| variable-rate.mp4 | YOLO26 Nano | 30 fps cap | 7 → 5 | 2 | 0 | 786.1 ms |

[Video measurements and stage times](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.48/video-benchmark.json) · [Fixture design and interpretation](video.md)

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.48/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.48/benchmark.json)
