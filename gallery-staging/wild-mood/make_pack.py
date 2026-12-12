#!/usr/bin/env python3
"""Wild Mood (PR #16 at a0ae1dc) as a format 1 theme pack, version 7.

    python3 -I gallery-staging/wild-mood/make_pack.py

writes gallery-staging/wild-mood/wild-mood.odtheme from this layout and the
pictures beside it (pictures/, see make_pictures.sh). The gallery's
packs/wild-mood/pack.json is the same pack with its pictures as files.
"""
import base64
import json
import math
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
OUT = HERE / 'wild-mood.odtheme'
F = 'Archivo'


def r(*v):
    return [round(x, 1) for x in v]


def text(bind, rect, size, color='bone', weight=600, align='left', **kw):
    e = {'kind': 'readout', 'bind': bind, 'rect': r(*rect), 'size': size, 'family': F,
         'weight': weight, 'color': color, 'align': align, 'lineHeight': 1.12}
    e.update(kw)
    return e


def label(t, rect, size=20, color='ash', weight=500, align='left', **kw):
    e = {'kind': 'label', 'text': t, 'rect': r(*rect), 'size': size, 'family': F,
         'weight': weight, 'color': color, 'align': align, 'lineHeight': 1.12}
    e.update(kw)
    return e


def shape(kind, rect, **kw):
    e = {'kind': 'shape', 'shape': kind, 'rect': r(*rect)}
    e.update(kw)
    return e


def unit(t=None, bind=None, size=35, color='bone', weight=600, space=True, **kw):
    e = {'size': size, 'color': color, 'weight': weight, 'space': space}
    if bind:
        e['bind'] = bind
    else:
        e['text'] = t
    e.update(kw)
    return e


# ---------------------------------------------------------------- icons
# Drawn in the PR's 40-unit icon box, placed at (x, y) at [s] px a unit.

def motor_icon(x, y, s=1.0, ink='brand', tint='tile'):
    def b(l, t, w, h):
        return (x + l * s, y + t * s, w * s, h * s)
    return [
        shape('poly', b(1.5, 10.5, 8, 21), fill=ink,
              points=[[r(p * s)[0], r(q * s)[0]] for p, q in [(6.5, 0.5), (2.5, 2), (0.5, 6), (0.5, 15), (2.5, 19), (6.5, 20)]]),
        shape('rrect', b(9.5, 10, 21.5, 21), fill=ink, radius=3 * s),
        shape('rrect', b(32.5, 15, 6.5, 11), fill=ink, radius=1 * s),
        shape('rrect', b(10, 30, 6, 5), fill=ink, radius=1 * s),
        shape('rrect', b(24.5, 30, 6, 5), fill=ink, radius=1 * s),
        shape('rect', b(13, 15.5, 14, 1.8), fill=tint),
        shape('rect', b(13, 20, 14, 1.8), fill=tint),
        shape('rect', b(13, 24.5, 14, 1.8), fill=tint),
    ]


def battery_icon(x, y, s=1.0, ink='brand'):
    def b(l, t, w, h):
        return (x + l * s, y + t * s, w * s, h * s)
    bolt = [(20, 12.8), (13.2, 21.5), (18, 21.5), (16.3, 27.2), (23, 18.3), (18.5, 18.3)]
    return [
        shape('rrect', b(2.5, 10, 30.5, 20), stroke=ink, strokeWidth=round(2.1 * s, 1), radius=4 * s),
        shape('rrect', b(35, 15.5, 4, 9), fill=ink, radius=2 * s),
        shape('poly', b(13, 12.6, 10.2, 14.8), fill=ink,
              points=[[round((p - 13) * s, 1), round((q - 12.6) * s, 1)] for p, q in bolt]),
    ]


def route_icon(x, y, s=1.0, ink='brand'):
    def b(l, t, w, h):
        return (x + l * s, y + t * s, w * s, h * s)
    return [
        shape('circle', b(25, 5, 10, 10), stroke=ink, strokeWidth=round(3 * s, 1)),
        shape('circle', b(5, 25, 10, 10), stroke=ink, strokeWidth=round(3 * s, 1)),
        shape('poly', b(9, 9, 22, 22), stroke=ink, strokeWidth=round(3 * s, 1),
              points=[[round(p * s, 1), round(q * s, 1)] for p, q in [(17, 1), (6, 1), (2, 5), (6, 10), (16, 11), (20, 16), (16, 21), (4, 21)]]),
    ]


