"""Check the project page and release artwork from a source or developer ZIP."""
import json
from pathlib import Path
import struct
import tomllib
from xml.etree import ElementTree as ET
import zlib

from fontTools.ttLib import TTFont

ROOT = Path(__file__).resolve().parents[1]
DOCS = ROOT / "docs"
ART = DOCS / "assets"
SVG = "{http://www.w3.org/2000/svg}"


def require(condition, message):
    if not condition:
        raise SystemExit("[x] " + str(message))


def png(blob, size, label):
    require(blob.startswith(b"\x89PNG\r\n\x1a\n") and blob[12:16] == b"IHDR", label)
    require(struct.unpack_from(">II", blob, 16) == size, f"{label} should be {size}")
    pos = 8
    image = bytearray()
    while pos + 12 <= len(blob):
        length, kind = struct.unpack_from(">I4s", blob, pos)
        end = pos + 8 + length
        require(end + 4 <= len(blob), f"{label} truncated")
        crc, = struct.unpack_from(">I", blob, end)
        require(zlib.crc32(blob[pos + 4:end]) == crc, f"{label} damaged")
        if kind == b"IDAT":
            image.extend(blob[pos + 8:end])
        pos = end + 4
        if kind == b"IEND":
            break
    require(pos == len(blob) and blob[-8:-4] == b"IEND" and zlib.decompress(image), label)


def webp(blob, size, label):
    # One lossy frame: the RIFF length, then the size in the VP8 frame header.
    require(blob[:4] == b"RIFF" and blob[8:16] == b"WEBPVP8 " and blob[23:26] == b"\x9d\x01\x2a", label)
    require(struct.unpack_from("<I", blob, 4)[0] + 8 == len(blob), f"{label} truncated")
    require(struct.unpack_from("<HH", blob, 26) == size, f"{label} should be {size}")


def icons():
    mark = ET.parse(DOCS / "icon.svg").getroot()
    require(mark.get("viewBox") == "0 0 64 64" and mark.find(SVG + "rect").get("rx") == "14",
            "Use the 64-unit product tile with a 14-unit corner radius.")
    ico = (DOCS / "favicon.ico").read_bytes()
    require(struct.unpack_from("<HHH", ico) == (0, 1, 3), "Expected three favicon frames.")
    for i, size in enumerate((16, 32, 48)):
        width, height, _, _, _, bits, length, start = struct.unpack_from("<4B2H2I", ico, 6 + 16*i)
        require((width, height, bits) == (size, size, 32), f"ICO frame {i}")
        png(ico[start:start+length], (size, size), f"ICO frame {i}")
        file = DOCS / f"favicon-{size}.png"
        png(file.read_bytes(), (size, size), file.name)
    manifest = json.loads((DOCS / "manifest.webmanifest").read_text(encoding="utf8"))
    expected = {"icon-192.png": 192, "icon-512.png": 512, "icon-maskable-512.png": 512}
    require({i["src"] for i in manifest["icons"]} == expected.keys(), "Manifest icons")
    for item in manifest["icons"]:
        name = item["src"]
        n = expected[name]
        require(item["sizes"] == f"{n}x{n}" and item["type"] == "image/png", name)
        require(("maskable" in name) == (item.get("purpose") == "maskable"), name)
        png((DOCS / name).read_bytes(), (n, n), name)
    png((DOCS / "apple-touch-icon.png").read_bytes(), (180, 180), "Apple touch icon")
    print("[ok] Product tile, favicon frames, browser and install icons")


def covers():
    config = tomllib.loads((ART / "cover.toml").read_text(encoding="utf8"))
    readme = (ROOT / "README.md").read_text(encoding="utf8")
    require(config["description"] == readme.splitlines()[2], "Cover and README descriptions differ.")
    source = ET.parse(ART / "toolbox.svg").getroot()
    # Cover composition strips comments and can reindent the artwork.
    def shape(node):
        return (node.tag, node.attrib, (node.text or "").strip(), [shape(child) for child in node])

    shapes = [shape(node) for node in source if node.tag != SVG + "title"]
    require(shapes, "Missing toolbox illustration")
    for mode in ("dark", "light"):
        name = f"cover-{mode}.svg"
        require("docs/assets/" + name in readme, f"README missing {name}")
        doc = ET.parse(ART / name).getroot()
        require(doc.get("viewBox") == "0 0 1200 560", name)
        require(config["name"] in doc.get("aria-label", ""), f"Unlabeled {name}")
        panels = (parent for parent in doc.iter() if len(parent) >= len(shapes))
        require(any([shape(node) for node in list(panel)[-len(shapes):]] == shapes for panel in panels),
                f"Rebuild {name} from toolbox.svg")
        birds = doc.find(f".//{SVG}g[@class='birds']")
        require(birds is not None and len(birds.findall(SVG + "path")) == 5, f"Expected five geese in {name}")
        still = ART / f"cover-{mode}-still.png"
        png(still.read_bytes(), (1200, 560), still.name)
        require('srcset="docs/assets/' + still.name + '"' in readme, f"README missing {still.name}")
        bg = ART / f"afterglow-{mode}-static.webp"
        webp(bg.read_bytes(), (1600, 800), bg.name)
    png((ART / "social-dark.png").read_bytes(), (1280, 640), "Social image")
    print("[ok] Both covers include the current toolbox. Page artwork and social PNG are intact.")


def fonts():
    css = (DOCS / "rfs-fonts.css").read_text(encoding="utf8")
    for family in ("albert-sans", "azeret-mono", "big-shoulders-stencil"):
        for subset, text in (("latin", "PowerShell Toolbox 123"), ("latin-ext", "Łš")):
            path = DOCS / "fonts" / f"{family}-{subset}.woff2"
            require(path.name in css, f"Missing font declaration for {path.name}")
            with TTFont(path) as font:
                require(all(ord(char) in font.getBestCmap() for char in text), path.name)
    print("[ok] All six local font files load and include their sample characters.")


if __name__ == "__main__":
    icons()
    covers()
    fonts()
