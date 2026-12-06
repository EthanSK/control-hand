#!/usr/bin/env python3
"""Create the stable feed from the exact archive and its Sparkle signature."""
from base64 import b64decode
from email.utils import formatdate
from pathlib import Path
import re
import sys
from xml.etree import ElementTree as ET

version, build, output_arg = sys.argv[1:]
output = Path(output_arg)
archive = output / "ControlHand-macOS-arm64.zip"
signature = (output / "enclosure-signature.txt").read_text()
signature_field = re.search(r'sparkle:edSignature="([A-Za-z0-9+/=]+)"', signature)
length_field = re.search(r'length="([0-9]+)"', signature)
if (not signature_field or len(b64decode(signature_field[1], validate=True)) != 64
        or not length_field or int(length_field[1]) != archive.stat().st_size):
    raise SystemExit("The Sparkle signature output does not describe the release archive")

sparkle = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", sparkle)
rss = ET.Element("rss", version="2.0")
channel = ET.SubElement(rss, "channel")
ET.SubElement(channel, "title").text = "Control Hand"
ET.SubElement(channel, "link").text = "https://ethansk.github.io/control-hand/"
ET.SubElement(channel, "description").text = "Stable releases of Control Hand"
item = ET.SubElement(channel, "item")
ET.SubElement(item, "title").text = f"Control Hand {version}"
ET.SubElement(item, "pubDate").text = formatdate(usegmt=True)
ET.SubElement(item, f"{{{sparkle}}}version").text = build
ET.SubElement(item, f"{{{sparkle}}}shortVersionString").text = version
ET.SubElement(item, f"{{{sparkle}}}minimumSystemVersion").text = "26.0"
ET.SubElement(item, "description").text = (
    f'Release notes: <a href="https://github.com/EthanSK/control-hand/releases/tag/v{version}">Control Hand {version}</a>.'
)
ET.SubElement(item, "enclosure", {
    "url": f"https://github.com/EthanSK/control-hand/releases/download/v{version}/{archive.name}",
    f"{{{sparkle}}}edSignature": signature_field[1],
    "length": str(archive.stat().st_size),
    "type": "application/octet-stream",
})
ET.indent(rss)
ET.ElementTree(rss).write(output / "appcast.xml", encoding="utf-8", xml_declaration=True)