def gauge_icon(x, y, s=1.0, ink='brand'):
    def b(l, t, w, h):
        return (x + l * s, y + t * s, w * s, h * s)
    return [
        shape('circle', b(4, 6, 32, 32), stroke=ink, strokeWidth=round(3.2 * s, 1)),
        shape('poly', b(17, 13, 13, 13), fill=ink,
              points=[[round(p * s, 1), round(q * s, 1)] for p, q in [(12.5, 0), (5.5, 12.5), (0, 9)]]),
    ]


def clock_icon(x, y, s=1.0, ink='brand'):
    def b(l, t, w, h):
        return (x + l * s, y + t * s, w * s, h * s)
    return [
        shape('circle', b(5.5, 5.5, 29, 29), stroke=ink, strokeWidth=round(3 * s, 1)),
        shape('poly', b(18.8, 12, 8.4, 14.4), stroke=ink, strokeWidth=round(2.5 * s, 1),
              points=[[round(p * s, 1), round(q * s, 1)] for p, q in [(1.2, 0), (1.2, 9), (7.2, 13)]]),
    ]


def charge_battery_icon(x, y, s=1.0, ink='brand'):
    def b(l, t, w, h):
        return (x + l * s, y + t * s, w * s, h * s)
    return [
        shape('rrect', b(1, 11, 32, 18), fill=ink, radius=4 * s),
        shape('rrect', b(35, 16, 4, 8), fill=ink, radius=2 * s),
    ]


TILE = 54
TILE_GAP = 14


def tile(x, y):
    return shape('rrect', (x, y, TILE, TILE), fill='tile', radius=13)


def icon_at(fn, tx, ty):
    return fn(tx + 7, ty + 7, 1.0)


# ---------------------------------------------------------------- pages
# Page coordinates: 320 wide, 244 of content over core's 80 px row of dots.
PAGE_W, PAGE_H = 320, 244 + 80


def page_temperatures():
    tx, row1, row2 = 79, 44, 134
    out = [tile(tx, row1 + 6), *icon_at(motor_icon, tx, row1 + 6),
           shape('rect', (89, 121, 141, 2), fill='slate', radius=1),
           tile(tx, row2 + 6), *icon_at(battery_icon, tx, row2 + 6)]
    vx = tx + TILE + TILE_GAP
    out.append({'kind': 'control', 'name': 'temps', 'rect': r(vx, row1, 140, row2 + 66 - row1),
                'child': [
                    text('temps.motor', (0, 0, 140, 39), 35, suffix=unit(bind='temps.unit', space=False)),
                    label('MOTOR', (0, 43, 140, 23)),
                    text('temps.pack', (0, row2 - row1, 140, 39), 35, suffix=unit(bind='temps.unit', space=False)),
                    label('BATTERY', (0, row2 - row1 + 43, 140, 23)),
                ]})
    return out


def meter(bind, value, label_el, unit_text, regen=False):
    cx, top = 160, 43.5
    pivot = top + 63 - 4
    pts = [[round(50 + 48 * math.cos(math.pi * (1 + i / 16)), 1), round(50 + 48 * math.sin(math.pi * (1 + i / 16)), 1)]
           for i in range(17)]
    arc = {'kind': 'path', 'bind': bind, 'rect': r(cx - 50, pivot - 50, 100, 52), 'track': 'slate',
           'fill': 'brand', 'thickness': 3, 'points': pts}
    bar = {'kind': 'bar', 'bind': bind, 'rect': r(cx - 112, top + 63 + 44 + 6 + 6, 224, 8), 'track': 'slate',
           'fill': 'brand', 'thickness': 8}
    if regen:
        bar['regenFill'] = 'normal'
    return [
        arc,
        text(value, (cx - 120, top + 63, 240, 44), 39, weight=800, align='center',
             suffix=unit(unit_text, size=39, weight=800)),
        bar,
        label_el(cx - 120, top + 63 + 44 + 6 + 20),
    ]


def page_torque():
    return meter('motor.torqueFraction', 'motor.torque',
                 lambda x, y: label('TORQUE', (x, y, 240, 24), size=21, weight=600, align='center'), 'Nm')


def page_power():
    return meter('power.fraction', 'power.kw',
                 lambda x, y: text('power.word', (x, y, 240, 24), 21, color='ash', align='center',
                                   suffix={'bind': 'power.limitedWord', 'size': 21, 'color': 'ash', 'space': True}),
                 'kW', regen=True)


