#!/usr/bin/env python3
"""Copies the pictures taken by the interface tests to the ones shown in the README.

Download the artifact `screenshots-macos-15-intel` of a Validation run, unzip it and give its folder:

    python3 Tools/update_screenshots.py ~/Downloads/screenshots-macos-15-intel

The names on the left are the files in `docs/images`. The names on the right are the pictures in
`BrisaUITests`. A picture that is missing stops the script before anything is copied.

`guide.gif` is not one of them. It is a part of a recording of the screen of a test machine, made with
`screencapture -v` during `testGuideStaysBesideSystemSettings`.
"""
import json
import shutil
import sys
from pathlib import Path

PICTURES = {
    "overview": "11-overview-scanned",
    "scanning": "22-scan-running-1",
    "storage": "10-explorer",
    "cleanup": "13-cleanup-selected",
    "high-risk": "12-cleanup-high",
    "search": "92-search-results",
    "leftovers": "97-search-leftovers",
    "confirm": "16-confirm",
    "result": "17-result",
    "temperature": "08-temperature-real",
    "sensors": "09-sensors-real",
    "processes": "05-processes-detail",
    "health": "97-health-good",
    "alerts": "a0-alert-toast",
    "network": "04-network",
    "speed": "78-speed-result",
    "block": "70-block",
    "security": "66-security-arrived",
    "chat": "74-chat-answer",
    "connect": "72-connect",
    "menu-bar": "52-menu-panel",
}


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    folder = Path(sys.argv[1]).expanduser()
    folder = folder / "screenshots" if (folder / "screenshots").is_dir() else folder
    found = {}
    for test in json.loads((folder / "manifest.json").read_text()):
        for item in test["attachments"]:
            name = item["suggestedHumanReadableName"].split("_")[0]
            found[name] = folder / Path(item["exportedFileName"]).name
    missing = [name for name in PICTURES.values() if name not in found]
    if missing:
        sys.exit("Missing pictures: " + ", ".join(missing))
    images = Path(__file__).resolve().parent.parent / "docs" / "images"
    images.mkdir(parents=True, exist_ok=True)
    for name, picture in PICTURES.items():
        shutil.copyfile(found[picture], images / f"{name}.png")
        print(f"docs/images/{name}.png ← {picture}")


if __name__ == "__main__":
    main()
