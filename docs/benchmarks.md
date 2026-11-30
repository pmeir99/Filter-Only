# Verified release measurements

[v1.0.29](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.29) ran on **Apple M1 (Virtual)** with Version 27.0.1 (Build 26A434).

**22 of 22 gallery files** matched their expected decision under the default settings.
The multi-frame controls matched **21/21** expected frame or page decisions.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 113.3 ms | 545.6 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 151.6 ms | 578.2 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 122.6 ms | 629.5 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 760.6 ms | 1097.2 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.29/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.29/benchmark.json)