def page_music():
    cx = 160
    note = [
        shape('circle', (cx - 10, 50, 13, 11), fill='brand'),
        shape('rect', (cx + 0.5, 25, 3, 31), fill='brand'),
        shape('poly', (cx + 0.5, 25, 11, 12), fill='brand', points=[[0, 0], [11, 4], [11, 12], [0, 8]]),
    ]
    return [
        shape('rrect', (cx - 32, 8, 64, 64), fill='inkLift', radius=10),
        *note,
        text('media.title', (30, 80, 260, 28), 24, align='center', when='mediaHasTrack'),
        text('media.subtitle', (30, 108, 260, 23), 20, color='ash', weight=600, align='center', when='mediaHasTrack'),
        {'kind': 'bar', 'bind': 'media.progress', 'rect': r(cx - 112, 140, 224, 8), 'track': 'slate',
         'fill': 'bone', 'thickness': 8},
        {'kind': 'control', 'name': 'mediaTransport', 'rect': r(cx - 128, 156, 256, 80),
         'style': {'foreground': 'bone', 'radius': 26,
                   'primary': {'fill': 'bone', 'foreground': 'ink', 'radius': 26}}},
    ]


def page_trip():
    tx, row1, row2 = 35, 43, 134
    vx = tx + TILE + TILE_GAP
    return [
        tile(tx, row1 + 6.5), *icon_at(route_icon, tx, row1 + 6.5),
        shape('rect', (60, 122, 200, 2), fill='slate', radius=1),
        tile(tx, row2 + 6.5), *icon_at(gauge_icon, tx, row2 + 6.5),
        {'kind': 'control', 'name': 'trip', 'rect': r(vx, row1, 215, 67), 'style': {'flow': 'left'},
         'figure': [
             text('trip.value', (0, 0, 190, 40), 32, suffix=unit(bind='trip.unit', size=32)),
             text('trip.word', (0, 44, 190, 23), 20, color='ash', weight=500),
         ],
         'reset': [{'kind': 'glyph', 'name': 'reset', 'rect': [0, 0, 22, 22], 'color': 'ash'}]},
        text('ride.odo', (vx, row2, 190, 40), 35, shrink=True, suffix=unit(bind='ride.unit')),
        label('ODOMETER', (vx, row2 + 44, 190, 23)),
    ]


def pages(pid, x, y, entries):
    makers = {'temperatures': page_temperatures, 'music': page_music, 'power': page_power,
              'torque': page_torque, 'trip': page_trip}
    e = {'kind': 'pages', 'id': pid, 'rect': r(x, y, PAGE_W, PAGE_H),
         'dot': {'active': 'brand', 'idle': 'slate'},
         'names': entries, 'children': [makers[n]() for n in entries]}
    if 'trip' in entries:
        e['trip'] = entries.index('trip')
    return e


# ---------------------------------------------------------------- dash
HERO_Y = 368                    # the PR's 326, under core's top strip
PANEL_Y = 379 - 122             # the PR's side panels, as far under the hero
FOOT_Y = 666                    # a row of keys clear of core's Apps handle


def footer(face):
    y = FOOT_Y + 40
    out = [
        shape('rrect', (56, y - 11, 34, 22), stroke='brand', strokeWidth=2.5, radius=5),
        shape('rrect', (91, y - 5, 4, 10), fill='brand', radius=1.5),
        {'kind': 'bar', 'bind': 'battery.level', 'rect': [60.5, y - 6.5, 25, 13], 'fillByLevel': True, 'fill': 'brand',
         'thickness': 13},
        text('battery.soc', (104, y - 22, 150, 44), 29, valign='center'),
    ]
    return out


def trunk(rect):
    return {'kind': 'control', 'name': 'trunkKey', 'rect': r(*rect),
            'style': {'fill': 'cream', 'foreground': 'trunkInk', 'radius': 30, 'labelSize': 24}}


def veil(rect, fill='ground', when=None):
    # The ground the text really stands on, where the picture over it is
    # clear: core's picture check reads clear pixels as black.
    e = shape('rect', rect, fill=fill)
    if when:
        e['when'] = when
    return e


