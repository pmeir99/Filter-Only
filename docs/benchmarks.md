# Verified release measurements

[v1.0.25](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.25) ran on **Apple M1 (Virtual)** with Version 15.8.2 (Build 24H232).

**22 of 22 gallery files** matched their expected decision under the default settings.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 107.6 ms | 375.7 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 185.0 ms | 452.4 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 110.6 ms | 421.8 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 842.6 ms | 1127.6 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.25/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.25/benchmark.json)
