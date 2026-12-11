#!/usr/bin/env python3
"""Turn a photo-backed .odtheme into the Photo First layout example."""

import json
import sys
from pathlib import Path


def readout(bind, rect, size, color="bone", align="left", family="Chakra Petch", weight=600):
    return {
        "kind": "readout",
        "bind": bind,
        "rect": rect,
        "size": size,
        "family": family,
        "weight": weight,
        "color": color,
        "align": align,
        "tabular": True,
    }


def make_pack(source: Path, destination: Path) -> None:
    pack = json.loads(source.read_text())
    pack["id"] = "photo-first"
    pack["name"] = "Photo First"
    pack["blurb"] = "A quiet photo backdrop with clear, compact ride information"
    pack["dash"] = {
        "elements": [
            {
                "kind": "control",
                "name": "modeBadge",
                "rect": [120, 552, 220, 80],
                "style": {"radius": 18},
                "child": [
                    {
                        "kind": "readout",
                        "bind": "mode.label",
                        "rect": [0, 0, 220, 80],
                        "size": 24,
                        "family": "Chakra Petch",
                        "weight": 600,
                        "color": "bone",
                        "align": "center",
                    }
                ],
            },
            readout("hero.text", [120, 432, 250, 80], 60),
            readout("hero.unit", [120, 512, 100, 26], 20, color="ash"),
            readout("battery.soc", [386, 432, 154, 48], 34),
            {
                "kind": "label",
                "text": "BATTERY",
                "rect": [390, 480, 150, 26],
                "size": 20,
                "family": "Chakra Petch",
                "weight": 600,
                "color": "ash",
                "align": "left",
            },
            readout("range.value", [386, 510, 100, 40], 28),
            readout("range.unit", [490, 516, 52, 28], 20, color="ash"),
            readout("power.kw", [386, 560, 100, 38], 28),
            {
                "kind": "label",
                "text": "kW",
                "rect": [490, 566, 52, 26],
                "size": 20,
                "family": "Chakra Petch",
                "weight": 600,
                "color": "ash",
                "align": "left",
            },
        ]
    }
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text(json.dumps(pack, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        raise SystemExit("usage: make_photo_first.py input.odtheme output.odtheme")
    make_pack(Path(sys.argv[1]), Path(sys.argv[2]))
