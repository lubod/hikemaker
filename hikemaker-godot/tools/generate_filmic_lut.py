#!/usr/bin/env python3
"""Generate a Godot 2D-strip 3D filmic LUT (1024x32 RGB8) tuned for KCD2/Witcher3 alpine realism."""

import sys
from pathlib import Path

import numpy as np
from PIL import Image

OUT_PATH = Path(__file__).resolve().parent.parent / "assets" / "textures" / "lut_alpine_filmic.png"


def build_lut(n: int = 32) -> np.ndarray:
    # Godot Environment.adjustment_color_correction 2D-strip layout:
    # width = N * N (1024), height = N (32); x = b * N + r, y = g
    b = np.repeat(np.arange(n, dtype=np.float32), n)
    r = np.tile(np.arange(n, dtype=np.float32), n)
    x_r = r[None, :] / (n - 1.0)
    x_b = b[None, :] / (n - 1.0)
    y_g = (np.arange(n, dtype=np.float32)[:, None]) / (n - 1.0)

    rr = np.broadcast_to(x_r, (n, n * n)).copy()
    gg = np.broadcast_to(y_g, (n, n * n)).copy()
    bb = np.broadcast_to(x_b, (n, n * n)).copy()
    rgb = np.stack([rr, gg, bb], axis=-1)

    # 1. Filmic S-curve contrast with deep crisp shadows and gentle highlight roll-off
    # Blend subtle log-filmic curve without over-crushing blacks
    toe = rgb * rgb * (3.0 - 2.0 * rgb)
    filmic = np.where(rgb < 0.5, rgb * 0.62 + toe * 0.38, rgb * 0.80 + toe * 0.20)

    # 2. Cool slate shadow lift on deep blacks/shadows (cinematic KCD2 forest shadow tint)
    luma = 0.299 * filmic[..., 0] + 0.587 * filmic[..., 1] + 0.114 * filmic[..., 2]
    shadow_w = np.clip((0.28 - luma) / 0.28, 0.0, 1.0) ** 1.4
    filmic[..., 0] = np.clip(filmic[..., 0] - shadow_w * 0.012, 0.0, 1.0)
    filmic[..., 1] = np.clip(filmic[..., 1] - shadow_w * 0.004, 0.0, 1.0)
    filmic[..., 2] = np.clip(filmic[..., 2] + shadow_w * 0.016, 0.0, 1.0)

    # 3. Natural Carpathian chlorophyll green control (prevents neon/lime blowout in sun)
    green_dom = np.clip(filmic[..., 1] - np.maximum(filmic[..., 0], filmic[..., 2]), 0.0, 1.0)
    green_mask = np.clip(green_dom / 0.18, 0.0, 1.0)
    # Slightly tame excess G peak and blend tiny warm olive/amber realism into bright sunlit grass
    filmic[..., 1] = np.clip(filmic[..., 1] - green_mask * (0.042 + 0.030 * luma), 0.0, 1.0)
    filmic[..., 0] = np.clip(filmic[..., 0] + green_mask * luma * 0.024, 0.0, 1.0)
    filmic[..., 2] = np.clip(filmic[..., 2] - green_mask * 0.010, 0.0, 1.0)

    # 4. Warm golden sunlit highlight kiss (keeps snow/limestone neutral-crisp, mid-high sun warm)
    hi_w = np.clip((luma - 0.55) / 0.35, 0.0, 1.0) * (1.0 - np.clip((luma - 0.90) / 0.10, 0.0, 1.0))
    filmic[..., 0] = np.clip(filmic[..., 0] + hi_w * 0.012, 0.0, 1.0)
    filmic[..., 2] = np.clip(filmic[..., 2] - hi_w * 0.008, 0.0, 1.0)

    return np.clip(np.round(filmic * 255.0), 0, 255).astype(np.uint8)


def main() -> int:
    lut = build_lut(32)
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(lut, mode="RGB").save(OUT_PATH, format="PNG")
    print(f"Wrote 3D LUT {lut.shape[1]}x{lut.shape[0]} to {OUT_PATH}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
