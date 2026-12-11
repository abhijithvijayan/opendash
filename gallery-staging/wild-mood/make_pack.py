#!/usr/bin/env python3
"""Wild Mood (PR #16) as a theme pack, from phases 3 and 4 of the format only.

    python3 -I gallery-staging/wild-mood/make_pack.py

writes gallery-staging/wild-mood/wild-mood.odtheme from this layout and the
pictures beside it (pictures/, made from the PR's own files by
make_pictures.sh). Coordinates are the PR's (WildLayout, wild_cluster.dart,
wild_charging.dart); where the format or the check moved something, the
line says so.
"""
import base64
import json
import pathlib

HERE = pathlib.Path(__file__).resolve().parent


def rect(x, y, w, h):
    return [x, y, w, h]


def readout(bind, r, size, color="bone", align="left", lh=1.12, when=None, weight=600, upper=False):
    e = {"kind": "readout", "bind": bind, "rect": r, "size": size, "family": "Archivo", "weight": weight,
         "color": color, "align": align, "lineHeight": lh}
    if upper:
        e["upperCase"] = True
    if when:
        e["when"] = when
    return e


def label(text, r, size=20, color="ash", align="left", when=None, weight=500):
    e = {"kind": "label", "text": text, "rect": r, "size": size, "family": "Archivo", "weight": weight,
         "color": color, "align": align, "lineHeight": 1.12}
    if when:
        e["when"] = when
    return e


def image(asset, r, fit="contain"):
    return {"kind": "image", "asset": asset, "rect": r, "fit": fit}


def control(name, r, when=None, **kw):
    e = {"kind": "control", "name": name, "rect": r}
    if when:
        e["when"] = when
    e.update(kw)
    return e


def metric(value_bind, caption, x, y, w, icon=None, unit_bind=None, unit_label=None):
    """WildMetric: a 36 px mark, then the value (35) over its caption (20)."""
    out = []
    tx = x
    if icon:
        out.append(image(icon, rect(x, y + 15, 36, 36)))
        tx = x + 48
    vw = w - (tx - x)
    if unit_bind or unit_label:
        out.append(readout(value_bind, rect(tx, y, vw - 84, 40), 35))
        if unit_bind:
            out.append(readout(unit_bind, rect(tx + vw - 80, y, 80, 40), 35))
        else:
            out.append(label(unit_label, rect(tx + vw - 80, y, 80, 40), 35, color="bone", weight=600))
    else:
        out.append(readout(value_bind, rect(tx, y, vw, 40), 35))
    out.append(label(caption, rect(tx, y + 43, vw, 23)))
    return out


def colours(**c):
    return c


NIGHT = colours(ink="#0A211A", inkLift="#122E25", bone="#F8F2E0", ash="#B9C5B5", slate="#44664B", eco="#39D353",
                normal="#5AA9FF", sport="#FF6600", hyper="#FF2EC4", diy="#F95581", charging="#CEFA9E",
                parked="#B0BCA8", critical="#FF6973", warning="#FFCC68", brand="#A8E879")
DAY = colours(ink="#E6EFE3", inkLift="#F7FBF4", bone="#142D22", ash="#43594A", slate="#B4C7B2", eco="#127534",
              normal="#1858BD", sport="#A54700", hyper="#A6158F", diy="#B0245A", charging="#336C2F",
              parked="#616B61", critical="#A80C24", warning="#7A5C00", brand="#376642")
LOCK = colours(ink="#000000", inkLift="#101010", bone="#F3F5EB", ash="#C3C9C0", slate="#252525", eco="#A8E879",
               normal="#85B8FF", sport="#FF6600", hyper="#FF2EC4", charging="#CEFA9E", parked="#B0BCA8",
               critical="#FF6973", warning="#FFCC68")

ART = rect(381, 92, 518, 468)
SIDE_TOP = 260


