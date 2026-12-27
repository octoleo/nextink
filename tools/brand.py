"""Build the store, splash and two device icon sizes from the Nextink SVG.

Requires Inkscape with Noto Sans and ImageMagick (convert).
"""
import os
import struct
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STORE = ROOT / "docs/store"
ASSETS = ROOT / "assets"


def render(source, w, h):
    with tempfile.TemporaryDirectory() as temp:
        env = dict(os.environ, XDG_CACHE_HOME=temp, INKSCAPE_PROFILE_DIR=temp)
        return subprocess.run(["inkscape", "--pipe", "--export-type=png", "--export-filename=-",
                               "--export-width", str(w), "--export-height", str(h)],
                              input=source.encode(), check=True, stdout=subprocess.PIPE, env=env).stdout


def bitmap(source, w, h, fmt):
    png = render(source, w, h)
    return subprocess.check_output(["convert", "png:-", "-alpha", "remove", "-threshold", "50%",
                                    "-depth", "1", "-strip", fmt], input=png)


def main():
    icon = (ROOT / "docs/cloud.svg").read_text()
    mark = icon[icon.index('<g id="nextink">'):icon.index("</svg>")].rstrip()
    template = STORE / "cover.svg"
    cover = template.read_text()
    start = cover.index('<g id="nextink">')
    end = cover.index('\n  </g>\n  <g fill="white"', start)
    cover = cover[:start] + mark + cover[end:]
    template.write_text(cover)
    (STORE / "icon.png").write_bytes(render(icon, 512, 512))
    (STORE / "cover.png").write_bytes(render(cover, 1200, 675))
    mono = icon.replace("#fff", "black").replace("#0082c9", "white")
    # Increase optical size on device. Include white margins around the mark.
    mono = mono.replace('viewBox="0 0 512 512"', 'viewBox="23 23 466 466"')
    for name, size in [("cloud", 88), ("wordmark", 150)]:
        (ASSETS / (name + ".png")).write_bytes(bitmap(mono, size, size, "png:-"))
    wide = mono.replace("23 23 466 466", "0 64 512 384").replace('height="512"', 'height="384"')
    src = bitmap(wide, 200, 150, "pbm:-")
    header, pixels = src.split(b"200 150\n", 1)
    assert header.startswith(b"P4") and len(pixels) == 3750
    data = struct.pack("<4sHHBBBBIII", b"XIC\0", 200, 150, 1, 1, 1, 0, 0, len(pixels), 0) + pixels
    for name in ("app_icon_l", "app_icon_l_2"):
        (ASSETS / (name + ".xic")).write_bytes(data)


if __name__ == "__main__":
    main()
