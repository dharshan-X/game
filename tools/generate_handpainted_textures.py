#!/usr/bin/env python3
"""
Procedural Hand-Painted Gouache Texture Generator for Open-World Terrain & Foliage.

Generates 100% seamless toroidal 1024x1024 terrain & bark material sets (albedo, normal,
roughness, height) plus 1024x1024 RGBA alpha-bled hand-painted foliage, flower, fern,
and grass atlases using layered directional brushstrokes, Voronoi fracture sculpting,
and vectorized Kuwahara painterly filtering.
"""

from __future__ import annotations

import math
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage

ROOT = Path(__file__).resolve().parents[1]
TERRAIN_TEX_DIR = ROOT / "assets" / "textures" / "terrain"
FOLIAGE_TEX_DIR = ROOT / "assets" / "textures" / "foliage"


# ---------------------------------------------------------------------------
# Core Painterly & Toroidal Math Utilities
# ---------------------------------------------------------------------------


def srgb_hex(hex_str: str) -> np.ndarray:
    h = hex_str.lstrip("#")
    return np.array([int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)], dtype=np.float32) / 255.0


def lerp_color(a: np.ndarray, b: np.ndarray, t: np.ndarray) -> np.ndarray:
    t_exp = np.clip(t, 0.0, 1.0)[..., None]
    return a * (1.0 - t_exp) + b * t_exp


def periodic_value_noise(size: int, cells: int, rng: np.random.Generator) -> np.ndarray:
    """Exact tileable smooth lattice value noise on [0, size)."""
    grid = rng.random((cells, cells), dtype=np.float32)
    idx = np.arange(size, dtype=np.float32) * (cells / float(size))
    i0 = np.floor(idx).astype(np.int32) % cells
    i1 = (i0 + 1) % cells
    f = idx - np.floor(idx)
    # Quintic Perlin smootherstep
    u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)

    g00 = grid[np.ix_(i0, i0)]
    g10 = grid[np.ix_(i1, i0)]
    g01 = grid[np.ix_(i0, i1)]
    g11 = grid[np.ix_(i1, i1)]

    uy = u[:, None]
    ux = u[None, :]
    nx0 = g00 * (1.0 - uy) + g10 * uy
    nx1 = g01 * (1.0 - uy) + g11 * uy
    return nx0 * (1.0 - ux) + nx1 * ux


def periodic_fbm(
    size: int,
    base_cells: int,
    octaves: int,
    rng: np.random.Generator,
    persistence: float = 0.52,
) -> np.ndarray:
    acc = np.zeros((size, size), dtype=np.float32)
    amp = 1.0
    norm = 0.0
    cells = base_cells
    for _ in range(octaves):
        if cells > size // 2:
            break
        acc += amp * periodic_value_noise(size, cells, rng)
        norm += amp
        amp *= persistence
        cells *= 2
    out = acc / max(norm, 1e-6)
    mn, mx = float(out.min()), float(out.max())
    return (out - mn) / max(mx - mn, 1e-6)


def periodic_worley(
    size: int,
    cells: int,
    rng: np.random.Generator,
    jitter: float = 0.85,
) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    """
    Tileable Worley/Voronoi cellular distance fields:
    Returns (f1_dist, edge_dist_f2_minus_f1, cell_id_value [0..1]).
    """
    pts_y = rng.uniform(0.5 - 0.5 * jitter, 0.5 + 0.5 * jitter, (cells, cells)).astype(np.float32)
    pts_x = rng.uniform(0.5 - 0.5 * jitter, 0.5 + 0.5 * jitter, (cells, cells)).astype(np.float32)
    cell_val = rng.random((cells, cells), dtype=np.float32)

    coord = np.arange(size, dtype=np.float32) * (cells / float(size))
    ci = np.floor(coord).astype(np.int32)
    cf = coord - np.floor(coord)

    cy_grid, cx_grid = np.meshgrid(ci, ci, indexing="ij")
    fy_grid, fx_grid = np.meshgrid(cf, cf, indexing="ij")

    f1 = np.full((size, size), 1e9, dtype=np.float32)
    f2 = np.full((size, size), 1e9, dtype=np.float32)
    best_id = np.zeros((size, size), dtype=np.float32)

    for dy in (-1, 0, 1):
        ny = (cy_grid + dy) % cells
        for dx in (-1, 0, 1):
            nx = (cx_grid + dx) % cells
            py = dy + pts_y[ny, nx] - fy_grid
            px = dx + pts_x[ny, nx] - fx_grid
            d = np.sqrt(px * px + py * py)
            cid = cell_val[ny, nx]

            mask1 = d < f1
            f2 = np.where(mask1, f1, np.minimum(f2, d))
            f1 = np.where(mask1, d, f1)
            best_id = np.where(mask1, cid, best_id)

    edge = np.clip(f2 - f1, 0.0, 1.0)
    return f1, edge, best_id


