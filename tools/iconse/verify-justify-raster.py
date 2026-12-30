#!/usr/bin/env python3
"""Independent supersampled geometric oracle for justified text's thin parallel lines.

The ordinary native-vector reference test is not relaxed. On the purple/cream
background, coverage of thin antialiased strokes can cross the fixed threshold
at 3x even when the geometry is identical. Verify both high-resolution silhouettes
and common box-filtered actual 3x coverage with substantially stricter error
limits. Run using a 12x original-source reference directory, produced by:

  ICONSE_NAMES=text-justify ICONSE_REFERENCE_SCALE=12 CHROME_PATH=... \
    node tools/iconse/reference.cjs "$ICONSE_DIST" /tmp/justify-ref
  python3 tools/iconse/verify-justify-raster.py /tmp/justify-ref

Require all 15 known original-source cases, not just favorable poses/colors.
"""
from pathlib import Path
import json
import sys
import zlib

import fitz
import numpy as np
from PIL import Image

from verify import B, pix

root = Path(sys.argv[1])
rows = json.loads((root / "index.json").read_text())
assert len(rows) == 15
assert {(r["name"], r["frame"], r["ink"], r["surface"]) for r in rows} == {
    ("text-justify", frame, ink, surface)
    for frame in [0, 17, 43, 72, 84]
    for ink, surface in [("#172637", "#f0f2ef"), ("#e4ebfb", "#1b1c24"), ("#932e84", "#e1cd9a")]
}


def rgb(hex_color):
    return np.array([int(hex_color[i:i + 2], 16) for i in (1, 3, 5)])


def iou(predicted, actual, bg):
    a = np.max(abs(actual - bg), axis=2) > 37
    b = np.max(abs(predicted - bg), axis=2) > 37
    return float((a & b).sum() / (a | b).sum())


def box_3x(image):
    # Both differently rasterized 12x references reach one aligned 3x grid.
    return image.reshape(120, 4, 120, 4, 3).mean((1, 3))


results = []
with fitz.open(
    stream=zlib.decompress((B / "motion/text-justify.rpdf").read_bytes()[8:], -15),
    filetype="pdf",
) as pdf:
    for row in rows:
        bg, ink = rgb(row["surface"]), rgb(row["ink"])
        b, w, a = pix(pdf[row["frame"]], zoom=16)
        predicted = np.clip(b + w[..., None] * ink / 255 + (255 - a[..., None]) * bg / 255, 0, 255)
        actual = np.asarray(Image.open(root / row["fn"]).convert("RGB"))
        assert predicted.shape == actual.shape == (480, 480, 3)
        high = iou(predicted, actual, bg)
        high_mae = float(abs(predicted - actual).mean())
        pred3, ref3 = box_3x(predicted), box_3x(actual)
        low, mae, delta = iou(pred3, ref3, bg), float(abs(pred3 - ref3).mean()), float(abs(pred3 - ref3).max())
        assert high >= .99 and high_mae <= .15, (row, high, high_mae)
        assert low >= .98 and mae <= .15 and delta <= 15, (row, low, mae, delta)
        results.append((high, high_mae, low, mae, delta))
print(
    f"PASS 15 independent justification renders: high-resolution IoU >= {min(r[0] for r in results):.4f}; "
    f"common 3x grid IoU >= {min(r[2] for r in results):.4f}, "
    f"RGB MAE <= {max(r[3] for r in results):.4f}/255, "
    f"maximum pixel channel delta <= {max(r[4] for r in results):.3f}/255."
)
