#!/usr/bin/env python3
"""Build self-contained offline preview/miyu_animations_preview.html."""

from __future__ import annotations

import base64
import shutil
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
PREVIEW_DIR = ROOT / "preview"
MIYU_GLB = PREVIEW_DIR / "miyu_animated_preview.glb"
SRC_RIFLE_GLB = ROOT / "assets" / "models" / "weapons" / "miyu_rifle.glb"
RIFLE_GLB = PREVIEW_DIR / "miyu_rifle.glb"
TEMPLATE = ROOT / "tools" / "miyu_preview_template.html"
OUT_HTML = PREVIEW_DIR / "miyu_animations_preview.html"


def main() -> None:
    if len(sys.argv) < 2:
        raise SystemExit("Usage: build_miyu_preview_html.py <bundled_viewer.js>")
    bundle_path = Path(sys.argv[1])

    PREVIEW_DIR.mkdir(parents=True, exist_ok=True)
    shutil.copy2(SRC_RIFLE_GLB, RIFLE_GLB)

    miyu_b64 = base64.b64encode(MIYU_GLB.read_bytes()).decode("ascii")
    rifle_b64 = base64.b64encode(RIFLE_GLB.read_bytes()).decode("ascii")
    js = bundle_path.read_text(encoding="utf-8").replace("</script>", "<\\/script>")
    tpl = TEMPLATE.read_text(encoding="utf-8")

    html = (
        tpl.replace("__MIYU_B64__", miyu_b64)
        .replace("__RIFLE_B64__", rifle_b64)
        .replace("__VIEWER_JS__", js)
    )
    OUT_HTML.write_text(html, encoding="utf-8")
    print(f"BUILT {OUT_HTML} ({OUT_HTML.stat().st_size / (1024 * 1024):.2f} MB)")


if __name__ == "__main__":
    main()
