#!/usr/bin/env python3
"""Writes cases.odtheme: OpenDash's own fixture for every case PR #12 showed
(two dials, four backgrounds, an own picture, a lock background, a mode badge
with a child, picture and poly elements), with plain shapes and pictures made
here. No artwork from the PR or anywhere else. Run from the repo root:
python3 -I test/theme_pack/fixtures/make_cases.py"""
import base64, json, math, struct, zlib


def png(w, h, px):
    raw = b''.join(b'\x00' + b''.join(bytes(px(x, y)) for x in range(w)) for y in range(h))
    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')


def wave(x, y, a, b):
    return (math.sin(x * a) + math.cos(y * b)) / 2


dusk = png(160, 96, lambda x, y: [int(10 + 8 * wave(x, y, .09, .13)), int(14 + 8 * wave(x, y, .07, .11)), int(30 + 12 * wave(x, y, .05, .17))])
dawn = png(160, 96, lambda x, y: [int(238 + 8 * wave(x, y, .09, .13)), int(234 + 8 * wave(x, y, .07, .11)), int(226 + 10 * wave(x, y, .05, .17))])
stone = png(160, 96, lambda x, y: [int(22 + 10 * wave(x, y, .21, .19))] * 3)
leaf = png(48, 96, lambda x, y: [40, int(110 + 60 * (1 - abs(x - 24) / 24)), 60] if abs(x - 24) < 24 * math.sin(math.pi * y / 96) else [20, 40, 24])


def asset(b):
    return {'type': 'image/png', 'data': base64.b64encode(b).decode()}


def r(kind, rect, **kw):
    return {'kind': kind, 'rect': rect, **kw}


