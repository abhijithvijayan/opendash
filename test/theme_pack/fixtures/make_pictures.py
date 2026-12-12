#!/usr/bin/env python3
"""Writes pictures.odtheme: a picture set of three over Classic, each picture
with its own dark and light palette (`backgrounds[].palette`), pictures made
here. Run from the repo root:
python3 -I test/theme_pack/fixtures/make_pictures.py"""
import base64, json, math, struct, zlib


def png(w, h, px):
    raw = b''.join(b'\x00' + b''.join(bytes(px(x, y)) for x in range(w)) for y in range(h))
    def chunk(t, d):
        return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 9)) + chunk(b'IEND', b'')


def wave(x, y, a, b):
    return (math.sin(x * a) + math.cos(y * b)) / 2


def picture(base, swing):
    return png(160, 96, lambda x, y: [max(0, min(255, int(c + s * wave(x, y, .09 + i * .02, .13 - i * .02)))) for i, (c, s) in enumerate(zip(base, swing))])


def asset(b):
    return {'type': 'image/png', 'data': base64.b64encode(b).decode()}


night = {
    'ink': '#05070A', 'inkLift': '#0B0E13', 'bone': '#ECEEF1', 'ash': '#8A919C', 'slate': '#232932',
    'eco': '#35D39E', 'normal': '#78AEFF', 'sport': '#FF7A1A', 'hyper': '#D65CFF', 'charging': '#4CE0D2',
    'parked': '#6E7886', 'critical': '#FF3B4E', 'warning': '#FFC53D', 'diy': '#F0559A',
}
day = {
    'ink': '#F2F2F2', 'inkLift': '#FFFFFF', 'bone': '#0D0D0D', 'ash': '#4B4B4B', 'slate': '#D4D4D4',
    'eco': '#127534', 'normal': '#1858BD', 'sport': '#A54700', 'hyper': '#A6158F', 'charging': '#066991',
    'parked': '#6A6A6A', 'critical': '#A80C24', 'warning': '#7A5C00', 'diy': '#B0245A',
}
# Each picture's palettes: the same readable colours on an ink of the picture's own tint.
sets = [
    ('harbour', 'Harbour', '#05080C', '#EEF2F6', (12, 18, 30), (236, 240, 246)),
    ('fern', 'Fern', '#050A07', '#EFF4EF', (10, 24, 14), (236, 244, 236)),
    ('ember', 'Ember', '#0C0705', '#F6F0EC', (30, 16, 10), (246, 238, 232)),
]
palettes, assets, backgrounds = [], {}, []
for key, name, ink_dark, ink_light, rgb_dark, rgb_light in sets:
    palettes.append({'id': f'{key}-night', 'name': f'{name} night', 'light': False, 'colors': {**night, 'ink': ink_dark}})
    palettes.append({'id': f'{key}-day', 'name': f'{name} day', 'light': True, 'colors': {**day, 'ink': ink_light}})
    assets[f'{key}Dark'] = asset(picture(rgb_dark, (8, 8, 12)))
    assets[f'{key}Light'] = asset(picture(rgb_light, (8, 8, 10)))
    backgrounds.append({
        'id': key, 'name': name,
        'dark': {'image': f'{key}Dark'}, 'light': {'image': f'{key}Light'},
        'palette': {'dark': f'{key}-night', 'light': f'{key}-day'},
    })
pack = {
    'format': 1,
    'id': 'picture-set',
    'version': 1,
    'name': 'Picture set',
    'blurb': 'Three pictures, each with its own colours',
    'credits': {'author': 'OpenDash', 'license': 'CC0-1.0', 'note': 'Made by make_pictures.py'},
    'appearance': 'both',
    'palettes': palettes,
    'assets': assets,
    'backgrounds': backgrounds,
    'dash': {'base': 'classic'},
}
with open('test/theme_pack/fixtures/pictures.odtheme', 'w') as f:
    json.dump(pack, f, indent=1)