SPEED = (490, 232, 300, 166)
UNIT = (540, HERO_Y + 32, 200, 34)
WORD = (540, HERO_Y + 68, 200, 30)
dash = [
    {'kind': 'image', 'asset': 'ride', 'rect': r(640 - 324, HERO_Y - 292.5, 648, 585), 'fit': 'contain'},
    veil(SPEED), veil(UNIT), veil(WORD),
    text('hero.text', SPEED, 165, align='center', lineHeight=1.0, valign='center'),
    text('hero.unit', UNIT, 30, color='ash', align='center'),
    text('hero.word', WORD, 25, align='center'),
    *footer('dash'),
    {'kind': 'control', 'name': 'modeBadge', 'rect': r(520, FOOT_Y, 240, 80),
     'child': [text('mode.label', (0, 18, 240, 44), 31, align='center', valign='center')]},
    trunk((1028, FOOT_Y, 196, 80)),
    pages('wild-mood-left', 182 - 160, PANEL_Y, ['temperatures', 'music', 'power', 'torque']),
    pages('wild-mood-data', 1098 - 160, PANEL_Y, ['torque', 'trip']),
    {'kind': 'control', 'name': 'turnArrow', 'rect': [946, 590, 48, 48], 'when': 'navActive',
     'style': {'foreground': 'brand'}},
    text('nav.distance', (1004, 584, 170, 28), 24, when='navActive'),
    text('nav.instruction', (1004, 614, 170, 24), 20, color='ash', weight=600, when='navActive'),
    {'kind': 'control', 'name': 'navClose', 'rect': [1178, 584, 80, 64], 'when': 'navActive'},
    {'kind': 'control', 'name': 'modePicker', 'rect': [440, 184, 400, 432], 'style': {'rowShape': 'rounded'}},
]

# ---------------------------------------------------------------- charging
CY = 390      # the PR's ring centre 350, under core's top strip
R_OUT, R_IN = 246, 228


def ring():
    pts, inner = [], []
    n = 32
    a0, a1 = 150, 390
    xs, ys = [], []
    for i in range(n):
        a = math.radians(a0 + (a1 - a0) * i / (n - 1))
        pts.append((640 + R_OUT * math.cos(a), CY + R_OUT * math.sin(a)))
        inner.append((640 + R_IN * math.cos(a), CY + R_IN * math.sin(a)))
    allp = pts + inner
    x0, y0 = math.floor(min(p[0] for p in allp)), math.floor(min(p[1] for p in allp))
    x1, y1 = math.ceil(max(p[0] for p in allp)), math.ceil(max(p[1] for p in allp))

    def rel(ps):
        return [[round(p[0] - x0, 1), round(p[1] - y0, 1)] for p in ps]
    return {'kind': 'band', 'bind': 'charging.level', 'rect': [x0, y0, x1 - x0, y1 - y0],
            'track': 'slate', 'fill': 'vine', 'points': rel(pts), 'inner': rel(inner),
            'fade': [1, 1], 'head': 'bead', 'glow': 6, 'flow': True}


def milestone(x, w, bind, word, when):
    return {'kind': 'group', 'rect': r(x, 0, w, 66), 'when': when, 'children': [
        text(bind, (0, 0, w, 34), 28, weight=700, align='center', shrink=True),
        label(word, (0, 37, w, 23), align='center', weight=600),
    ]}


def milestones():
    y = 32 + 355 + 40
    left, w = 469, 171
    groups = [
        milestone(left, w - 1, 'charging.to80At', 'Eighty at', 'chargeBelow80'),
        milestone(left + w + 1, w - 1, 'charging.fullAt', 'Full at', 'chargeBelow80'),
        milestone(left, 2 * w, 'charging.fullAt', 'Full at', 'chargeTimed'),
    ]
    for g in groups:
        g['rect'][1] = y
    veils = [veil(tuple(g['rect']), when=g['when']) for g in groups]
    return [*veils, shape('rect', (left + w - 1, y + 4, 2, 52), fill='slate', when='chargeBelow80'), *groups]


SX, SY = 966, 304 + 40
charging = [
    {'kind': 'image', 'asset': 'charge', 'rect': [345, 32 + 40, 590, 590], 'fit': 'contain'},
    veil((486, 222, 308, 116)),
    veil((460, 350, 360, 44)),
    text('charging.soc', (486, 222, 308, 116), 110, weight=800, align='center', lineHeight=0.95,
         suffix=unit(bind='charging.tenthSign', size=52, weight=800, space=False, keep=True)),
    text('charging.status', (460, 350, 360, 44), 35, color='charging', weight=700, align='center',
         shrink=True, valign='center'),
    # The PR's divider under the status, as the charge's own level: the vine
    # ring that grows round the picture needs core (see the port notes).
    {'kind': 'bar', 'bind': 'charging.level', 'rect': [490, 405, 300, 6], 'track': 'slate', 'fill': 'vine',
     'thickness': 6},
    *milestones(),
    # Charging power, left.
    shape('poly', (137, 236, 72, 90), fill='slate',
          points=[[44, 0], [4, 52], [32, 52], [24, 90], [68, 34], [40, 34], [52, 0]]),
    text('charging.rateKw', (54, 330, 238, 40), 32, weight=800, align='center', suffix=unit('kW', size=32, weight=800)),
    label('CHARGE POWER', (54, 372, 238, 23), align='center', weight=600),
    {'kind': 'control', 'name': 'chargeLimitKey', 'rect': [73, 412, 200, 80],
     'style': {'fill': 'tile', 'radius': 20},
     'child': [label('LIMIT', (16, 28, 72, 24), color='bone', weight=600),
               text('charging.limitWord', (96, 24, 88, 32), 26, align='right')]},
    # Battery temperature and the charge's start, right.
    tile(SX + 3, SY + 6), *icon_at(charge_battery_icon, SX + 3, SY + 6),
    text('charging.packTemp', (SX + 71, SY, 190, 39), 35, suffix=unit(bind='charging.tempUnit', space=False)),
    label('BATTERY TEMP', (SX + 71, SY + 43, 190, 23)),
    shape('rect', (SX + 28, SY + 76, 202, 2), fill='slate', radius=1),
    tile(SX + 3, SY + 94), *icon_at(clock_icon, SX + 3, SY + 94),
    text('charging.started', (SX + 71, SY + 88, 190, 39), 35, shrink=True),
    label('STARTED AT', (SX + 71, SY + 131, 190, 23)),
    trunk((542, FOOT_Y + 4, 196, 80)),
]