def dash():
    left_pages = {
        "kind": "pages", "id": "wild-mood-left", "rect": rect(93, SIDE_TOP, 256, 244 + 80),
        "dot": {"active": "brand", "idle": "slate"},
        "children": [
            [control("temps", rect(0, 0, 232, 160), child=[
                readout("temps.motor", rect(48, 6, 184, 40), 35),
                label("MOTOR", rect(48, 49, 184, 23)),
                image("battery", rect(0, 96, 36, 36)),
                readout("temps.pack", rect(48, 82, 184, 40), 35),
                label("BATTERY", rect(48, 125, 184, 23)),
            ])],
            [
                readout("media.title", rect(0, 24, 256, 34), 28),
                readout("media.subtitle", rect(0, 62, 256, 26), 20, color="ash", weight=500),
                {"kind": "bar", "bind": "media.progress", "rect": rect(0, 100, 256, 4), "track": "slate", "fill": "brand", "thickness": 4},
                control("mediaTransport", rect(0, 124, 256, 80), style={"radius": 40}),
            ],
            [*metric("power.kw", "POWER", 0, 50, 256, unit_label="kW"),
             readout("power.limitedWord", rect(0, 124, 256, 26), 20, color="ash")],
        ],
    }
    right_pages = {
        # Its dots end where the turn starts (y 468).
        "kind": "pages", "id": "wild-mood-data", "rect": rect(1012, SIDE_TOP, 200, 128 + 80),
        "dot": {"active": "brand", "idle": "slate"},
        "children": [
            metric("motor.torque", "TORQUE", 0, 31, 200, unit_label="Nm"),
            [
                control("trip", rect(0, 0, 200, 64), figure=[
                    readout("trip.value", rect(0, 0, 136, 40), 35),
                    readout("trip.unit", rect(140, 0, 60, 40), 35),
                    label("TRIP", rect(0, 41, 200, 23)),
                ]),
                readout("ride.odo", rect(0, 66, 136, 38), 35, lh=1.0),
                readout("ride.unit", rect(140, 66, 60, 38), 35, lh=1.0),
                label("ODOMETER", rect(0, 105, 200, 23)),
            ],
        ],
    }
    return [
        image("ride", ART),
        # The PR's glow in the wreath's opening (its top colour: the check
        # cannot hold text to a fade into the picture), the speed on it: over
        # the wreath itself the speed missed its floor even under a 60 % scrim.
        {"kind": "shape", "shape": "circle", "rect": rect(480, 166, 320, 320), "fill": "glow"},
        readout("hero.text", rect(516, 236, 248, 140), 124, align="center"),
        readout("hero.unit", rect(560, 380, 160, 27), 24, color="ash", align="center"),
        # The PR shows the mode and the battery only in the strip; the check
        # holds must-haves to the face (a slot gives way to core's lamps), so
        # both are here too, under the wreath.
        control("modeBadge", rect(540, 566, 200, 80), child=[
            readout("mode.label", rect(0, 20, 200, 40), 30, color="mode", align="center"),
        ]),
        readout("battery.soc", rect(540, 650, 200, 36), 28, align="center"),
        left_pages,
        right_pages,
        control("turnArrow", rect(930, 486, 45, 45), when="navActive", style={"foreground": "brand"}),
        readout("nav.distance", rect(983, 476, 150, 28), 24, when="navActive"),
        readout("nav.instruction", rect(983, 506, 150, 24), 20, color="ash", when="navActive", lh=1.0),
        control("navClose", rect(1136, 468, 80, 80), when="navActive"),
        control("modePicker", rect(440, 158, 400, 432)),
    ]


def charging():
    return [
        image("charge", rect(380, 86, 474, 474)),
        {"kind": "shape", "shape": "circle", "rect": rect(467, 173, 300, 300), "fill": "glow"},
        readout("charging.soc", rect(497, 250, 240, 135), 120, align="center"),
        readout("charging.status", rect(517, 390, 200, 26), 20, color="ash", align="center", lh=1.12),
        *metric("charging.rateKw", "CHARGE RATE", 98, SIDE_TOP, 238, unit_label="kW"),
        *metric("charging.addedKwh", "ENERGY USED", 98, SIDE_TOP + 90, 238, unit_label="kWh"),
        *metric("charging.packTemp", "BATTERY TEMP", 925, 309, 260),
        *metric("charging.started", "STARTED", 925, 399, 260),
        control("chargeLimitKey", rect(386, 560, 508, 80), child=[
            label("CHARGE LIMIT", rect(16, 26, 200, 28), 24, color="bone", weight=600),
            readout("charging.limit", rect(380, 26, 112, 28), 24, align="right"),
        ]),
    ]


