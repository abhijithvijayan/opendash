#!/usr/bin/env python3
"""Writes strip.odtheme from full.odtheme: the case PR #16 showed, with core's
options it asked for (the strip along the bottom, clear, with battery and range
in its slots and the trunk there on the charging face; the centred lock in one
of the pack's palettes). Run from the repo root:
python3 -I test/theme_pack/fixtures/make_strip.py"""
import json

with open('test/theme_pack/fixtures/full.odtheme') as f:
    j = json.load(f)

j['id'] = 'dusk-strip'
j['name'] = 'Dusk strip'
j['host'] = {
    'statusStrip': 'bottom',
    'quickControls': 'rightEdge',
    'appsEntry': ['swipeUp', 'clusterKey'],
    'strip': {
        'clear': True,
        'onCharging': True,
        'slots': {
            'leading': [{'kind': 'readout', 'bind': 'battery.soc', 'rect': [0, 8, 200, 56], 'size': 40, 'color': 'bone'}],
            'centre': [
                {'kind': 'readout', 'bind': 'range.value', 'rect': [0, 8, 140, 56], 'size': 40, 'color': 'bone'},
                {'kind': 'control', 'name': 'trunkKey', 'rect': [216, 0, 96, 72], 'when': 'charging'},
            ],
        },
    },
    'lock': {'layout': 'centre', 'palette': 'night'},
}
elements = j['dash']['elements']
# A clear strip needs a still ground: no art, and nothing drawn under it.
elements[:] = [e for e in elements if e['kind'] != 'art' and not (e['kind'] in ('shape', 'image') and e['rect'][1] + e['rect'][3] > 696)]
for e in elements:
    if e['kind'] == 'pages' or e.get('name') == 'trip':
        e['rect'][0] = 936
    if e.get('name') == 'temps':
        # Keep the core fallback Trunk key's left gutter clear.
        e['rect'][0] = 120
j['charging'] = [e for e in j['charging'] if e.get('name') != 'trunkKey']
j['lock']['elements'] = [
    {'kind': 'readout', 'bind': 'lock.time', 'rect': [0, 0, 400, 80], 'size': 56, 'color': 'bone'},
    {'kind': 'readout', 'bind': 'lock.soc', 'rect': [800, 0, 200, 80], 'size': 48, 'color': 'bone'},
]

with open('test/theme_pack/fixtures/strip.odtheme', 'w') as f:
    json.dump(j, f, indent=1)
