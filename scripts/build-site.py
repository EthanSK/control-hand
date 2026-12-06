#!/usr/bin/env python3
"""Build the Pages site with the app's original hand artwork."""
from pathlib import Path
import shutil
import sys
from xml.etree import ElementTree as ET

root = Path(__file__).resolve().parents[1]
destination = Path(sys.argv[1])
icon = root / "Resources/AppIcon.svg"
namespace = "http://www.w3.org/2000/svg"
ET.register_namespace("", namespace)
source = ET.parse(icon)

artwork = []
for name in ("tile", "lift", "palm", "hand", "crease"):
    element = source.find(f".//*[@id='{name}']")
    if element is None:
        raise SystemExit(f"App icon element missing: {name}")
    element.set("id", f"ch-{name}")
    element.tail = None
    artwork.append(ET.tostring(element, encoding="unicode"))

index = (root / "docs/index.html").read_text()
marker = "<!-- APP_ICON_ART -->"
if index.count(marker) != 1:
    raise SystemExit("Expected one app artwork marker in docs/index.html")

shutil.copytree(root / "docs", destination, dirs_exist_ok=True)
shutil.copyfile(icon, destination / "app-icon.svg")
(destination / "index.html").write_text(index.replace(marker, "\n      ".join(artwork)))
