#!/usr/bin/env python3
"""Renders the ASS reference frames with libass (through ffmpeg), for SciRoo's own renderer to
be checked against (SciRooTests/Device/ASSReferenceTests.swift).

Each script in SciRooTests/Reference/scripts is drawn at the times references.json lists, on a
1280x720 grey frame, in the fonts in SciRooTests/Reference/fonts (the renderer under test gets the
same files, so the comparison is about drawing, not about which fonts a machine has). The PNGs go
to SciRooTests/Reference/libass as <script>-<milliseconds>.png.

    python3 scripts/ass_references.py      # needs ffmpeg built with libass

libass is used only here, to make these pictures; nothing of it is in the app.
"""
import json
import os
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "SciRooTests", "Reference")
WIDTH, HEIGHT, GREY = 1280, 720, "0x808080"


def render(script: str, time: float, target: str) -> None:
    fonts = os.path.join(ROOT, "fonts")
    path = os.path.join(ROOT, "scripts", script + ".ass")
    escaped = path.replace("\\", "\\\\").replace(":", "\\:").replace("'", "\\'")
    subprocess.run([
        "ffmpeg", "-v", "error", "-y",
        "-f", "lavfi", "-i", f"color=c={GREY}:s={WIDTH}x{HEIGHT}:r=25:d={time + 1}",
        "-vf", f"format=rgb24,subtitles=filename='{escaped}':fontsdir='{fonts}'",
        "-ss", f"{time:.3f}", "-frames:v", "1", target,
    ], check=True)


def main() -> int:
    with open(os.path.join(ROOT, "references.json")) as handle:
        entries = json.load(handle)
    out = os.path.join(ROOT, "libass")
    os.makedirs(out, exist_ok=True)
    for entry in entries:
        for time in entry["times"]:
            target = os.path.join(out, f"{entry['script']}-{round(time * 1000)}.png")
            render(entry["script"], time, target)
            print(target)
    return 0


if __name__ == "__main__":
    sys.exit(main())
