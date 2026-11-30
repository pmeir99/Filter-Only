# Verified release measurements

[v1.0.13](https://github.com/pmeir99/Filter-Only/releases/tag/v1.0.13) ran on **Apple M1 (Virtual)** with Version 27.0.1 (Build 26A434).

**19 of 19 gallery files** matched their expected decision under the default settings.

## Repeated still-image pass

| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| YOLO26 Nano | 8/8 | 0 | 0 | 0 | 108.9 ms | 453.7 ms |
| YOLO26 Small | 8/8 | 0 | 0 | 0 | 103.2 ms | 358.3 ms |
| Vision Fast | 8/8 | 0 | 0 | 0 | 85.5 ms | 306.9 ms |
| Proxy reference | 8/8 | 0 | 0 | 0 | 463.6 ms | 791.0 ms |

The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.

## Gallery differences

All gallery decisions matched the labels.

The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.

[File-by-file results](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.13/samples.json) · [Full comparison](https://github.com/pmeir99/Filter-Only/releases/download/v1.0.13/benchmark.json)
