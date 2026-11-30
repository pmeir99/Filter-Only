"""Write the GitHub benchmark page from the verified release's own artifacts."""
import json
from pathlib import Path
import re
import sys

tag, directory = sys.argv[1], Path(sys.argv[2])
if not re.fullmatch(r'v1\.0\.\d+', tag):
    raise ValueError('Invalid release tag')
samples = json.loads((directory/'samples.json').read_text())
rows = json.loads((directory/'benchmark.json').read_text())
if not samples or not rows:
    raise ValueError('Missing release measurements')
misses = [s for s in samples if s['decision'] != s['expected']]
frames = [v for v in samples if v.get('expectedFrames')]
count = sum(len(v['expectedFrames']) for v in frames)
passed = count-sum(len(v.get('mismatchedFrames') or []) for v in frames)
base = 'https://github.com/pmeir99/Filter-Only/releases'
lines = ['# Verified release measurements', '', f"[{tag}]({base}/tag/{tag}) ran on **{samples[0]['hardware']}** with {samples[0]['os']}.",
         '',f"**{len(samples)-len(misses)} of {len(samples)} gallery files** matched their expected decision under the default settings.",
         f'The multi-frame controls matched **{passed}/{count}** expected frame or page decisions.' if count else '', '', '## Repeated still-image pass', '', '| People profile with skin detection | Matches | Misses | False masks | Failures | Median | p95 |',
         '| --- | ---: | ---: | ---: | ---: | ---: | ---: |']
for r in rows:
    if r['pass'] == 'Repeat':
        lines.append(f"| {r['profile']} | {r['expectedMatches']}/{r['files']} | {r['missed']} | {r['falseMasks']} | {r['errors']} | {r['medianMS']:.1f} ms | {r['p95MS']:.1f} ms |")
lines += ['', 'The sample set includes two different skin tones, an isolated hand, an 88 px thumbnail and clear controls. Each file is scanned independently. Median and p95 are nearest-rank percentiles over eight files. The app can repeat this comparison on the target Mac.',
          '', '## Gallery differences', '']
lines += ([f"- {s['file']} expected **{s['expected']}** and produced **{s['decision']}**." for s in misses] or ['All gallery decisions matched the labels.'])
protection_report = directory / 'protection-benchmark.json'
if protection_report.is_file():
    timing = json.loads(protection_report.read_text())
    lines += ['', '## Adult-content screening', '',
              'Five warm passes on four fine-art nudity controls (two photographs and two paintings) and three ordinary controls. End-to-end times include import, the selected Nano person filter where applicable, previews and output. The adult check includes input preparation. Nano inference is the model call alone.',
              '', '| Measurement | Observations | Median | p95 |', '| --- | ---: | ---: | ---: |']
    for field, title in [('adultCheck', 'Adult check'), ('nanoInference', 'Nano inference'),
                         ('adultOn', 'Adult inputs · on'), ('adultOff', 'Adult inputs · off'),
                         ('ordinaryOn', 'Ordinary inputs · on'), ('ordinaryOff', 'Ordinary inputs · off')]:
        t = timing[field]
        lines.append(f"| {title} | {t['count']} | {t['medianMS']:.1f} ms | {t['p95MS']:.1f} ms |")
precision_report = directory / 'classifier-precision.json'
if precision_report.is_file():
    precision = json.loads(precision_report.read_text())
    lines += ['', 'The release build also timed 50 warm Core ML calls per precision on ten source images. These calls use pre-sized inputs in the Python Core ML harness. The native app timings above include its own preprocessing.',
              '', '| Classifier precision | Median call | p95 | Maximum class-probability error against source |',
              '| --- | ---: | ---: | ---: |']
    for name in ['FP32', 'FP16']:
        row = precision[name]
        label = 'FP32 (shipped)' if name == 'FP32' else 'FP16 comparison'
        lines.append(f"| {label} | {row['medianMS']:.1f} ms | {row['p95MS']:.1f} ms | {100 * row['maxProbabilityError']:.3f} percentage points |")
details_report = directory / 'person-details-benchmark.json'
if details_report.is_file():
    details = json.loads(details_report.read_text())
    lines += ['', '## Person details (Beta)', '',
              'Five warm passes alternated enabled and disabled scans. End-to-end measurements include import, filtering, preview and export. Face-model timing covers one 128 px face. Complete analysis also includes face localization, crop preparation and matching.',
              '', '| Measurement | Observations | Median | p95 |', '| --- | ---: | ---: | ---: |']
    for key, label in [('inference', 'Face model'), ('analysis', 'Complete face analysis'),
                       ('faceOff', 'Portrait, off'), ('faceOn', 'Portrait, on'),
                       ('clearOff', 'Empty scene, off'), ('clearOn', 'Empty scene, on')]:
        row = details['timings'][key]
        lines.append(f"| {label} | {row['count']} | {row['medianMS']:.1f} ms | {row['p95MS']:.1f} ms |")
    lines += ['', '| Historical portrait | Age group returned | Appearance returned |', '| --- | --- | --- |']
    for case in details['observations']:
        lines.append(f"| {case['control']} | {case['ageGroup']} | {case['presentation']} |")
    lines += ['', 'These portraits check integration. Population accuracy and performance near the age boundary require a broader, independently labeled evaluation.']
    lines += ['', f"[Age and appearance measurements]({base}/download/{tag}/person-details-benchmark.json) · [Offline web samples and frame results]({base}/download/{tag}/web-media.json)"]
video_report = directory / 'video-benchmark.json'
if video_report.is_file():
    video = json.loads(video_report.read_text())
    lines += ['', '## Video filtration', '',
              'The packaged app scanned labeled movies and reopened each export to check its pictures, timestamps and audio. Elapsed time is one end-to-end run per row on the Mac identified above.',
              '', '| Clip | People model with skin | Mode | Source → inspected | Masked | Frame mismatches | Elapsed |',
              '| --- | --- | --- | ---: | ---: | ---: | ---: |']
    for s in video:
        mode = '30 fps cap' if s['video']['limitedTo30FPS'] else 'Full rate'
        lines.append(f"| {s['file']} | {s['settings']['profile']} | {mode} | {s['video']['sourceFrames']} → {s['frames']} | {s['maskedFrames']} | {len(s['mismatchedFrames'])} | {s['totalMS']:.1f} ms |")
    lines += ['', f"[Video measurements and stage times]({base}/download/{tag}/video-benchmark.json) · [Fixture design and interpretation](video.md)"]
lines += ['', 'The counts describe these fixtures. They do not establish a general accuracy rate or a latency bound for other hardware or images.',
          '',f"[File-by-file results]({base}/download/{tag}/samples.json) · [Full comparison]({base}/download/{tag}/benchmark.json)", '']
print('\n'.join(lines),end='')
