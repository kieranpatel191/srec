#!/usr/bin/env python3
"""Rebuild the macOS application icon from the mark shared with the menu bar."""

from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Resources"
MARK = ROOT / "Sources/DogSCApp/Brand/SRECMark.svg"
SVG = "http://www.w3.org/2000/svg"
TILE = (
    "M93 24h70c23 0 34 0 45 6 8 4 14 10 18 18 6 11 6 22 6 45v70"
    "c0 23 0 34-6 45-4 8-10 14-18 18-11 6-22 6-45 6H93"
    "c-23 0-34 0-45-6-8-4-14-10-18-18-6-11-6-22-6-45V93"
    "c0-23 0-34 6-45 4-8 10-14 18-18 11-6 22-6 45-6Z"
)


def draw_icon(svg_file, png_file, points, pixels):
    ET.register_namespace("", SVG)
    svg = ET.Element(f"{{{SVG}}}svg", width=str(pixels), height=str(pixels),
                     viewBox="0 0 256 256")
    ET.SubElement(svg, f"{{{SVG}}}path", d=TILE, fill="#FBFAF7",
                  stroke="#CCCBC4", **{"stroke-width": "1.5"})

    # The 16-point cut gives the narrow strokes and red lamp more pixels.
    # The canonical mark occupies x=16…240 and y=28…212.
    scale = 0.80 if points == 16 else 0.73
    x, y = 128 - 128 * scale, 128 - 120 * scale
    group = ET.SubElement(svg, f"{{{SVG}}}g",
                          transform=f"translate({x:.2f} {y:.2f}) scale({scale})")
    for shape in ET.parse(MARK).getroot():
        if shape.tag != f"{{{SVG}}}title":
            group.append(shape)
    ET.ElementTree(svg).write(svg_file, encoding="utf-8", xml_declaration=True)
    subprocess.run(["sips", "-s", "format", "png", str(svg_file), "--out", str(png_file)],
                   check=True, stdout=subprocess.DEVNULL)


def main():
    with tempfile.TemporaryDirectory(prefix="srec-icon-") as work:
        scratch = Path(work)
        iconset = scratch / "AppIcon.iconset"
        iconset.mkdir()
        for points in (16, 32, 128, 256, 512):
            for density in (1, 2):
                suffix = "@2x" if density == 2 else ""
                file = iconset / f"icon_{points}x{points}{suffix}.png"
                draw_icon(scratch / "icon.svg", file, points, points * density)
        result = scratch / "AppIcon.icns"
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(result)], check=True)
        shutil.copyfile(iconset / "icon_512x512@2x.png", RESOURCES / "AppIconMaster.png")
        shutil.copyfile(result, RESOURCES / "AppIcon.icns")


if __name__ == "__main__":
    main()
