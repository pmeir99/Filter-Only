# Verified release measurements

[v1.0.21](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.21) ran on **Apple M1 (Virtual)** with Version 15.8.2 (Build 24H232).

**21 of 21 gallery files** matched their expected decision under the default settings.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 107.7 ms | 394.1 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 179.7 ms | 453.7 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 129.1 ms | 382.9 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 1167.7 ms | 1460.0 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.21/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.21/benchmark.json)
