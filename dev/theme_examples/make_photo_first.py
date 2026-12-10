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
                "rect": [76, 232, 220, 80],
                "style": {"radius": 24},
                "child": [
                    {
                        "kind": "readout",
                        "bind": "mode.label",
                        "rect": [0, 0, 220, 80],
                        "size": 26,
                        "family": "Chakra Petch",
                        "weight": 600,
                        "color": "mode",
                        "align": "center",
                    }
                ],
            },
            readout("hero.text", [72, 316, 500, 180], 132),
            readout("hero.unit", [88, 500, 220, 42], 27, color="ash"),
            readout("battery.soc", [80, 544, 220, 56], 42),
            {
                "kind": "label",
                "text": "BATTERY",
                "rect": [84, 600, 200, 26],
                "size": 20,
                "family": "Chakra Petch",
                "weight": 600,
                "color": "ash",
                "align": "left",
            },
            readout("range.value", [338, 544, 220, 56], 42),
            readout("range.unit", [342, 600, 200, 26], 20, color="ash"),
            readout("power.kw", [596, 544, 250, 56], 38),
            {
                "kind": "label",
                "text": "POWER",
                "rect": [600, 600, 220, 26],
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