def kuwahara_painterly(img: np.ndarray, radius: int = 3, sharpness: float = 10.0) -> np.ndarray:
    """
    Fast vectorized 4-quadrant Kuwahara filter with wrap boundary mode (preserves seamless tiling).
    Turns noisy detail into crisp flat-brushed gouache paint planes!
    """
    if radius <= 0:
        return img
    k = radius + 1
    lum = 0.299 * img[..., 0] + 0.587 * img[..., 1] + 0.114 * img[..., 2]
    lum_sq = lum * lum

    # 4 quadrant box means via shifted uniform_filter with wrap mode
    means_rgb = []
    vars_l = []
    half_minus = -(k // 2)
    half_plus = k - (k // 2) - 1
    shifts = [
        (half_minus, half_minus),
        (half_minus, half_plus),
        (half_plus, half_minus),
        (half_plus, half_plus),
    ]

    base_mean_l = ndimage.uniform_filter(lum, size=k, mode="wrap")
    base_mean_l2 = ndimage.uniform_filter(lum_sq, size=k, mode="wrap")
    base_var = np.maximum(base_mean_l2 - base_mean_l * base_mean_l, 1e-6)
    base_rgb = np.stack(
        [ndimage.uniform_filter(img[..., c], size=k, mode="wrap") for c in range(3)],
        axis=-1,
    )

    for sy, sx in shifts:
        means_rgb.append(np.roll(base_rgb, shift=(sy, sx, 0), axis=(0, 1, 2)))
        vars_l.append(np.roll(base_var, shift=(sy, sx), axis=(0, 1)))

    var_stack = np.stack(vars_l, axis=-1)  # (H, W, 4)
    rgb_stack = np.stack(means_rgb, axis=-2)  # (H, W, 4, 3)

    weights = 1.0 / np.power(var_stack + 1e-4, sharpness * 0.5)
    weights /= np.sum(weights, axis=-1, keepdims=True)
    out = np.sum(rgb_stack * weights[..., None], axis=-2)
    return np.clip(out, 0.0, 1.0)


def height_to_normal(height: np.ndarray, strength: float = 3.0, wrap: bool = True) -> np.ndarray:
    """Compute tangent-space OpenGL (+Y up) normal map RGB [0..1] from height [0..1]."""
    mode = "wrap" if wrap else "nearest"
    dx = ndimage.sobel(height, axis=1, mode=mode) * (strength / 8.0)
    dy = ndimage.sobel(height, axis=0, mode=mode) * (strength / 8.0)
    nx = -dx
    ny = dy  # OpenGL +Y convention: brighter top => +Y
    nz = np.ones_like(height)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    n = np.stack([nx * inv_len, ny * inv_len, nz * inv_len], axis=-1)
    return np.clip(n * 0.5 + 0.5, 0.0, 1.0)


def dilate_rgba_colors(rgba: np.ndarray) -> np.ndarray:
    """
    Bleed nearest opaque pixel RGB values into transparent regions so mipmaps
    never exhibit dark or white halo fringes around alpha-cutout foliage!
    """
    alpha = rgba[..., 3]
    opaque_mask = alpha > 0.25
    if not np.any(opaque_mask):
        return rgba
    _, indices = ndimage.distance_transform_edt(~opaque_mask, return_indices=True)
    out = rgba.copy()
    for c in range(3):
        bled = rgba[..., c][indices[0], indices[1]]
        out[..., c] = np.where(opaque_mask, rgba[..., c], bled)
    return out


def save_rgb(arr: np.ndarray, path: Path) -> None:
    if not np.all(np.isfinite(arr)):
        raise ValueError(f"Non-finite values in RGB texture {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    u8 = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(u8, mode="RGB").save(path, optimize=True)


def save_gray(arr: np.ndarray, path: Path) -> None:
    if not np.all(np.isfinite(arr)):
        raise ValueError(f"Non-finite values in grayscale texture {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    u8 = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(u8, mode="L").save(path, optimize=True)


def save_rgba(arr: np.ndarray, path: Path) -> None:
    if not np.all(np.isfinite(arr)):
        raise ValueError(f"Non-finite values in RGBA texture {path}")
    path.parent.mkdir(parents=True, exist_ok=True)
    bled = dilate_rgba_colors(arr)
    u8 = np.clip(bled * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(u8, mode="RGBA").save(path, optimize=True)


def stamp_toroidal_strokes(
    canvas: np.ndarray,
    height_canvas: np.ndarray,
    rng: np.random.Generator,
    count: int,
    length_range: tuple[float, float],
    width_range: tuple[float, float],
    angle_field: np.ndarray,
    palette: list[np.ndarray],
    opacity_range: tuple[float, float] = (0.45, 0.88),
    height_boost: float = 0.12,
    taper_tip: bool = True,
) -> None:
    """
    Splat thousands of tapered gouache brush strokes seamlessly across a toroidal canvas.
    """
    size = canvas.shape[0]
    ys = rng.integers(0, size, size=count)
    xs = rng.integers(0, size, size=count)
    lengths = rng.uniform(length_range[0], length_range[1], size=count)
    widths = rng.uniform(width_range[0], width_range[1], size=count)
    opacities = rng.uniform(opacity_range[0], opacity_range[1], size=count)
    pal_idx = rng.integers(0, len(palette), size=count)
    hue_jit = rng.uniform(-0.04, 0.05, size=(count, 3)).astype(np.float32)
    angle_jit = rng.uniform(-0.35, 0.35, size=count)

    for i in range(count):
        cy, cx = int(ys[i]), int(xs[i])
        L = float(lengths[i])
        W = float(widths[i])
        ang = float(angle_field[cy, cx] + angle_jit[i])
        rad = int(math.ceil(max(L, W))) + 2

        yy = np.arange(-rad, rad + 1, dtype=np.float32)[:, None]
        xx = np.arange(-rad, rad + 1, dtype=np.float32)[None, :]

        ca, sa = math.cos(ang), math.sin(ang)
        u = xx * ca + yy * sa  # along stroke [-L..L]
        v = -xx * sa + yy * ca  # across stroke [-W..W]

        un = u / max(L, 1e-3)
        if taper_tip:
            # Blade/filbert taper: broad base, pointed tip
            t_along = np.clip(un * 0.5 + 0.5, 0.0, 1.0)
            local_w = W * np.clip(1.0 - 0.65 * (t_along ** 1.4), 0.12, 1.0)
            tip_shade = t_along
        else:
            local_w = W * np.clip(1.0 - 0.25 * un * un, 0.35, 1.0)
            tip_shade = np.clip(0.5 + 0.25 * un, 0.0, 1.0)

        vn = v / np.maximum(local_w, 1e-3)
        dist2 = un * un + vn * vn
        mask = np.clip((1.0 - dist2) * 2.2, 0.0, 1.0)
        if not np.any(mask > 0.01):
            continue

        # Subtle bristle ridge & wet pigment edge
        bristle = 0.92 + 0.14 * np.sin(vn * 6.5)
        alpha = mask * float(opacities[i])

        base_col = np.clip(palette[int(pal_idx[i])] + hue_jit[i], 0.0, 1.0)
        stroke_col = np.clip(
            base_col[None, None, :] * (0.84 + 0.28 * tip_shade[..., None]) * bristle[..., None],
            0.0,
            1.0,
        )

        ty = (cy + np.arange(-rad, rad + 1)) % size
        tx = (cx + np.arange(-rad, rad + 1)) % size
        patch = canvas[np.ix_(ty, tx)]
        canvas[np.ix_(ty, tx)] = patch * (1.0 - alpha[..., None]) + stroke_col * alpha[..., None]

        h_patch = height_canvas[np.ix_(ty, tx)]
        height_canvas[np.ix_(ty, tx)] = np.clip(
            h_patch * (1.0 - 0.5 * alpha) + (h_patch + height_boost * mask * tip_shade) * (0.5 * alpha) + height_boost * alpha * 0.4,
            0.0,
            1.0,
        )


# ---------------------------------------------------------------------------
# 1. Seamless Terrain Material Sets (1024x1024)
# ---------------------------------------------------------------------------


def generate_grass_meadow_texture(size: int = 1024) -> None:
    rng = np.random.default_rng(101)
    macro = periodic_fbm(size, 4, 5, rng)
    detail = periodic_fbm(size, 12, 4, rng)
    flow = (periodic_fbm(size, 3, 3, rng) - 0.5) * 1.3 - 1.15  # upward windswept slant

    deep_emerald = srgb_hex("#224f31")
    lush_green = srgb_hex("#3f7c37")
    sunlit_sage = srgb_hex("#6ea743")
    golden_tip = srgb_hex("#9ec953")

    canvas = lerp_color(deep_emerald, lush_green, np.clip(macro * 1.2, 0.0, 1.0))
    canvas = lerp_color(canvas, sunlit_sage, np.clip((macro - 0.35) * 1.35 * detail, 0.0, 1.0))
    height = 0.30 + 0.25 * macro + 0.15 * detail

    # Broad gouache underpainting strokes
    stamp_toroidal_strokes(
        canvas,
        height,
        rng,
        count=1400,
        length_range=(22.0, 44.0),
        width_range=(7.0, 14.0),
        angle_field=flow,
        palette=[deep_emerald, lush_green, srgb_hex("#316834"), srgb_hex("#538f3c")],
        opacity_range=(0.45, 0.78),
        height_boost=0.10,
        taper_tip=False,
    )
    # Crisp painted grass blade tufts
    stamp_toroidal_strokes(
        canvas,
        height,
        rng,
        count=3800,
        length_range=(14.0, 32.0),
        width_range=(2.2, 4.8),
        angle_field=flow,
        palette=[lush_green, sunlit_sage, golden_tip, srgb_hex("#7bb548"), srgb_hex("#2f6735")],
        opacity_range=(0.55, 0.90),
        height_boost=0.18,
        taper_tip=True,
    )
    # Tiny clover & sun-fleck highlights
    stamp_toroidal_strokes(
        canvas,
        height,
        rng,
        count=650,
        length_range=(4.0, 8.0),
        width_range=(3.0, 5.5),
        angle_field=flow * 0.2,
        palette=[srgb_hex("#87c152"), srgb_hex("#b7db68"), srgb_hex("#e8e29b")],
        opacity_range=(0.50, 0.82),
        height_boost=0.14,
        taper_tip=False,
    )

    canvas = kuwahara_painterly(canvas, radius=2, sharpness=12.0)
    height = np.clip(ndimage.gaussian_filter(height, sigma=0.8, mode="wrap"), 0.0, 1.0)
    normal = height_to_normal(height, strength=2.6, wrap=True)
    roughness = np.clip(0.86 - 0.16 * height + 0.06 * detail, 0.45, 0.96)

    out_dir = TERRAIN_TEX_DIR / "grass_meadow"
    save_rgb(canvas, out_dir / "albedo.png")
    save_rgb(normal, out_dir / "normal.png")
    save_gray(roughness, out_dir / "roughness.png")
    save_gray(height, out_dir / "height.png")


def warp_periodic(field: np.ndarray, wx: np.ndarray, wy: np.ndarray, amp_px: float) -> np.ndarray:
    """Domain-warp a periodic 2D array seamlessly using pixel offsets (wx, wy) in [-0.5..0.5]."""
    size = field.shape[0]
    yy, xx = np.meshgrid(np.arange(size, dtype=np.float32), np.arange(size, dtype=np.float32), indexing="ij")
    coords = np.array([(yy + wy * amp_px) % size, (xx + wx * amp_px) % size])
    return ndimage.map_coordinates(field, coords, order=1, mode="wrap")


def generate_dirt_trail_texture(size: int = 1024) -> None:
    rng = np.random.default_rng(202)
    macro = periodic_fbm(size, 4, 5, rng)
    grain = periodic_fbm(size, 16, 4, rng)
    flow = (periodic_fbm(size, 3, 3, rng) - 0.5) * 0.7

    dark_loam = srgb_hex("#4e3626")
    warm_earth = srgb_hex("#7e5c3f")
    ochre_dust = srgb_hex("#a8835b")
    sun_sand = srgb_hex("#c7a67b")

    canvas = lerp_color(dark_loam, warm_earth, np.clip(macro * 1.25, 0.0, 1.0))
    canvas = lerp_color(canvas, ochre_dust, np.clip((macro - 0.28) * 1.35, 0.0, 1.0))
    canvas = lerp_color(canvas, sun_sand, np.clip((grain - 0.60) * 1.35, 0.0, 1.0))
    height = 0.28 + 0.24 * macro + 0.12 * grain

    # Layered gouache earth & wheel-rut brushstrokes
    stamp_toroidal_strokes(
        canvas,
        height,
        rng,
        count=2400,
        length_range=(20.0, 48.0),
        width_range=(6.0, 15.0),
        angle_field=flow,
        palette=[dark_loam, warm_earth, ochre_dust, srgb_hex("#8f6b4b"), srgb_hex("#654731")],
        opacity_range=(0.45, 0.78),
        height_boost=0.09,
        taper_tip=False,
    )

    # Organic hand-painted rounded trail stones & fine gravel clusters (no sharp polygon cells!)
    stone_Colors = [srgb_hex("#8f8172"), srgb_hex("#a89985"), srgb_hex("#756b63"), srgb_hex("#b9aa94")]
    for count, r_range, clumping in [(95, (10.0, 22.0), True), (240, (4.5, 9.5), False)]:
        for _ in range(count):
            cy = int(rng.integers(0, size))
            cx = int(rng.integers(0, size))
            # Cluster larger stones naturally toward soil pockets
            if clumping and macro[cy, cx] > 0.62 and rng.random() < 0.72:
                continue
            rx = float(rng.uniform(*r_range))
            ry = rx * float(rng.uniform(0.62, 0.92))
            ang = float(rng.uniform(0.0, math.pi))
            rad = int(math.ceil(max(rx, ry))) + 4

            yy = np.arange(-rad, rad + 1, dtype=np.float32)[:, None]
            xx = np.arange(-rad, rad + 1, dtype=np.float32)[None, :]
            ca, sa = math.cos(ang), math.sin(ang)
            u = (xx * ca + yy * sa) / rx
            v = (-xx * sa + yy * ca) / ry
            # Subtle organic wobble so stones look hand-painted, not perfect ellipses
            wobble = 1.0 + 0.10 * np.sin(np.arctan2(v, u) * 3.0 + float(rng.uniform(0, 6.28)))
            r2 = (u * u + v * v) / (wobble * wobble)

            mask = np.clip((1.0 - r2) * 3.8, 0.0, 1.0)
            shadow_ring = np.clip((1.28 - r2) * 2.5, 0.0, 1.0) * (1.0 - mask)
            if not np.any(mask > 0.02):
                continue

            dome = np.sqrt(np.clip(1.0 - r2, 0.0, 1.0))
            light = np.clip((-0.55 * u - 0.65 * v) * 0.55 + 0.55 * dome, 0.0, 1.0)
            base_s = stone_Colors[int(rng.integers(0, len(stone_Colors)))]
            scol = lerp_color(base_s * 0.68, np.clip(base_s * 1.24, 0.0, 1.0), light)

            ty = (cy + np.arange(-rad, rad + 1)) % size
            tx = (cx + np.arange(-rad, rad + 1)) % size
            patch = canvas[np.ix_(ty, tx)]
            # Soil crevice shadow around embedded stone
            patch = lerp_color(patch, srgb_hex("#342218"), shadow_ring * 0.55)
            canvas[np.ix_(ty, tx)] = patch * (1.0 - mask[..., None] * 0.92) + scol * (mask[..., None] * 0.92)
            height[np.ix_(ty, tx)] = np.clip(
                height[np.ix_(ty, tx)] - 0.08 * shadow_ring + 0.30 * dome * mask,
                0.0,
                1.0,
            )

    canvas = kuwahara_painterly(canvas, radius=3, sharpness=11.0)
    normal = height_to_normal(height, strength=3.0, wrap=True)
    roughness = np.clip(0.90 - 0.20 * height + 0.05 * grain, 0.48, 0.97)

    out_dir = TERRAIN_TEX_DIR / "dirt_trail"
    save_rgb(canvas, out_dir / "albedo.png")
    save_rgb(normal, out_dir / "normal.png")
    save_gray(roughness, out_dir / "roughness.png")
    save_gray(height, out_dir / "height.png")


def generate_cliff_rock_texture(size: int = 1024) -> None:
    """
    Stratified Ghibli / BotW hand-painted cliff stone: bold chiseled sedimentary rock shelves,
    domain-warped angular shear planes, crisp sunlit upper ledges, and cool slate-indigo crevices.
    """
    rng = np.random.default_rng(303)
    wx = periodic_fbm(size, 3, 4, rng) - 0.5
    wy = periodic_fbm(size, 4, 4, rng) - 0.5

    # Ridged multi-octave rock forms + tilted sedimentary strata ledges
    fbm_a = periodic_fbm(size, 4, 5, rng)
    fbm_b = periodic_fbm(size, 8, 4, rng)
    ridged_a = 1.0 - np.abs(fbm_a * 2.0 - 1.0)
    ridged_b = 1.0 - np.abs(fbm_b * 2.0 - 1.0)

    yy, xx = np.meshgrid(
        np.linspace(0.0, 1.0, size, endpoint=False, dtype=np.float32),
        np.linspace(0.0, 1.0, size, endpoint=False, dtype=np.float32),
        indexing="ij",
    )
    # Periodic strata (3 horizontal + 1 gentle diagonal harmonic -> exact seamless wrap!)
    strata_phase = (3.0 * yy + 1.0 * xx) + 0.28 * wx + 0.20 * wy
    strata_saw = strata_phase * 5.0 - np.floor(strata_phase * 5.0)
    strata_ledge = np.clip(1.0 - np.abs(strata_saw - 0.35) * 2.2, 0.0, 1.0)

    # Warped large block shear fractures (anisotropically stretched horizontally!)
    _, edge_raw, cid_raw = periodic_worley(size, 6, rng, jitter=0.75)
    edge_stretched = np.repeat(edge_raw[::2, :], 2, axis=0)
    cid_stretched = np.repeat(cid_raw[::2, :], 2, axis=0)
    edge_warped = warp_periodic(edge_stretched, wx, wy, amp_px=110.0)
    cid_warped = warp_periodic(cid_stretched, wx, wy, amp_px=110.0)

    rock_height = (
        0.34 * strata_ledge
        + 0.30 * warp_periodic(ridged_a, wx, wy, amp_px=75.0)
        + 0.20 * ridged_b
        + 0.16 * np.clip(edge_warped * 2.2, 0.0, 1.0)
    )
    # Sculpt crisp planar rock facets
    terraced = np.floor(rock_height * 6.0) / 6.0
    rock_height = 0.50 * rock_height + 0.50 * ndimage.gaussian_filter(terraced, sigma=2.5, mode="wrap")
    rock_height = (rock_height - rock_height.min()) / max(float(rock_height.max() - rock_height.min()), 1e-5)

    normal = height_to_normal(rock_height, strength=4.6, wrap=True)
    ny = normal[..., 1] * 2.0 - 1.0
    nx = normal[..., 0] * 2.0 - 1.0

    deep_crevice = srgb_hex("#29303e")
    cool_slate = srgb_hex("#535f72")
    mid_stone = srgb_hex("#7b7874")
    warm_limestone = srgb_hex("#afa491")
    edge_highlight = srgb_hex("#d8ceb9")
    ledge_moss = srgb_hex("#4d803b")

    canvas = lerp_color(cool_slate, mid_stone, np.clip(cid_warped * 0.6 + fbm_a * 0.5, 0.0, 1.0))
    canvas = lerp_color(canvas, warm_limestone, np.clip(ny * 1.15 + 0.32 * strata_ledge, 0.0, 1.0))
    canvas = lerp_color(canvas, cool_slate * 0.85, np.clip(-ny * 1.15 - 0.25 * nx, 0.0, 1.0))

    # Broad gouache chisel strokes along rock strata angle
    chisel_flow = np.full((size, size), -0.32, dtype=np.float32) + wx * 0.5
    stamp_toroidal_strokes(
        canvas,
        rock_height,
        rng,
        count=1500,
        length_range=(26.0, 56.0),
        width_range=(8.0, 18.0),
        angle_field=chisel_flow,
        palette=[cool_slate, mid_stone, warm_limestone, srgb_hex("#696c73"), srgb_hex("#968e80")],
        opacity_range=(0.30, 0.58),
        height_boost=0.04,
        taper_tip=False,
    )

    # Crisp dark rock fissures only along major shear lines & overhang undercuts
    fissure = np.maximum(
        np.clip((0.065 - edge_warped) * 16.0, 0.0, 1.0),
        np.clip((-ny - 0.52) * 3.0, 0.0, 1.0) * 0.75,
    )
    canvas = lerp_color(canvas, deep_crevice, fissure * 0.85)

    lap = ndimage.laplace(rock_height, mode="wrap")
    ridge = np.clip(-lap * 10.0, 0.0, 1.0) * np.clip(rock_height - 0.32, 0.0, 1.0)
    canvas = lerp_color(canvas, edge_highlight, ridge * 0.68)

    moss_mask = np.clip((ny - 0.42) * 2.8, 0.0, 1.0) * np.clip((fbm_b - 0.52) * 3.2, 0.0, 1.0)
    canvas = lerp_color(canvas, ledge_moss, moss_mask * 0.50)

    canvas = kuwahara_painterly(canvas, radius=3, sharpness=13.5)
    roughness = np.clip(0.84 - 0.18 * ridge + 0.08 * fissure, 0.42, 0.96)

    out_dir = TERRAIN_TEX_DIR / "cliff_rock"
    save_rgb(canvas, out_dir / "albedo.png")
    save_rgb(normal, out_dir / "normal.png")
    save_gray(roughness, out_dir / "roughness.png")
    save_gray(rock_height, out_dir / "height.png")


def generate_forest_moss_texture(size: int = 1024) -> None:
    rng = np.random.default_rng(404)
    cushions_f1, cushions_edge, _ = periodic_worley(size, 10, rng, jitter=0.9)
    macro = periodic_fbm(size, 5, 5, rng)
    detail = periodic_fbm(size, 18, 4, rng)
    flow = (periodic_fbm(size, 4, 3, rng) - 0.5) * math.pi

    damp_soil = srgb_hex("#35281f")
    deep_moss = srgb_hex("#1f4d2e")
    velvet_moss = srgb_hex("#3d7837")
    bright_moss = srgb_hex("#6da642")

    mound = np.clip(1.0 - cushions_f1 * 1.15, 0.0, 1.0) * (0.55 + 0.45 * macro)
    canvas = lerp_color(damp_soil, deep_moss, np.clip(mound * 2.0 + 0.25, 0.0, 1.0))
    canvas = lerp_color(canvas, velvet_moss, np.clip(mound * 1.4, 0.0, 1.0))
    canvas = lerp_color(canvas, bright_moss, np.clip((mound - 0.42) * 1.7 * detail, 0.0, 1.0))
    height = np.clip(0.20 + 0.58 * mound + 0.16 * detail - 0.1 * np.clip(0.1 - cushions_edge, 0.0, 0.1), 0.0, 1.0)

    # Velvety moss tufts & occasional fallen amber woodland leaves
    stamp_toroidal_strokes(
        canvas,
        height,
        rng,
        count=2400,
        length_range=(8.0, 18.0),
        width_range=(3.5, 7.5),
        angle_field=flow,
        palette=[deep_moss, velvet_moss, bright_moss, srgb_hex("#538d3b")],
        opacity_range=(0.50, 0.85),
        height_boost=0.12,
        taper_tip=False,
    )
    stamp_toroidal_strokes(
        canvas,
        height,
        rng,
        count=260,
        length_range=(9.0, 15.0),
        width_range=(4.5, 7.5),
        angle_field=flow,
        palette=[srgb_hex("#b87b35"), srgb_hex("#965b28"), srgb_hex("#cfa048")],
        opacity_range=(0.65, 0.90),
        height_boost=0.10,
        taper_tip=True,
    )

    canvas = kuwahara_painterly(canvas, radius=2, sharpness=11.0)
    normal = height_to_normal(height, strength=3.0, wrap=True)
    roughness = np.clip(0.91 - 0.14 * height, 0.55, 0.98)

    out_dir = TERRAIN_TEX_DIR / "forest_moss"
    save_rgb(canvas, out_dir / "albedo.png")
    save_rgb(normal, out_dir / "normal.png")
    save_gray(roughness, out_dir / "roughness.png")
    save_gray(height, out_dir / "height.png")


# ---------------------------------------------------------------------------
# 2. Seamless Hand-Painted Tree Bark Textures (1024x1024)
# ---------------------------------------------------------------------------


def generate_bark_textures(size: int = 1024) -> None:
    # --- A. Ancient Oak Bark (crisp sinuous vertical bark ridges + gouache brushwork) ---
    rng = np.random.default_rng(505)
    wx = periodic_fbm(size, 4, 4, rng) - 0.5
    wy = periodic_fbm(size, 3, 3, rng) - 0.5
    xx = np.linspace(0.0, 1.0, size, endpoint=False, dtype=np.float32)[None, :]
    yy = np.linspace(0.0, 1.0, size, endpoint=False, dtype=np.float32)[:, None]

    # Sinuous vertical bark channels (14 primary ridges around trunk circumference)
    ridge_phase = xx * 14.0 + wx * 2.4 + 0.35 * np.sin(yy * 2.0 * math.pi * 2.0)
    ridges = 0.5 + 0.5 * np.cos(ridge_phase * 2.0 * math.pi)
    # Flatten plate tops & sharpen V-grooves
    plates = np.clip(ridges ** 0.58, 0.0, 1.0)
    cross_cracks = periodic_fbm(size, 12, 4, rng)
    oak_h = np.clip(0.74 * plates + 0.26 * cross_cracks, 0.0, 1.0)
    oak_h = warp_periodic(oak_h, wx, wy, amp_px=26.0)

    fissure = srgb_hex("#241916")
    mid_bark = srgb_hex("#5b4537")
    sun_plate = srgb_hex("#876c56")
    ridge_hi = srgb_hex("#b09479")

    oak_col = lerp_color(fissure, mid_bark, np.clip(oak_h * 1.8, 0.0, 1.0))
    oak_col = lerp_color(oak_col, sun_plate, np.clip((oak_h - 0.42) * 1.9, 0.0, 1.0))
    oak_col = lerp_color(oak_col, ridge_hi, np.clip((oak_h - 0.76) * 3.0, 0.0, 1.0))

    # Crisp vertical gouache bark brushstrokes
    vert_flow = np.full((size, size), math.pi * 0.5, dtype=np.float32) + wx * 0.35
    stamp_toroidal_strokes(
        oak_col,
        oak_h,
        rng,
        count=2600,
        length_range=(28.0, 64.0),
        width_range=(4.0, 9.5),
        angle_field=vert_flow,
        palette=[fissure, mid_bark, sun_plate, ridge_hi, srgb_hex("#6d5544"), srgb_hex("#476838")],
        opacity_range=(0.42, 0.78),
        height_boost=0.06,
        taper_tip=True,
    )
    oak_col = kuwahara_painterly(oak_col, radius=2, sharpness=13.0)
    oak_n = height_to_normal(oak_h, strength=4.5, wrap=True)

    out_oak = FOLIAGE_TEX_DIR / "bark_oak"
    save_rgb(oak_col, out_oak / "albedo.png")
    save_rgb(oak_n, out_oak / "normal.png")
    save_gray(np.clip(0.88 - 0.16 * oak_h, 0.55, 0.96), out_oak / "roughness.png")

    # --- B. Silver Birch Bark ---
    rng = np.random.default_rng(606)
    peel_base = periodic_fbm(size, 8, 4, rng)
    horiz_streaks = ndimage.gaussian_filter(periodic_fbm(size, 28, 3, rng), sigma=(1.6, 22.0), mode="wrap")
    horiz_streaks = (horiz_streaks - horiz_streaks.min()) / max(float(horiz_streaks.max() - horiz_streaks.min()), 1e-5)
    dark_knots = ndimage.gaussian_filter(periodic_fbm(size, 10, 4, rng), sigma=(4.0, 9.0), mode="wrap")
    dark_knots = (dark_knots - dark_knots.min()) / max(float(dark_knots.max() - dark_knots.min()), 1e-5)

    ivory = srgb_hex("#e2dcd0")
    warm_cream = srgb_hex("#c8bfb0")
    amber_peel = srgb_hex("#9c603d")
    charcoal_dash = srgb_hex("#2c2523")

    birch_col = lerp_color(warm_cream, ivory, np.clip(peel_base * 1.3, 0.0, 1.0))
    peel_mask = np.clip((dark_knots - 0.68) * 6.0, 0.0, 1.0)
    birch_col = lerp_color(birch_col, amber_peel, peel_mask * 0.85)
    lenticels = np.clip((horiz_streaks - 0.72) * 8.0, 0.0, 1.0)
    birch_col = lerp_color(birch_col, charcoal_dash, np.maximum(lenticels * 0.85, np.clip((dark_knots - 0.77) * 9.0, 0.0, 1.0)))
    birch_col = kuwahara_painterly(birch_col, radius=2, sharpness=11.0)

    birch_h = np.clip(0.65 - 0.35 * lenticels - 0.25 * peel_mask + 0.15 * peel_base, 0.0, 1.0)
    birch_n = height_to_normal(birch_h, strength=2.8, wrap=True)
    out_birch = FOLIAGE_TEX_DIR / "bark_birch"
    save_rgb(birch_col, out_birch / "albedo.png")
    save_rgb(birch_n, out_birch / "normal.png")
    save_gray(np.clip(0.80 + 0.12 * lenticels, 0.50, 0.95), out_birch / "roughness.png")

    # --- C. Highland Pine Bark ---
    rng = np.random.default_rng(707)
    _, scale_edge, scale_id = periodic_worley(size, 12, rng, jitter=0.82)
    # Stretch slightly along Y via vertical blur + re-sharpen
    plate_h = np.clip(scale_edge * 2.4, 0.0, 1.0)
    plate_h = ndimage.gaussian_filter(plate_h, sigma=(4.5, 1.5), mode="wrap")
    plate_h = (plate_h - plate_h.min()) / max(float(plate_h.max() - plate_h.min()), 1e-5)

    pine_crevice = srgb_hex("#2a1815")
    pine_redbrown = srgb_hex("#6d4131")
    pine_warmplate = srgb_hex("#935e45")
    pine_sun = srgb_hex("#b07b5d")

    pine_col = lerp_color(pine_crevice, pine_redbrown, np.clip(plate_h * 2.0, 0.0, 1.0))
    pine_col = lerp_color(pine_col, pine_warmplate, np.clip((plate_h - 0.35) * 1.6 + 0.25 * scale_id, 0.0, 1.0))
    pine_col = lerp_color(pine_col, pine_sun, np.clip((plate_h - 0.72) * 2.4, 0.0, 1.0))
    pine_col = kuwahara_painterly(pine_col, radius=2, sharpness=12.0)
    pine_n = height_to_normal(plate_h, strength=3.8, wrap=True)

    out_pine = FOLIAGE_TEX_DIR / "bark_pine"
    save_rgb(pine_col, out_pine / "albedo.png")
    save_rgb(pine_n, out_pine / "normal.png")
    save_gray(np.clip(0.86 - 0.14 * plate_h, 0.55, 0.96), out_pine / "roughness.png")


# ---------------------------------------------------------------------------
# 3. Hand-Painted Foliage, Flower, Fern, & Grass RGBA Atlases
# ---------------------------------------------------------------------------


def paint_single_leaf(
    rgba: np.ndarray,
    height: np.ndarray,
    cx: float,
    cy: float,
    length: float,
    width: float,
    angle: float,
    base_col: np.ndarray,
    tip_col: np.ndarray,
    lobed: bool = False,
) -> None:
    """Paint an individual high-detail gouache leaf with midrib, bilateral shading, and crisp silhouette."""
    h_img, w_img = rgba.shape[:2]
    rad = int(math.ceil(max(length, width))) + 4
    x0, x1 = max(0, int(cx) - rad), min(w_img, int(cx) + rad + 1)
    y0, y1 = max(0, int(cy) - rad), min(h_img, int(cy) + rad + 1)
    if x1 <= x0 or y1 <= y0:
        return

    yy = np.arange(y0, y1, dtype=np.float32)[:, None] - cy
    xx = np.arange(x0, x1, dtype=np.float32)[None, :] - cx

    ca, sa = math.cos(angle), math.sin(angle)
    u = (xx * ca + yy * sa) / max(length, 1e-3)  # [-1..1] along midrib
    v = (-xx * sa + yy * ca) / max(width, 1e-3)

    t = u * 0.5 + 0.5  # 0 at petiole base -> 1 at leaf tip
    # Natural leaf profile: swells smoothly, tapers to acute painted tip
    sin_t = np.maximum(np.sin(np.clip(t, 0.0, 1.0) * math.pi), 0.0)
    envelope = (sin_t ** 0.78) * (1.0 - 0.22 * np.clip(t, 0.0, 1.0))
    if lobed:
        envelope *= 0.86 + 0.18 * np.sin(np.clip(t, 0.0, 1.0) * math.pi * 4.5)

    inside = (t >= 0.0) & (t <= 1.0)
    sdf = envelope - np.abs(v)
    alpha = np.where(inside, np.clip(sdf * width * 0.85, 0.0, 1.0), 0.0)
    if not np.any(alpha > 0.01):
        return

    # Gouache leaf shading: root->tip gradient, warm/cool half across midrib, subtle vein highlight
    col = lerp_color(base_col, tip_col, np.clip(t, 0.0, 1.0))
    side_shade = np.where(v >= 0.0, 1.07, 0.91)[..., None]
    midrib = np.exp(-((v * 5.5) ** 2)) * (1.0 - t * 0.6)
    vein_col = np.clip(tip_col * 1.16, 0.0, 1.0)
    col = np.clip(col * side_shade, 0.0, 1.0)
    col = lerp_color(col, vein_col, midrib * 0.42)

    # Subtle ambient drop shadow onto underlying leaves before compositing new leaf!
    sh_y0, sh_y1 = min(h_img, y0 + 3), min(h_img, y1 + 3)
    sh_h = sh_y1 - sh_y0
    if sh_h > 0:
        sh_alpha = alpha[:sh_h, :] * 0.20
        rgba[sh_y0:sh_y1, x0:x1, :3] *= (1.0 - sh_alpha[..., None])

    patch = rgba[y0:y1, x0:x1]
    out_a = alpha + patch[..., 3] * (1.0 - alpha)
    safe_a = np.maximum(out_a, 1e-6)
    out_rgb = (col * alpha[..., None] + patch[..., :3] * patch[..., 3:4] * (1.0 - alpha[..., None])) / safe_a[..., None]
    rgba[y0:y1, x0:x1, :3] = out_rgb
    rgba[y0:y1, x0:x1, 3] = out_a

    # Dome leaf height for normal map
    dome = np.clip(1.0 - (np.abs(v) / np.maximum(envelope, 1e-3)) ** 1.6, 0.0, 1.0)
    h_patch = height[y0:y1, x0:x1]
    height[y0:y1, x0:x1] = np.where(alpha > 0.3, np.clip(0.35 + 0.45 * dome + 0.15 * t, 0.0, 1.0), h_patch)


def draw_twig_skeleton(
    rgba: np.ndarray,
    points: list[tuple[float, float, float, float]],
    color_hex: str = "#4e392b",
) -> None:
    """Draw tapered woody twigs inside a quadrant before painting leaf clusters over them."""
    h_img, w_img = rgba.shape[:2]
    layer = Image.new("RGBA", (w_img, h_img), (0, 0, 0, 0))
    draw = ImageDraw.Draw(layer)
    c = tuple(int(v * 255) for v in srgb_hex(color_hex)) + (255,)
    for x0, y0, x1, y1 in points:
        draw.line([(x0, y0), (x1, y1)], fill=c, width=6)
    arr = np.asarray(layer, dtype=np.float32) / 255.0
    a = arr[..., 3:4]
    rgba[..., :3] = arr[..., :3] * a + rgba[..., :3] * (1.0 - a)
    rgba[..., 3:4] = a + rgba[..., 3:4] * (1.0 - a)


def generate_tree_leaves_atlas(size: int = 1024) -> None:
    """
    1024x1024 2x2 Quadrant Atlas:
      Q(0,0) Top-Left:     Lush Oak Broadleaf Bouquet
      Q(1,0) Top-Right:    Airy Sunlit Birch/Aspen Leaf Spray
      Q(0,1) Bottom-Left:  Stylized Highland Pine Needle Bough Fan
      Q(1,1) Bottom-Right: Dense Rounded Woodland Bush Leaf Cluster
    """
    half = size // 2
    rgba = np.zeros((size, size, 4), dtype=np.float32)
    height = np.full((size, size), 0.5, dtype=np.float32)
    rng = np.random.default_rng(808)

    # --- Q(0,0): Oak Broadleaf Bouquet (center 256, 256) ---
    cx0, cy0 = 256.0, 266.0
    draw_twig_skeleton(
        rgba,
        [(cx0, cy0 + 195, cx0, cy0 - 65), (cx0, cy0 + 65, cx0 - 115, cy0 - 55), (cx0, cy0 + 45, cx0 + 115, cy0 - 60)],
    )
    oak_layers = [
        (58, 28.0, 198.0, (52.0, 72.0), (28.0, 40.0), srgb_hex("#1b472d"), srgb_hex("#356f36")),
        (68, 18.0, 184.0, (46.0, 66.0), (26.0, 36.0), srgb_hex("#2d6634"), srgb_hex("#5ca03f")),
        (52, 10.0, 158.0, (40.0, 56.0), (22.0, 31.0), srgb_hex("#4d8d3b"), srgb_hex("#8dc44b")),
        (28, 5.0, 115.0, (32.0, 46.0), (19.0, 26.0), srgb_hex("#72ae43"), srgb_hex("#b2da5c")),
    ]
    for cnt, r0, r1, lr, wr, bcol, tcol in oak_layers:
        for i in range(cnt):
            ang = (i / cnt) * 2.0 * math.pi + float(rng.uniform(-0.28, 0.28))
            dist = float(rng.uniform(r0, r1))
            lx = np.clip(cx0 + math.cos(ang) * dist, 46.0, half - 46.0)
            ly = np.clip(cy0 + math.sin(ang) * dist * 0.93 - 10.0, 46.0, half - 46.0)
            leaf_ang = ang + float(rng.uniform(-0.45, 0.45))
            paint_single_leaf(
                rgba,
                height,
                lx,
                ly,
                float(rng.uniform(*lr)),
                float(rng.uniform(*wr)),
                leaf_ang,
                np.clip(bcol + rng.uniform(-0.04, 0.04, 3), 0.0, 1.0),
                np.clip(tcol + rng.uniform(-0.04, 0.05, 3), 0.0, 1.0),
                lobed=True,
            )

    # --- Q(1,0): Airy Sunlit Birch/Aspen Spray (center 768, 256) ---
    cx1, cy1 = 768.0, 268.0
    draw_twig_skeleton(
        rgba,
        [
            (cx1, cy1 + 195, cx1 - 10, cy1 - 115),
            (cx1 - 4, cy1 + 85, cx1 - 135, cy1 - 65),
            (cx1 - 2, cy1 + 55, cx1 + 135, cy1 - 75),
            (cx1 - 6, cy1 - 15, cx1 - 95, cy1 - 145),
            (cx1 - 6, cy1 - 20, cx1 + 95, cy1 - 145),
        ],
        color_hex="#68584b",
    )
    birch_layers = [
        (60, 32.0, 198.0, (34.0, 48.0), (21.0, 29.0), srgb_hex("#356d34"), srgb_hex("#6cab41")),
        (72, 22.0, 188.0, (30.0, 42.0), (19.0, 27.0), srgb_hex("#5a9a3d"), srgb_hex("#9ad04f")),
        (44, 12.0, 152.0, (26.0, 38.0), (17.0, 24.0), srgb_hex("#84bd47"), srgb_hex("#cce368")),
    ]
    for cnt, r0, r1, lr, wr, bcol, tcol in birch_layers:
        for i in range(cnt):
            ang = (i / cnt) * 2.0 * math.pi + float(rng.uniform(-0.35, 0.35))
            dist = float(rng.uniform(r0, r1))
            lx = np.clip(cx1 + math.cos(ang) * dist, half + 44.0, size - 44.0)
            ly = np.clip(cy1 + math.sin(ang) * dist * 0.94 - 12.0, 44.0, half - 44.0)
            paint_single_leaf(
                rgba,
                height,
                lx,
                ly,
                float(rng.uniform(*lr)),
                float(rng.uniform(*wr)),
                ang + float(rng.uniform(-0.55, 0.55)),
                np.clip(bcol + rng.uniform(-0.04, 0.04, 3), 0.0, 1.0),
                np.clip(tcol + rng.uniform(-0.04, 0.05, 3), 0.0, 1.0),
                lobed=False,
            )

    # --- Q(0,1): Highland Pine Needle Bough Fan (center 256, 768) ---
    cx2, cy2 = 256.0, 945.0
    draw_twig_skeleton(
        rgba,
        [
            (cx2, cy2 + 45, cx2, cy2 - 310),
            (cx2, cy2 - 50, cx2 - 160, cy2 - 205),
            (cx2, cy2 - 50, cx2 + 160, cy2 - 205),
            (cx2, cy2 - 155, cx2 - 125, cy2 - 310),
            (cx2, cy2 - 155, cx2 + 125, cy2 - 310),
        ],
        color_hex="#543528",
    )
    pine_layers = [
        (110, srgb_hex("#163d2f"), srgb_hex("#2a6044"), (48.0, 74.0), (8.5, 13.0)),
        (120, srgb_hex("#21533b"), srgb_hex("#458352"), (42.0, 64.0), (7.5, 11.5)),
        (70, srgb_hex("#387349"), srgb_hex("#6ea95c"), (32.0, 50.0), (6.5, 9.5)),
    ]
    for cnt, bcol, tcol, lr, wr in pine_layers:
        for _ in range(cnt):
            fan_ang = float(rng.uniform(-math.pi * 0.90, -math.pi * 0.10))
            rad_d = float(rng.uniform(40.0, 345.0))
            lx = np.clip(cx2 + math.cos(fan_ang) * rad_d * 0.72, 42.0, half - 42.0)
            ly = np.clip(cy2 + math.sin(fan_ang) * rad_d, half + 42.0, size - 42.0)
            needle_ang = fan_ang + float(rng.uniform(-0.42, 0.42))
            paint_single_leaf(
                rgba,
                height,
                lx,
                ly,
                float(rng.uniform(*lr)),
                float(rng.uniform(*wr)),
                needle_ang,
                np.clip(bcol + rng.uniform(-0.03, 0.03, 3), 0.0, 1.0),
                np.clip(tcol + rng.uniform(-0.03, 0.04, 3), 0.0, 1.0),
                lobed=False,
            )

    # --- Q(1,1): Dense Woodland Bush Leaf Cluster (center 768, 768) ---
    cx3, cy3 = 768.0, 772.0
    draw_twig_skeleton(
        rgba,
        [(cx3, cy3 + 195, cx3 - 75, cy3 - 65), (cx3, cy3 + 195, cx3 + 75, cy3 - 65), (cx3, cy3 + 165, cx3, cy3 - 105)],
        color_hex="#4b3627",
    )
    bush_layers = [
        (72, 20.0, 196.0, (42.0, 58.0), (24.0, 34.0), srgb_hex("#19452b"), srgb_hex("#2f6b36")),
        (82, 14.0, 180.0, (36.0, 50.0), (22.0, 30.0), srgb_hex("#2b6434"), srgb_hex("#57983d")),
        (56, 8.0, 152.0, (30.0, 44.0), (19.0, 26.0), srgb_hex("#49893b"), srgb_hex("#87c149")),
        (26, 4.0, 112.0, (25.0, 36.0), (16.0, 22.0), srgb_hex("#6cab42"), srgb_hex("#aee05f")),
    ]
    for cnt, r0, r1, lr, wr, bcol, tcol in bush_layers:
        for i in range(cnt):
            ang = (i / cnt) * 2.0 * math.pi + float(rng.uniform(-0.30, 0.30))
            dist = float(rng.uniform(r0, r1))
            lx = np.clip(cx3 + math.cos(ang) * dist, half + 44.0, size - 44.0)
            ly = np.clip(cy3 + math.sin(ang) * dist * 0.92 - 6.0, half + 44.0, size - 44.0)
            paint_single_leaf(
                rgba,
                height,
                lx,
                ly,
                float(rng.uniform(*lr)),
                float(rng.uniform(*wr)),
                ang + float(rng.uniform(-0.4, 0.4)),
                np.clip(bcol + rng.uniform(-0.03, 0.04, 3), 0.0, 1.0),
                np.clip(tcol + rng.uniform(-0.03, 0.05, 3), 0.0, 1.0),
                lobed=False,
            )

    normal = height_to_normal(height, strength=2.4, wrap=False)
    roughness = np.clip(0.72 - 0.16 * height, 0.42, 0.88)

    out_dir = FOLIAGE_TEX_DIR / "tree_leaves_atlas"
    save_rgba(rgba, out_dir / "albedo.png")
    save_rgb(normal, out_dir / "normal.png")
    save_gray(roughness, out_dir / "roughness.png")


def paint_flower_rosette(
    rgba: np.ndarray,
    height: np.ndarray,
    cx: float,
    cy: float,
    petals: int,
    petal_len: float,
    petal_wid: float,
    inner_col: np.ndarray,
    outer_col: np.ndarray,
    center_col: np.ndarray,
    rot_offset: float = 0.0,
) -> None:
    for i in range(petals):
        ang = rot_offset + (i / petals) * 2.0 * math.pi
        px = cx + math.cos(ang) * (petal_len * 0.55)
        py = cy + math.sin(ang) * (petal_len * 0.55)
        paint_single_leaf(rgba, height, px, py, petal_len, petal_wid, ang, inner_col, outer_col, lobed=False)

    # Warm painted stamen center disc
    h_img, w_img = rgba.shape[:2]
    r_c = int(max(petal_wid * 0.65, 10.0)) + 4
    y0, y1 = max(0, int(cy) - r_c), min(h_img, int(cy) + r_c + 1)
    x0, x1 = max(0, int(cx) - r_c), min(w_img, int(cx) + r_c + 1)
    yy = np.arange(y0, y1, dtype=np.float32)[:, None] - cy
    xx = np.arange(x0, x1, dtype=np.float32)[None, :] - cx
    rad = max(petal_wid * 0.48, 8.0)
    d = np.sqrt(xx * xx + yy * yy) / rad
    mask = np.clip((1.0 - d) * 4.0, 0.0, 1.0)
    ring = lerp_color(center_col * 0.72, np.clip(center_col * 1.18, 0.0, 1.0), np.clip(1.0 - d, 0.0, 1.0))
    patch = rgba[y0:y1, x0:x1]
    rgba[y0:y1, x0:x1, :3] = ring * mask[..., None] + patch[..., :3] * (1.0 - mask[..., None])
    rgba[y0:y1, x0:x1, 3] = np.maximum(patch[..., 3], mask)
    height[y0:y1, x0:x1] = np.where(mask > 0.2, 0.85, height[y0:y1, x0:x1])


def generate_flowers_and_fronds_atlas(size: int = 1024) -> None:
    """
    1024x1024 2x2 Quadrant Atlas:
      Q(0,0) Top-Left:     Wildrose Blossom Cluster (coral-pink & cream)
      Q(1,0) Top-Right:    Sunlit Meadow Daisy / Golden Buttercup
      Q(0,1) Bottom-Left:  Woodland Pinnate Fern Frond
      Q(1,1) Bottom-Right: Sky-Blue Forget-Me-Not / Meadow Wildflower Trio
    """
    half = size // 2
    rgba = np.zeros((size, size, 4), dtype=np.float32)
    height = np.full((size, size), 0.5, dtype=np.float32)

    # Q(0,0) Wildrose Blossom + framing calyx leaves
    for k in range(5):
        ang = k * (2.0 * math.pi / 5.0) + 0.32
        paint_single_leaf(
            rgba,
            height,
            256.0 + math.cos(ang) * 98.0,
            256.0 + math.sin(ang) * 98.0,
            68.0,
            28.0,
            ang,
            srgb_hex("#296334"),
            srgb_hex("#69aa43"),
        )
    paint_flower_rosette(
        rgba,
        height,
        256.0,
        256.0,
        petals=5,
        petal_len=88.0,
        petal_wid=64.0,
        inner_col=srgb_hex("#ea8fa5"),
        outer_col=srgb_hex("#fff2ed"),
        center_col=srgb_hex("#f2b028"),
    )

    # Q(1,0) Sunlit Meadow Daisy / Buttercup
    paint_flower_rosette(
        rgba,
        height,
        768.0,
        256.0,
        petals=11,
        petal_len=94.0,
        petal_wid=30.0,
        inner_col=srgb_hex("#f7d768"),
        outer_col=srgb_hex("#fffbe6"),
        center_col=srgb_hex("#e08b19"),
        rot_offset=0.15,
    )

    # Q(0,1) Woodland Fern Frond (stem from bottom y=980 up to y=555)
    draw_twig_skeleton(rgba, [(256.0, 982.0, 256.0, 560.0)], color_hex="#3a6e33")
    pairs = 15
    for i in range(pairs):
        frac = i / float(pairs - 1)
        y_pos = 955.0 - frac * 385.0
        env = math.sin((0.12 + 0.85 * frac) * math.pi) ** 0.72
        pinna_len = 16.0 + 78.0 * env
        pinna_wid = 8.0 + 16.0 * env
        bcol = lerp_color(srgb_hex("#1f532f"), srgb_hex("#498b3b"), np.array(frac, dtype=np.float32))
        tcol = lerp_color(srgb_hex("#53943d"), srgb_hex("#a8d658"), np.array(frac, dtype=np.float32))
        paint_single_leaf(rgba, height, 256.0 - pinna_len * 0.48, y_pos - 6.0, pinna_len, pinna_wid, math.pi + 0.34, bcol, tcol)
        paint_single_leaf(rgba, height, 256.0 + pinna_len * 0.48, y_pos - 6.0, pinna_len, pinna_wid, -0.34, bcol, tcol)
    paint_single_leaf(rgba, height, 256.0, 558.0, 38.0, 14.0, -math.pi * 0.5, srgb_hex("#4d8f3c"), srgb_hex("#b2dc5e"))

    # Q(1,1) Sky-Blue Forget-Me-Not Trio
    centers = [(768.0, 715.0, 54.0), (705.0, 815.0, 46.0), (832.0, 810.0, 48.0)]
    for fx, fy, flen in centers:
        paint_single_leaf(rgba, height, fx, fy + flen * 0.9, flen * 0.9, 22.0, math.pi * 0.5, srgb_hex("#2a6335"), srgb_hex("#5fa042"))
        paint_flower_rosette(
            rgba,
            height,
            fx,
            fy,
            petals=5,
            petal_len=flen,
            petal_wid=flen * 0.72,
            inner_col=srgb_hex("#5689e6"),
            outer_col=srgb_hex("#b8d7ff"),
            center_col=srgb_hex("#f7CA3E"),
            rot_offset=fx * 0.02,
        )

    normal = height_to_normal(height, strength=2.2, wrap=False)
    out_dir = FOLIAGE_TEX_DIR / "flowers_and_fronds_atlas"
    save_rgba(rgba, out_dir / "albedo.png")
    save_rgb(normal, out_dir / "normal.png")


def generate_grass_blade_texture(size: int = 512) -> None:
    """
    Hand-painted grass blade longitudinal gouache surface texture mapped onto 3D curved grass geometry.
    UV.y = 0 (bottom root) -> UV.y = 1 (top tip); UV.x = [0..1] across blade width.
    Note: Godot UVs have V=0 at top or V=1 at bottom depending on glTF convention (glTF V=0 is top of image!).
    So we make V=0 (top of image) the bright sunlit golden-green tip, and V=1 (bottom of image) the rich deep root!
    """
    rng = np.random.default_rng(909)
    v = np.linspace(1.0, 0.0, size, dtype=np.float32)[:, None]  # 1.0 at top (tip), 0.0 at bottom (root)
    u = np.linspace(0.0, 1.0, size, dtype=np.float32)[None, :]

    root_col = srgb_hex("#245231")
    mid_col = srgb_hex("#4b8c3b")
    upper_col = srgb_hex("#7db946")
    tip_col = srgb_hex("#b7db5e")

    col = lerp_color(root_col, mid_col, np.clip(v * 2.1, 0.0, 1.0))
    col = lerp_color(col, upper_col, np.clip((v - 0.35) * 2.0, 0.0, 1.0))
    col = lerp_color(col, tip_col, np.clip((v - 0.72) * 3.4, 0.0, 1.0))

    # Longitudinal hand-painted bristle striations & central midrib sheen
    stripes = ndimage.gaussian_filter(rng.random((size, size), dtype=np.float32), sigma=(26.0, 2.0), mode="wrap")
    stripes = (stripes - stripes.min()) / max(float(stripes.max() - stripes.min()), 1e-5)
    midrib = np.exp(-(((u - 0.5) * 7.5) ** 2))
    edge_darken = 0.88 + 0.14 * np.sin(u * math.pi)

    col = np.clip(col * (0.90 + 0.20 * stripes[..., None]) * edge_darken[..., None], 0.0, 1.0)
    col = lerp_color(col, np.clip(tip_col * 1.08, 0.0, 1.0), midrib * (0.18 + 0.22 * v))
    col = kuwahara_painterly(col, radius=2, sharpness=10.0)

    out_dir = FOLIAGE_TEX_DIR / "grass_blade"
    save_rgb(col, out_dir / "albedo.png")


def build_contact_sheet(preview_path: Path) -> None:
    """Create a labeled contact sheet of generated textures for visual inspection."""
    items = [
        ("Grass Meadow", TERRAIN_TEX_DIR / "grass_meadow" / "albedo.png"),
        ("Dirt & Cobble Trail", TERRAIN_TEX_DIR / "dirt_trail" / "albedo.png"),
        ("Chiseled Cliff Rock", TERRAIN_TEX_DIR / "cliff_rock" / "albedo.png"),
        ("Woodland Moss", TERRAIN_TEX_DIR / "forest_moss" / "albedo.png"),
        ("Ancient Oak Bark", FOLIAGE_TEX_DIR / "bark_oak" / "albedo.png"),
        ("Silver Birch Bark", FOLIAGE_TEX_DIR / "bark_birch" / "albedo.png"),
        ("Tree & Bush Leaves Atlas", FOLIAGE_TEX_DIR / "tree_leaves_atlas" / "albedo.png"),
        ("Flowers & Fern Atlas", FOLIAGE_TEX_DIR / "flowers_and_fronds_atlas" / "albedo.png"),
    ]
    tile = 320
    cols = 4
    rows = 2
    sheet = Image.new("RGB", (cols * tile, rows * tile), (28, 32, 38))
    for idx, (_, p) in enumerate(items):
        r, c = divmod(idx, cols)
        im = Image.open(p)
        if im.mode == "RGBA":
            # Composite over dark neutral slate so alpha silhouette is clearly visible!
            bg = Image.new("RGBA", im.size, (34, 40, 48, 255))
            im = Image.alpha_composite(bg, im).convert("RGB")
        im = im.resize((tile - 8, tile - 8), Image.Resampling.LANCZOS)
        sheet.paste(im, (c * tile + 4, r * tile + 4))
    preview_path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(preview_path)


def main() -> None:
    print("Generating high-res (+31%) seamless hand-painted terrain material sets (1344x1344)...")
    generate_grass_meadow_texture(1344)
    generate_dirt_trail_texture(1344)
    generate_cliff_rock_texture(1344)
    generate_forest_moss_texture(1344)

    print("Generating high-res seamless hand-painted tree bark textures (1344x1344)...")
    generate_bark_textures(1344)

    print("Generating high-res RGBA alpha-bled foliage, flower, fern, and grass atlases...")
    generate_tree_leaves_atlas(1344)
    generate_flowers_and_fronds_atlas(1344)
    generate_grass_blade_texture(768)

    preview = Path("/tmp/handpainted_textures_preview.png")
    build_contact_sheet(preview)
    print(f"All hand-painted textures generated successfully. Contact sheet: {preview}")


if __name__ == "__main__":
    main()