def pack():
    assets = {
        "foliage": ("image/jpeg", "pictures/foliage.jpg"),
        "ride": ("image/webp", "pictures/ride.webp"),
        "charge": ("image/webp", "pictures/charge.webp"),
        "battery": ("image/png", "pictures/battery.png"),
    }
    return {
        "format": 1,
        "id": "wild-mood",
        "version": 1,
        "name": "Wild Mood",
        "blurb": "A wildlife wreath round the speed, on foliage",
        "credits": {
            "author": "the Wild Mood contributor (PR 16)",
            "license": "GPL-3.0",
            "note": "Foliage from the Wild Mood design handoff; the wreaths made from its design references.",
            "thirdParty": [
                {"what": "Battery icon", "author": "Scarlab (SVG Repo)", "license": "MIT", "url": "https://www.svgrepo.com/svg/507937/battery/"},
                {"what": "Beam and DRL icons (not drawn: core's lamps)", "author": "SVG Repo", "license": "SVG Repo License", "url": "https://www.svgrepo.com/page/licensing/"},
                {"what": "Side stand icon (not drawn: core's lamp)", "author": "Pham Duy Phuong Hung (Noun Project)", "license": "CC-BY-3.0", "url": "https://thenounproject.com/icon/side-stand-1416061/"},
            ],
        },
        "appearance": "both",
        "palettes": [
            {"id": "wild-mood", "light": False, "colors": NIGHT, "extras": {"glow": "#122E25"}},
            {"id": "wild-mood-day", "light": True, "colors": DAY, "extras": {"glow": "#E4ECE2"}},
            {"id": "wild-mood-lock", "light": False, "colors": LOCK, "extras": {"glow": "#101010"}},
        ],
        "assets": {k: {"type": t, "data": base64.b64encode((HERE / f).read_bytes()).decode()} for k, (t, f) in assets.items()},
        # The PR washes the foliage 84 % toward a pale green by day; a pack
        # cannot wash a picture, and a fourth picture would leave no room for
        # the battery mark, so the day side is a plain ground of its palette.
        "background": {"dark": {"image": "foliage"}, "light": {"gradient": {"colors": ["inkLift", "ink"]}}},
        "host": {
            "statusStrip": "bottom",
            "appsEntry": ["swipeUp"],
            "nav": "cluster",
            "shade": {"radius": 20},
            "badge": {"top": 157, "onCharging": True},
            "noticeAt": [90, 495],
            "strip": {
                "clear": True,
                "onCharging": True,
                "slots": {
                    "leading": [readout("battery.soc", rect(8, 16, 200, 40), 29)],
                    "centre": [
                        readout("mode.label", rect(0, 16, 320, 40), 31, when="riding", align="center"),
                        control("trunkKey", rect(62, 4, 196, 64), when="parked",
                                style={"foreground": "bone", "radius": 30, "labelSize": 24}),
                        control("trunkKey", rect(62, 4, 196, 64), when="charging",
                                style={"foreground": "bone", "radius": 30, "labelSize": 24}),
                    ],
                },
            },
            "lock": {"layout": "centre", "palette": "wild-mood-lock"},
        },
        "dash": {"elements": dash()},
        "charging": charging(),
        "lock": {
            "elements": [
                readout("lock.date", rect(0, 22, 300, 36), 26, color="ash"),
                readout("lock.charge", rect(310, 24, 300, 32), 24, color="charging", align="center"),
                readout("lock.time", rect(760, 22, 288, 36), 30, align="right"),
            ],
        },
    }


if __name__ == "__main__":
    out = HERE / "wild-mood.odtheme"
    out.write_text(json.dumps(pack(), indent=1) + "\n")
    print(out, out.stat().st_size, "bytes")