full = json.load(open('test/theme_pack/fixtures/full.odtheme'))
pack = {
    'format': 1,
    'id': 'reference-cases',
    'version': 1,
    'name': 'Reference cases',
    'blurb': 'Every case a picture theme needs',
    'credits': {'author': 'OpenDash', 'license': 'CC0-1.0', 'note': 'Made by make_cases.py'},
    'appearance': 'both',
    'ownPicture': True,
    'palettes': full['palettes'],
    'assets': {'dusk': asset(dusk), 'dawn': asset(dawn), 'stone': asset(stone), 'leaf': asset(leaf)},
    'backgrounds': [
        # A light picture rarely holds the warning colour under the riding dim:
        # the day side keeps a gradient on the dash, and the picture on the lock.
        {'id': 'sky', 'name': 'Sky', 'dark': {'image': 'dusk'}, 'light': {'gradient': {'colors': ['inkLift', 'ink']}}},
        {'id': 'fade', 'name': 'Fade', 'gradient': {'colors': ['ink', 'inkLift']}},
        {'id': 'plain', 'name': 'Plain', 'color': 'ink'},
        {'id': 'night', 'name': 'Night sky', 'dark': {'image': 'dusk'}, 'light': {'color': 'inkLift'}},
    ],
    'host': {'statusStrip': 'top', 'quickControls': 'topPull', 'appsEntry': ['swipeUp', 'clusterKey'], 'telltales': 'belowStatus', 'nav': 'cluster', 'shade': {'radius': 16}},
    'dash': {'elements': [
        r('image', [20, 300, 70, 300], asset='leaf', fit='cover'),
        r('shape', [110, 190, 60, 46], shape='poly', points=[[0, 46], [30, 0], [60, 46]], fill='slate'),
        r('shape', [410, 190, 60, 46], shape='poly', points=[[0, 46], [30, 0], [60, 46]], fill='slate'),
        r('shape', [1190, 300, 60, 100], shape='poly', points=[[30, 0], [60, 50], [30, 100], [0, 50]], fill='ring'),
        r('arc', [124, 240, 360, 360], bind='hero.dial', track='slate', fill='accent', thickness=18, start=135, sweep=270, entrance='sweep'),
        r('readout', [180, 350, 220, 130], bind='hero.text', size=110, weight=600, color='bone', align='center'),
        r('readout', [210, 490, 160, 34], bind='hero.unit', size=26, color='ash', align='center'),
        r('arc', [810, 240, 360, 360], bind='power.fraction', track='slate', fill='accent', thickness=18, start=135, sweep=270),
        r('readout', [880, 360, 220, 80], bind='power.kw', size=56, color='bone', align='center'),
        r('label', [940, 450, 100, 30], text='kW', size=22, color='ash', align='center'),
        r('control', [540, 260, 200, 90], name='modeBadge', style={'fill': 'inkLift', 'border': 'slate', 'radius': 20}, child=[
            r('shape', [10, 0, 30, 18], shape='poly', points=[[0, 18], [15, 0], [30, 18]], fill='slate'),
            r('shape', [160, 0, 30, 18], shape='poly', points=[[0, 18], [15, 0], [30, 18]], fill='slate'),
            r('readout', [0, 20, 200, 60], bind='mode.label', size=30, weight=600, color='mode', align='center'),
        ]),
        r('readout', [560, 370, 160, 64], bind='battery.soc', size=48, color='bone', align='center'),
        r('label', [560, 440, 160, 28], text='Battery', size=20, color='ash', align='center'),
        r('segments', [560, 476, 160, 20], bind='battery.level', track='slate', fill='accent', fillByLevel=True, count=8),
        r('readout', [540, 508, 120, 50], bind='range.value', size=40, color='bone', align='right'),
        r('readout', [664, 518, 70, 30], bind='range.unit', size=22, color='ash'),
        r('bar', [560, 572, 160, 14], bind='power.fraction', track='slate', fill='accent'),
        r('readout', [40, 120, 220, 48], bind='clock', size=30, color='bone'),
        r('control', [300, 184, 56, 56], name='turnArrow', when='navActive'),
        r('readout', [372, 188, 196, 48], bind='nav.distance', size=32, color='bone', when='navActive'),
        r('control', [592, 176, 80, 80], name='navClose', when='navActive'),
        r('readout', [860, 120, 380, 36], bind='media.title', size=26, color='bone', when='mediaHasTrack'),
        r('control', [900, 158, 256, 80], name='mediaTransport', when='mediaHasTrack'),
        r('control', [40, 676, 140, 80], name='trunkKey', when='navIdle'),
        r('control', [200, 676, 140, 80], name='appsKey', when='navIdle'),
        r('control', [360, 676, 180, 80], name='shortcutKey', when='navIdle'),
        r('control', [740, 676, 260, 80], name='trip', when='navIdle',
          figure=[r('readout', [0, 0, 180, 80], bind='trip.value', size=30, color='bone')],
          reset=[r('label', [180, 0, 80, 80], text='Reset', size=20, color='ash', align='center')]),
        r('control', [1020, 676, 220, 80], name='temps', when='navIdle', child=[r('readout', [0, 0, 220, 80], bind='temps.text', size=30, color='bone', align='center')]),
    ]},
    'charging': [
        r('readout', [440, 220, 400, 160], bind='charging.soc', size=120, color='bone', align='center'),
        r('readout', [340, 400, 600, 40], bind='charging.status', size=26, color='ash', align='center'),
        r('bar', [440, 460, 400, 16], bind='charging.level', track='slate', fill='charging'),
        r('readout', [440, 500, 400, 40], bind='charging.fullAt', size=26, color='bone', align='center'),
        r('control', [100, 560, 140, 80], name='trunkKey'),
        r('control', [980, 560, 200, 80], name='chargeLimitKey', child=[r('label', [0, 0, 200, 80], text='Limit', size=24, color='bone', align='center')]),
    ],
    'lock': {
        'background': {'dark': {'image': 'stone'}, 'light': {'image': 'dawn'}},
        'elements': [
            r('readout', [0, 0, 560, 96], bind='lock.time', size=72, color='bone'),
            r('readout', [0, 104, 560, 40], bind='lock.date', size=26, color='ash'),
            r('readout', [0, 180, 200, 60], bind='lock.soc', size=40, color='bone'),
            r('readout', [220, 180, 160, 60], bind='lock.range', size=40, color='bone'),
            r('readout', [384, 196, 60, 34], bind='lock.unit', size=22, color='ash'),
            r('segments', [0, 260, 400, 20], bind='lock.level', track='slate', fill='bone', fillByLevel=True, count=10),
        ],
    },
}
with open('test/theme_pack/fixtures/cases.odtheme', 'w') as f:
    json.dump(pack, f, indent=1)