lock = {
    'background': {'color': 'lockGround'},
    'elements': [
        text('lock.date', (0, 22, 330, 36), 26, color='ash'),
        text('lock.charge', (340, 24, 368, 32), 24, color='charging', align='center', shrink=True),
        text('lock.time', (718, 22, 330, 36), 30, align='right'),
    ],
}

night = {'ink': '#0A211A', 'inkLift': '#122E25', 'bone': '#F8F2E0', 'ash': '#B9C5B5', 'slate': '#44664B',
         'eco': '#39D353', 'normal': '#5AA9FF', 'sport': '#FF6600', 'hyper': '#FF2EC4', 'diy': '#F95581',
         'charging': '#CEFA9E', 'parked': '#B0BCA8', 'critical': '#FF6973', 'warning': '#FFCC68', 'brand': '#A8E879'}
day = {'ink': '#E6EFE3', 'inkLift': '#F7FBF4', 'bone': '#142D22', 'ash': '#43594A', 'slate': '#B4C7B2',
       'eco': '#127534', 'normal': '#1858BD', 'sport': '#A54700', 'hyper': '#A6158F', 'diy': '#B0245A',
       'charging': '#336C2F', 'parked': '#616B61', 'critical': '#A80C24', 'warning': '#725600', 'brand': '#376642'}

pack = {
    'format': 1,
    'id': 'wild-mood',
    'version': 7,
    'name': 'Wild Mood',
    'blurb': 'A wildlife wreath round the speed, on foliage',
    'credits': {
        'author': 'himanshuksr0007',
        'license': 'GPL-3.0',
        'note': 'Foliage, wreath, vines and animals are the author\'s own artwork, made with ChatGPT image generation.',
    },
    'minOpenDash': 59972,
    'appearance': 'both',
    'palettes': [
        {'id': 'wild-mood', 'name': 'Wild Mood', 'light': False, 'colors': night,
         'extras': {'tile': '#2C4E33', 'cream': '#EEDBA8', 'trunkInk': '#173C30',
                    'lockGround': '#000000', 'vine': '#459D39', 'ground': '#043830'}},
        {'id': 'wild-mood-day', 'name': 'Wild Mood Day', 'light': True, 'colors': day,
         'extras': {'tile': '#B8CAB9', 'cream': '#EEDBA8', 'trunkInk': '#173C30',
                    'lockGround': '#FFFFFF', 'vine': '#1D6B57', 'ground': '#C8D8CA'}},
    ],
    'assets': {
        k: {'type': 'image/webp', 'data': base64.b64encode((HERE / 'pictures' / f).read_bytes()).decode()}
        for k, f in [('foliage', 'foliage.webp'), ('foliageDay', 'foliage-day.webp'),
                     ('ride', 'ride.webp'), ('charge', 'charge.webp')]
    },
    'background': {'dark': {'image': 'foliage'}, 'light': {'image': 'foliageDay'}},
    'host': {
        'statusStrip': 'top',
        'quickControls': 'topPull',
        'appsEntry': ['swipeUp'],
        'telltales': 'statusLeft',
        'nav': 'cluster',
        'shade': {'radius': 20},
        'badge': {'top': 157, 'onCharging': True},
        'noticeAt': [90, 495],
        'lock': {'layout': 'centre'},
        'tourMode': 'the badge at the bottom',
    },
    'dash': {'elements': dash},
    'charging': charging,
    'lock': lock,
}

OUT.write_text(json.dumps(pack, indent=1, ensure_ascii=False) + '\n')
print(OUT, OUT.stat().st_size, 'bytes')
