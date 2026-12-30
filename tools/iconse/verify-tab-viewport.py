#!/usr/bin/env python3
"""Exercise every actual tab asset at 1x–4x using MuPDF, not an Apple device.
Matches RoweIconSe's padded optical raster and the fixed selected-image crop.
Run from anywhere. Requires PyMuPDF + NumPy (same offline QA toolchain).
"""
import json
import math
from pathlib import Path
import zlib

import fitz
import numpy as np

bundle = Path(__file__).resolve().parents[2] / "RoweApp/RoweShared/Icons/Assets/RoweIconSe.bundle"
catalog = json.loads((bundle / "catalog.json").read_bytes())
assert (catalog["duration"], catalog["fps"]) == (1400, 60)
total = 0
old_clips = set()
for symbol in ("house", "books.vertical", "pin", "checklist", "calendar"):
    slug = catalog["aliases"][symbol][0]
    _, master, _, count = catalog["glyphs"][slug]
    encoded = (bundle / "motion" / (master + ".rpdf")).read_bytes()
    assert encoded[:4] == b"RIS1" and count == 85
    with fitz.open(stream=zlib.decompress(encoded[8:], -15), filetype="pdf") as pdf:
        assert len(pdf) == count
        for scale in (1, 2, 3, 4):
            optical, viewport = 22*1.18, 22*1.35
            unit = math.ceil(optical*scale/3)
            n = 5*unit
            inset = unit - math.ceil(3*unit*(viewport/optical-1)/2)
            first = None
            max_difference = 0
            for page in pdf:
                pix = page.get_pixmap(matrix=fitz.Matrix(n/page.rect.height, n/page.rect.height), alpha=False)
                plate = np.frombuffer(pix.samples, dtype=np.uint8).reshape(n, 3*n, 3).astype(np.int16)
                black, _, paper = np.split(plate, 3, axis=1)
                alpha = np.clip(255 - ((paper-black).sum(-1)+1)//3, 0, 255)
                # MuPDF can antialias the outer page boundary when printing at
                # fractional scales. The outermost ink estimation isn't artwork.
                alpha[[0,-1],:] = 0
                alpha[:,[0,-1]] = 0
                for margin, cropped_before in ((inset,False), (unit,True)):
                    keep = alpha[margin:n-margin, margin:n-margin]
                    lost = np.count_nonzero(alpha > 1) - np.count_nonzero(keep > 1)
                    if cropped_before:
                        if lost: old_clips.add(symbol)
                    else:
                        assert lost == 0, (symbol, scale, page.number, "clipped artwork", lost)
                if first is None: first = alpha.copy()
                max_difference = max(max_difference, np.count_nonzero(abs(alpha-first) > 64))
                total += 1
            assert max_difference > 40, (symbol, scale, "no visible animation")
            assert abs(alpha-first).mean() < 0.01, (symbol, scale, "rest discontinuity")
assert total == 5*4*85 and {"books.vertical", "pin"} <= old_clips
print(f"PASS {total} real tab poses: distinct motion, complete fixed viewport, returned rest (MuPDF; not UIKit)")
