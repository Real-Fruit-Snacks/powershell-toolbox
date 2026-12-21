"""Build the README and social artwork with the adjacent RFS cover renderer."""
import importlib.util
import os
from pathlib import Path
import tempfile
import tomllib

REPO = Path(__file__).resolve().parents[1]
BRAND = Path(os.environ.get("RFS_BRAND_DIR", REPO.parent / "rfs-brand"))
ASSETS = REPO / "docs" / "assets"


def main():
    source = BRAND / "tools" / "make-cover.py"
    if not source.is_file():
        raise SystemExit("[x] Set RFS_BRAND_DIR to a checkout of Real-Fruit-Snacks/rfs-brand.")
    spec = importlib.util.spec_from_file_location("rfs_cover", source)
    cover = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(cover)
    cfg = tomllib.loads((ASSETS / "cover.toml").read_text(encoding="utf-8"))

    # Break the display name at the space. The shared default wraps slugs at a hyphen.
    def layout(name):
        lines = name.upper().split(" ", 1)
        width = max(cover.advance("display", part, 1, cover.TRACK_DISPLAY) for part in lines)
        return lines, min(cover.NAME_MAX, int(cover.V2_COL / width))

    cover.name_lines = layout
    cover.TRACK_DISPLAY = 0.055
    scene = (ASSETS / "toolbox.svg").read_text(encoding="utf-8")
    foreground = scene.split("</title>", 1)[1].rsplit("</svg>", 1)[0]
    with tempfile.TemporaryDirectory() as directory:
        for mode, suffix in (("dark", ""), ("light", "-light")):
            landscape = BRAND / "docs" / "assets" / f"cover-art{suffix}.svg"
            panel = Path(directory) / f"landscape-{mode}.svg"
            # Leave air around the flock at the narrower 2:1 social crop.
            sky = landscape.read_text(encoding="utf-8").rstrip()
            sky = sky.replace('<g class="birds"', '<g class="birds" transform="translate(-52 -4)"', 1)
            # Offset the horizon from the handle while keeping the case on its ledge.
            sky = f'<g transform="translate(-58 0)">{sky}</g>'
            panel.write_text(sky + "\n" + foreground, encoding="utf-8", newline="\n")
            output = ASSETS / f"cover-{mode}.svg"
            svg = cover.compose(cfg, mode, directory)
            clean = "\n".join(line.rstrip() for line in svg.splitlines()) + "\n"
            output.write_text(clean, encoding="utf-8", newline="\n")
            still = output.with_name(f"cover-{mode}-still.png")
            cover.render_png(clean, str(still))
            print(f"[ok] Wrote {output.name} and {still.name}")
        cover.render_png(cover.compose(cfg, "dark", directory, social=True), str(ASSETS / "social-dark.png"))
        print("[ok] Wrote social-dark.png")


if __name__ == "__main__":
    main()
