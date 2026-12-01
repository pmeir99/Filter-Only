"""Embed the pinned OpenCV 24x24 LBP stumps for the offline illustration pass."""
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

root = ET.parse(sys.argv[1]).find('cascade')
features = [list(map(int, f.findtext('rect').split())) for f in root.find('features')]
stumps, stages = [], []
for stage in root.find('stages'):
    for stump in stage.find('weakClassifiers'):
        left, right, feature, *masks = map(int, stump.findtext('internalNodes').split())
        assert (left, right) == (0, -1) and len(masks) == 8
        loc = ','.join(map(str, features[feature]))
        bits = ','.join(hex(v & 0xffffffff) for v in masks)
        values = ','.join(stump.findtext('leafValues').split())
        stumps.append('{' + loc + ',{' + bits + '},{' + values + '}}')
    stages.append('{%d,%s}' % (len(stumps), stage.findtext('stageThreshold')))
Path(sys.argv[2]).write_text('static const Stump stumps[]={' + ',\n'.join(stumps) +
                             '};\nstatic const Stage stages[]={' + ','.join(stages) + '};\n')
