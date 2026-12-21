#!/usr/bin/env python3
"""
Sculpts the 240m x 240m (321x321 vertices, 204,800 triangles) open-world terrain heightfield,
winding traveler's trail, stratified cliff escarpments, hero overlook knoll, erosion gullies,
1024x1024 painterly splatmap + macro tint/AO map, and deterministic prop/foliage layout data.
"""

from __future__ import annotations

import json
import math
from pathlib import Path
import numpy as np
from PIL import Image
from scipy import ndimage

ROOT = Path(__file__).resolve().parents[1]
TERRAIN_MODEL_DIR = ROOT / "assets" / "models" / "terrain"
TERRAIN_TEX_DIR = ROOT / "assets" / "textures" / "terrain"

WORLD_SIZE = 240.0  # [-120.0 .. +120.0] meters in X and Z
HALF_SIZE = WORLD_SIZE * 0.5
GRID_RES = 321  # 320x320 quads = 204,800 triangles (0.75m spacing)


def value_noise_2d(x: np.ndarray, z: np.ndarray, freq: float, rng: np.random.Generator) -> np.ndarray:
    """Smooth non-periodic value noise sampled at normalized coordinates x, z in [0..1]."""
    n = max(int(math.ceil(freq)) + 4, 6)
    grid = rng.random((n, n), dtype=np.float32)
    fx = np.clip(x * freq, 0.0, n - 2.001)
    fz = np.clip(z * freq, 0.0, n - 2.001)

    ix = np.floor(fx).astype(np.int32)
    iz = np.floor(fz).astype(np.int32)
    tx = fx - ix
    tz = fz - iz
    ux = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
    uz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0)

    g00 = grid[iz, ix]
    g10 = grid[iz, ix + 1]
    g01 = grid[iz + 1, ix]
    g11 = grid[iz + 1, ix + 1]

    nx0 = g00 * (1.0 - ux) + g10 * ux
    nx1 = g01 * (1.0 - ux) + g11 * ux
    return nx0 * (1.0 - uz) + nx1 * uz


def fbm_2d(
    x: np.ndarray,
    z: np.ndarray,
    base_freq: float,
    octaves: int,
    rng: np.random.Generator,
    persistence: float = 0.5,
    ridged: bool = False,
) -> np.ndarray:
    acc = np.zeros_like(x, dtype=np.float32)
    amp = 1.0
    norm = 0.0
    freq = base_freq
    for _ in range(octaves):
        n = value_noise_2d(x, z, freq, rng)
        if ridged:
            n = 1.0 - np.abs(n * 2.0 - 1.0)
            n = n * n
        acc += amp * n
        norm += amp
        amp *= persistence
        freq *= 2.03
    return acc / max(norm, 1e-6)


def catmull_rom_chain(ctrl_pts: list[tuple[float, float]], samples_per_seg: int = 80) -> np.ndarray:
    """Evaluate a smooth Catmull-Rom 2D spline through control points (x, z)."""
    pts = [ctrl_pts[0]] + list(ctrl_pts) + [ctrl_pts[-1]]
    out = []
    for i in range(1, len(pts) - 2):
        p0 = np.array(pts[i - 1], dtype=np.float32)
        p1 = np.array(pts[i], dtype=np.float32)
        p2 = np.array(pts[i + 1], dtype=np.float32)
        p3 = np.array(pts[i + 2], dtype=np.float32)
        for s in range(samples_per_seg):
            t = s / float(samples_per_seg)
            t2 = t * t
            t3 = t2 * t
            pos = 0.5 * (
                (2.0 * p1)
                + (-p0 + p2) * t
                + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
            )
            out.append(pos)
    out.append(np.array(ctrl_pts[-1], dtype=np.float32))
    return np.stack(out, axis=0)


def smoothstep(edge0: float, edge1: float, x: np.ndarray) -> np.ndarray:
    denom = edge1 - edge0
    if abs(denom) < 1e-6:
        return np.where(x >= edge0, 1.0, 0.0).astype(np.float32)
    t = np.clip((x - edge0) / denom, 0.0, 1.0)
    return (t * t * (3.0 - 2.0 * t)).astype(np.float32)


def bilinear_sample_grid(grid: np.ndarray, wx: float, wz: float) -> float:
    """Sample a (GRID_RES, GRID_RES) terrain grid at Godot world coordinates (wx, wz)."""
    h_res, w_res = grid.shape
    u = np.clip((wx + HALF_SIZE) / WORLD_SIZE, 0.0, 1.0) * (w_res - 1)
    v = np.clip((wz + HALF_SIZE) / WORLD_SIZE, 0.0, 1.0) * (h_res - 1)
    x0 = min(int(math.floor(u)), w_res - 2)
    z0 = min(int(math.floor(v)), h_res - 2)
    tx = u - x0
    tz = v - z0
    v00 = float(grid[z0, x0])
    v10 = float(grid[z0, x0 + 1])
    v01 = float(grid[z0 + 1, x0])
    v11 = float(grid[z0 + 1, x0 + 1])
    return (v00 * (1.0 - tx) + v10 * tx) * (1.0 - tz) + (v01 * (1.0 - tx) + v11 * tx) * tz


def build_heightfield() -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    rng = np.random.default_rng(202612)
    xs = np.linspace(-HALF_SIZE, HALF_SIZE, GRID_RES, dtype=np.float32)
    zs = np.linspace(-HALF_SIZE, HALF_SIZE, GRID_RES, dtype=np.float32)
    zz, xx = np.meshgrid(zs, xs, indexing="ij")  # row = z index, col = x index

    un = (xx + HALF_SIZE) / WORLD_SIZE
    vn = (zz + HALF_SIZE) / WORLD_SIZE

    # Domain warp coordinates for organic hand-sculpted hills and cliff spurs
    wx = un + (fbm_2d(un, vn, 2.5, 3, rng) - 0.5) * 0.14
    wz = vn + (fbm_2d(un, vn, 2.5, 3, rng) - 0.5) * 0.14

    rolling_hills = fbm_2d(wx, wz, 2.8, 5, rng, persistence=0.50) * 11.5
    ridges = fbm_2d(wx, wz, 4.2, 4, rng, persistence=0.52, ridged=True) * 8.5
    micro_undulation = (fbm_2d(un, vn, 14.0, 3, rng, persistence=0.48) - 0.5) * 1.15

    # 1. Central Sunlit Meadow Valley Bowl (gentle open glade around x=0, z=+18)
    valley_dist = np.sqrt(((xx - 2.0) / 56.0) ** 2 + ((zz - 22.0) / 58.0) ** 2)
    valley_carve = (1.0 - smoothstep(0.25, 1.15, valley_dist)) * 5.2

    # 2. Hero Ancient Oak Overlook Knoll at (-14, -36) with broad grassy summit plateau
    knoll_r = np.sqrt(((xx + 14.0) / 26.0) ** 2 + ((zz + 36.0) / 24.0) ** 2)
    knoll_mound = np.exp(-(knoll_r ** 2.2) * 1.35) * 11.8

    # 3. Northern & North-Eastern Stratified Cliff Escarpment (dramatic backdrop wall!)
    north_wall = smoothstep(-48.0, -108.0, zz + 14.0 * np.sin(xx * 0.045))
    east_ridge = smoothstep(46.0, 108.0, xx + 12.0 * np.cos(zz * 0.05))
    west_hills = smoothstep(-54.0, -112.0, xx - 10.0 * np.sin(zz * 0.04))

    escarpment_raw = np.maximum(north_wall * 1.0, east_ridge * 0.82)
    # Sculpt stepped rock ledges into the cliff escarpment so cliff strata have real 3D geometry!
    cliff_steps = escarpment_raw * 26.0 + ridges * (0.35 + 1.15 * escarpment_raw)
    step_quant = np.floor(cliff_steps / 4.2) * 4.2
    escarpment_height = 0.62 * cliff_steps + 0.38 * ndimage.gaussian_filter(step_quant, sigma=1.6)

    # Southern foreground gentle rise for scenic framing
    south_rim = smoothstep(68.0, 118.0, zz) * 6.5

    h = (
        2.5
        + rolling_hills
        - valley_carve
        + knoll_mound
        + escarpment_height
        + west_hills * 11.5
        + south_rim
        + micro_undulation
    )

    # 4. Slope-aligned erosion gullies on steep hillsides
    gy, gx = np.gradient(h, WORLD_SIZE / (GRID_RES - 1))
    slope_mag = np.sqrt(gx * gx + gy * gy)
    gully_noise = fbm_2d(wx * 1.7, wz * 1.7, 9.5, 4, rng, ridged=True)
    gully_carve = (1.0 - gully_noise) * smoothstep(0.28, 0.95, slope_mag) * 2.35
    h -= gully_carve
    h = ndimage.gaussian_filter(h, sigma=0.75)

    # 5. Winding Traveler's Dirt & Cobble Trail (Catmull-Rom Spline)
    trail_ctrl = [
        (16.0, 96.0),
        (11.0, 66.0),
        (4.0, 38.0),
        (-5.0, 14.0),
        (9.0, -10.0),
        (4.0, -27.0),
        (-10.0, -34.0),  # Approaches the Hero Ancient Oak Knoll overlook!
        (14.0, -52.0),
        (26.0, -76.0),
    ]
    trail_pts = catmull_rom_chain(trail_ctrl, samples_per_seg=70)

    # Sample smooth roadbed target elevation along spline and smooth longitudinally
    trail_target_h = np.array(
        [bilinear_sample_grid(h, float(p[0]), float(p[1])) for p in trail_pts],
        dtype=np.float32,
    )
    trail_target_h = ndimage.gaussian_filter1d(trail_target_h, sigma=16.0, mode="nearest")

    # Compute nearest spline point and distance for every terrain vertex
    # Vectorized chunked distance query
    min_dist2 = np.full((GRID_RES, GRID_RES), 1e9, dtype=np.float32)
    nearest_road_h = np.zeros((GRID_RES, GRID_RES), dtype=np.float32)
    for idx in range(0, len(trail_pts), 2):
        px, pz = float(trail_pts[idx, 0]), float(trail_pts[idx, 1])
        rh = float(trail_target_h[idx])
        d2 = (xx - px) ** 2 + (zz - pz) ** 2
        closer = d2 < min_dist2
        min_dist2 = np.where(closer, d2, min_dist2)
        nearest_road_h = np.where(closer, rh, nearest_road_h)

    trail_dist = np.sqrt(min_dist2)
    # Grade roadbed smoothly into terrain + subtle worn center dish (-0.14m)
    grade_blend = 1.0 - smoothstep(1.9, 6.2, trail_dist)
    center_dish = (1.0 - smoothstep(0.0, 2.2, trail_dist)) * 0.14
    verge_berm = np.exp(-(((trail_dist - 2.6) / 0.85) ** 2)) * 0.09
    h = h * (1.0 - grade_blend) + (nearest_road_h - center_dish + verge_berm) * grade_blend

    return xx, zz, h.astype(np.float32), trail_dist.astype(np.float32), trail_pts


def compute_normals_and_shading(h: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Compute smooth world-space vertex normals (X, Y_up, Z), slope [0..1], cavity AO, and convexity."""
    cell = WORLD_SIZE / float(GRID_RES - 1)
    dh_dz, dh_dx = np.gradient(h, cell)
    nx = -dh_dx
    ny = np.ones_like(h)
    nz = -dh_dz
    inv = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    normals = np.stack([nx * inv, ny * inv, nz * inv], axis=-1).astype(np.float32)

    # Slope angle factor: 0 on flat ground, 1 on vertical cliff
    slope = np.clip(1.0 - normals[..., 1], 0.0, 1.0)

    # Multi-scale horizon / cavity Ambient Occlusion + ridge convexity
    blur_near = ndimage.gaussian_filter(h, sigma=2.2)
    blur_mid = ndimage.gaussian_filter(h, sigma=6.5)
    blur_far = ndimage.gaussian_filter(h, sigma=15.0)
    diff = 0.45 * (h - blur_near) + 0.35 * (h - blur_mid) + 0.20 * (h - blur_far)

    ao = np.clip(0.76 + 0.18 * np.tanh(diff * 0.55), 0.34, 1.0).astype(np.float32)
    convexity = np.clip(0.5 + 0.5 * np.tanh((h - blur_near) * 0.9), 0.0, 1.0).astype(np.float32)
    return normals, slope.astype(np.float32), ao, convexity


def generate_splat_and_macro_maps(
    h: np.ndarray,
    normals: np.ndarray,
    ao: np.ndarray,
    convexity: np.ndarray,
    trail_dist: np.ndarray,
    tex_size: int = 1024,
) -> np.ndarray:
    """
    Upsample terrain fields to 1024x1024 and paint:
      - terrain_splatmap.png (RGBA: R=Grass, G=Dirt Trail, B=Cliff Rock, A=Forest Moss)
      - terrain_macro.png (RGB: world-space hand-painted macro color & cloud-dapple harmony)
    Returns splatmap at (GRID_RES, GRID_RES, 4) as well for accurate foliage scatter rules!
    """
    rng = np.random.default_rng(7711)
    zoom = tex_size / float(GRID_RES)
    h_hi = ndimage.zoom(h, zoom, order=1)
    ny_hi = ndimage.zoom(normals[..., 1], zoom, order=1)
    nz_hi = ndimage.zoom(normals[..., 2], zoom, order=1)
    ao_hi = ndimage.zoom(ao, zoom, order=1)
    conv_hi = ndimage.zoom(convexity, zoom, order=1)
    td_hi = ndimage.zoom(trail_dist, zoom, order=1)

    yy, xx = np.meshgrid(
        np.linspace(0.0, 1.0, tex_size, dtype=np.float32),
        np.linspace(0.0, 1.0, tex_size, dtype=np.float32),
        indexing="ij",
    )
    breakup_a = fbm_2d(xx, yy, 18.0, 4, rng) - 0.5
    breakup_b = fbm_2d(xx, yy, 38.0, 3, rng) - 0.5

    # Slope angle in degrees
    slope_deg = np.degrees(np.arccos(np.clip(ny_hi, -1.0, 1.0)))

    # B: Cliff Rock on steep slopes > 29..40 deg + high rocky cliff crests
    w_rock = smoothstep(29.0, 40.5, slope_deg + breakup_a * 9.5 + breakup_b * 4.5)
    high_ridge_rock = smoothstep(26.0, 36.0, h_hi + breakup_a * 4.0) * smoothstep(0.58, 0.82, conv_hi)
    w_rock = np.clip(np.maximum(w_rock, high_ridge_rock * 0.85), 0.0, 1.0)

    # G: Winding Dirt Trail (with organic painted grass-edge nibbles) + slight talus scree below cliffs
    trail_edge_jitter = td_hi + breakup_a * 0.95 + breakup_b * 0.45
    w_dirt = (1.0 - smoothstep(1.35, 2.55, trail_edge_jitter)) * (1.0 - w_rock * 0.75)
    cliff_foot_scree = smoothstep(18.0, 27.0, slope_deg) * (1.0 - smoothstep(27.0, 36.0, slope_deg)) * np.clip(0.65 - ao_hi, 0.0, 0.4) * 1.4
    w_dirt = np.clip(np.maximum(w_dirt, cliff_foot_scree), 0.0, 1.0)

    # A: Woodland Moss in concave moist hollows, shaded north-facing slopes, & western birch hollow
    west_grove_mask = 1.0 - smoothstep(0.18, 0.46, np.sqrt(((xx - 0.27) * 1.4) ** 2 + ((yy - 0.55) * 1.2) ** 2))
    hollow_moss = np.clip((0.76 - ao_hi) * 3.2, 0.0, 1.0) + np.clip(-nz_hi * 0.45, 0.0, 0.35)
    w_moss = np.clip((0.55 * west_grove_mask + 0.65 * hollow_moss + breakup_a * 0.45) * (1.0 - w_dirt) * (1.0 - w_rock * 0.8), 0.0, 0.88)

    # R: Lush Meadow Grass fills everything else!
    rem = np.maximum(1.0 - (w_rock + w_dirt + w_moss), 0.0)
    w_grass = rem + 0.08 * (1.0 - w_rock) * (1.0 - w_dirt)

    splat = np.stack([w_grass, w_dirt, w_rock, w_moss], axis=-1)
    splat /= np.maximum(np.sum(splat, axis=-1, keepdims=True), 1e-6)

    splat_u8 = np.clip(splat * 255.0 + 0.5, 0, 255).astype(np.uint8)
    TERRAIN_TEX_DIR.mkdir(parents=True, exist_ok=True)
    Image.fromarray(splat_u8, mode="RGBA").save(TERRAIN_TEX_DIR / "terrain_splatmap.png", optimize=True)

    # World-space Macro Color Variation & Soft Cloud Dapple Map (anti-tiling & Ghibli warmth!)
    warm_meadow = np.array([0.62, 0.72, 0.44], dtype=np.float32)  # sunlit golden-green tint
    cool_glade = np.array([0.40, 0.58, 0.48], dtype=np.float32)  # cool viridian-teal shadow tint
    ridge_warmth = np.array([0.68, 0.64, 0.48], dtype=np.float32)  # warm highland ochre

    cloud_patch = fbm_2d(xx, yy, 4.5, 4, rng)
    hue_shift = fbm_2d(xx + 0.3, yy + 0.2, 6.0, 3, rng)
    macro = cool_glade[None, None, :] * (1.0 - cloud_patch[..., None]) + warm_meadow[None, None, :] * cloud_patch[..., None]
    ridge_t = np.clip((h_hi - 10.0) / 18.0, 0.0, 1.0) * hue_shift
    macro = macro * (1.0 - 0.35 * ridge_t[..., None]) + ridge_warmth[None, None, :] * (0.35 * ridge_t[..., None])
    # Bake gentle macro AO so valleys have rich painterly depth even from afar
    macro *= (0.78 + 0.28 * ao_hi[..., None])
    macro = np.clip(macro, 0.0, 1.0)

    macro_u8 = np.clip(macro * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(macro_u8, mode="RGB").save(TERRAIN_TEX_DIR / "terrain_macro.png", optimize=True)

    # Downsample splatmap back to GRID_RES for exact scatter queries
    splat_grid = np.stack(
        [ndimage.zoom(splat[..., c], GRID_RES / float(tex_size), order=1) for c in range(4)],
        axis=-1,
    )
    return splat_grid.astype(np.float32)


def plan_open_world_layout(
    h: np.ndarray,
    normals: np.ndarray,
    splat_grid: np.ndarray,
    trail_dist: np.ndarray,
    trail_pts: np.ndarray,
) -> dict:
    """
    Generate curated + Poisson-spaced placements for:
      - Hero Ancient Oak + Oak woodland groves
      - Silver Birch groves
      - Highland Stylized Pine stands along cliffs & ridges
      - 3 species of Hand-Painted Bushes (lush shrub, wildrose flowering bush, fern thicket)
      - 3 types of Sculpted Hand-Painted Rock Outcrops / Boulders
      - 5 Scenic Verification Camera Viewpoints
    """
    rng = np.random.default_rng(424242)

    def query_surface(wx: float, wz: float) -> tuple[float, float, np.ndarray]:
        elev = bilinear_sample_grid(h, wx, wz)
        ny = bilinear_sample_grid(normals[..., 1], wx, wz)
        slope_deg = math.degrees(math.acos(max(-1.0, min(1.0, ny))))
        sp = np.array([bilinear_sample_grid(splat_grid[..., c], wx, wz) for c in range(4)], dtype=np.float32)
        return elev, slope_deg, sp

    trees: list[dict] = []
    occupied: list[tuple[float, float, float]] = []  # (x, z, min_radius)

    def can_place(wx: float, wz: float, radius: float) -> bool:
        for ox, oz, orad in occupied:
            if (wx - ox) ** 2 + (wz - oz) ** 2 < (radius + orad) ** 2:
                return False
        return True

    # 1. Curated Landmark Hero Trees (framing the trail & Hero Overlook Knoll!)
    hero_specs = [
        # Grand Ancient Oak crowning the Hero Overlook Knoll
        ("oak", -15.5, -37.5, 1.28, 0.45),
        # Framing Oaks along the sunlit meadow glades
        ("oak", -22.0, 14.0, 1.05, 1.85),
        ("oak", 24.5, 24.0, 1.12, 3.60),
        ("oak", 27.0, -16.0, 0.98, 5.10),
        ("oak", -28.0, 48.0, 1.08, 2.40),
        # Graceful Silver Birches flanking the meadow curve & western birch grove
        ("birch", -13.5, 28.0, 1.04, 0.90),
        ("birch", -17.5, 33.5, 0.92, 2.70),
        ("birch", 17.5, 52.0, 1.02, 4.15),
        ("birch", -34.0, 6.0, 1.10, 1.25),
        ("birch", -40.0, 12.5, 0.96, 3.80),
        # Highland Pines framing the northern/eastern rocky ridges
        ("pine", 8.0, -58.0, 1.15, 0.70),
        ("pine", 22.0, -44.0, 1.06, 2.20),
        ("pine", 38.0, -28.0, 1.18, 4.50),
        ("pine", -34.0, -52.0, 1.12, 1.60),
    ]
    for species, wx, wz, sc, rot in hero_specs:
        elev, _, _ = query_surface(wx, wz)
        trees.append({"species": species, "pos": [round(wx, 3), round(elev - 0.12, 3), round(wz, 3)], "scale": sc, "rot_y": rot})
        occupied.append((wx, wz, 5.2))

    # 2. Procedural Biome-Aware Tree Groves across the 240m open world
    for _ in range(1800):
        if len(trees) >= 82:
            break
        wx = float(rng.uniform(-104.0, 104.0))
        wz = float(rng.uniform(-102.0, 100.0))
        td = bilinear_sample_grid(trail_dist, wx, wz)
        if td < 5.8:
            continue
        # Keep the immediate central vista corridor open so the hero knoll & cliff backdrop stay unobstructed!
        if -9.0 < wx < 13.0 and -28.0 < wz < 84.0:
            continue

        elev, slope_deg, sp = query_surface(wx, wz)
        if slope_deg > 27.0:
            continue

        # Biome species selection
        if elev > 15.5 or wz < -46.0 or wx > 44.0:
            species = "pine"
            rad = 4.6
        elif wx < -20.0 and -24.0 < wz < 52.0 and rng.random() < 0.72:
            species = "birch"
            rad = 4.2
        else:
            species = "oak" if rng.random() < 0.58 else "birch"
            rad = 5.6 if species == "oak" else 4.2

        if not can_place(wx, wz, rad):
            continue

        sc = round(float(rng.uniform(0.82, 1.24)), 3)
        rot = round(float(rng.uniform(0.0, 2.0 * math.pi)), 3)
        trees.append({"species": species, "pos": [round(wx, 3), round(elev - 0.12, 3), round(wz, 3)], "scale": sc, "rot_y": rot})
        occupied.append((wx, wz, rad))

    # 3. Sculpted Rock Outcrops & Mossy Boulders (anchored along cliff bases, trail bends, & tree roots)
    rocks: list[dict] = []
    curated_rocks = [
        ("cliff_outcrop", 16.5, -24.0, 1.35, 0.60),
        ("cliff_outcrop", -25.0, -45.0, 1.55, 2.10),
        ("cliff_outcrop", 34.0, -12.0, 1.60, 4.20),
        ("mossy_boulder", -20.4, -34.2, 1.15, 1.15),
        ("mossy_boulder", 9.2, 29.0, 0.95, 2.85),
        ("mossy_boulder", -9.8, 17.5, 1.10, 0.40),
        ("trail_stones", 7.8, 43.5, 0.92, 1.70),
        ("trail_stones", -2.2, 20.5, 0.88, 3.90),
        ("trail_stones", 13.0, -6.5, 0.95, 0.80),
    ]
    for kind, wx, wz, sc, rot in curated_rocks:
        elev, _, _ = query_surface(wx, wz)
        rocks.append({"kind": kind, "pos": [round(wx, 3), round(elev - 0.15, 3), round(wz, 3)], "scale": sc, "rot_y": rot})
        occupied.append((wx, wz, 2.2 * sc))

    for _ in range(1200):
        if len(rocks) >= 56:
            break
        wx = float(rng.uniform(-102.0, 102.0))
        wz = float(rng.uniform(-100.0, 96.0))
        td = bilinear_sample_grid(trail_dist, wx, wz)
        if td < 3.1:
            continue
        elev, slope_deg, sp = query_surface(wx, wz)
        if slope_deg > 38.0:
            continue
        # Bias rocks near cliff bases, rocky slopes, or trail shoulders
        near_rock_biome = (slope_deg > 16.0) or (sp[2] > 0.18) or (3.1 <= td <= 7.5 and rng.random() < 0.35)
        if not near_rock_biome and rng.random() < 0.82:
            continue
        kind = "cliff_outcrop" if slope_deg > 21.0 else ("mossy_boulder" if rng.random() < 0.58 else "trail_stones")
        sc = round(float(rng.uniform(0.75, 1.45)), 3)
        if not can_place(wx, wz, 1.9 * sc):
            continue
        rocks.append(
            {
                "kind": kind,
                "pos": [round(wx, 3), round(elev - 0.16, 3), round(wz, 3)],
                "scale": sc,
                "rot_y": round(float(rng.uniform(0.0, 2.0 * math.pi)), 3),
            }
        )
        occupied.append((wx, wz, 1.9 * sc))

    # 4. Hand-Painted Bushes & Shrubs (3 species: lush_shrub, wildrose, fern_thicket)
    bushes: list[dict] = []
    # Curated foreground & showcase clusters (unobstructed Botanical Showcase Glade + trail verges + hero oak base)
    curated_bushes = [
        # Botanical Showcase Glade around (-5.5..-1.5, 34..37) — clear of boulders!
        ("wildrose", -5.2, 35.0, 1.25, 0.45),
        ("lush_shrub", -2.8, 34.2, 1.22, 1.85),
        ("fern_thicket", -4.1, 36.6, 1.28, 0.90),
        ("wildrose", -7.4, 33.4, 1.12, 2.30),
        # Sunny meadow bend right of trail
        ("wildrose", 8.4, 34.5, 1.18, 0.50),
        ("lush_shrub", 10.6, 33.2, 1.20, 1.90),
        ("fern_thicket", 9.4, 31.4, 1.22, 3.20),
        # Around Hero Ancient Oak roots on the Overlook Knoll
        ("wildrose", -12.2, -34.2, 1.18, 1.20),
        ("fern_thicket", -13.6, -39.6, 1.26, 2.80),
        ("lush_shrub", -18.4, -35.2, 1.18, 4.10),
        # Framing the foreground trail entrance
        ("wildrose", 14.8, 60.5, 1.16, 0.95),
        ("lush_shrub", 6.4, 57.0, 1.20, 3.50),
    ]
    for species, wx, wz, sc, rot in curated_bushes:
        elev, _, _ = query_surface(wx, wz)
        bushes.append({"species": species, "pos": [round(wx, 3), round(elev - 0.05, 3), round(wz, 3)], "scale": sc, "rot_y": rot})
        occupied.append((wx, wz, 1.20))

    # Scatter 240 more bushes naturally around tree canopies, boulders, & meadow edges
    for _ in range(3400):
        if len(bushes) >= 255:
            break
        if rng.random() < 0.55 and len(trees) > 0:
            anchor = trees[int(rng.integers(0, len(trees)))]
            ang = float(rng.uniform(0.0, 2.0 * math.pi))
            dist = float(rng.uniform(2.6, 6.8))
            wx = anchor["pos"][0] + math.cos(ang) * dist
            wz = anchor["pos"][2] + math.sin(ang) * dist
        else:
            wx = float(rng.uniform(-100.0, 100.0))
            wz = float(rng.uniform(-96.0, 96.0))

        if abs(wx) > 104.0 or abs(wz) > 102.0:
            continue
        td = bilinear_sample_grid(trail_dist, wx, wz)
        if td < 2.75:
            continue
        elev, slope_deg, sp = query_surface(wx, wz)
        if slope_deg > 28.0 or sp[2] > 0.45:
            continue
        if not can_place(wx, wz, 1.05):
            continue

        if sp[3] > 0.32:
            species = "fern_thicket" if rng.random() < 0.65 else "lush_shrub"
        elif td < 8.5 or rng.random() < 0.38:
            species = "wildrose"
        else:
            species = "lush_shrub" if rng.random() < 0.66 else "fern_thicket"

        bushes.append(
            {
                "species": species,
                "pos": [round(wx, 3), round(elev - 0.05, 3), round(wz, 3)],
                "scale": round(float(rng.uniform(0.85, 1.35)), 3),
                "rot_y": round(float(rng.uniform(0.0, 2.0 * math.pi)), 3),
            }
        )
        occupied.append((wx, wz, 1.05))

    # 5. Curated Scenic Verification Cameras (terrain-height-aware!)
    def cam_entry(name: str, cx: float, cz: float, height_above: float, tx: float, tz: float, target_offset_y: float, fov: float) -> dict:
        cy = bilinear_sample_grid(h, cx, cz) + height_above
        ty = bilinear_sample_grid(h, tx, tz) + target_offset_y
        return {
            "name": name,
            "pos": [round(cx, 3), round(cy, 3), round(cz, 3)],
            "target": [round(tx, 3), round(ty, 3), round(tz, 3)],
            "fov": fov,
        }

    cameras = [
        cam_entry("01_hero_open_world_vista", 10.5, 67.0, 4.2, -5.0, -32.0, 5.5, 54.0),
        cam_entry("02_ancient_oak_knoll_closeup", -7.2, -23.8, 2.8, -15.5, -37.5, 5.6, 58.0),
        cam_entry("03_bushes_and_wildflowers", -1.2, 40.4, 1.55, -4.4, 35.1, 0.72, 46.0),
        cam_entry("04_grass_meadow_and_trail_low", 1.8, 44.5, 0.95, -4.0, 12.0, 1.4, 52.0),
        cam_entry("05_cliff_rock_and_pines", 4.0, -28.0, 3.5, 26.0, -64.0, 8.0, 50.0),
    ]

    return {
        "world_size": WORLD_SIZE,
        "grid_res": GRID_RES,
        "trees": trees,
        "bushes": bushes,
        "rocks": rocks,
        "trail_points": [[round(float(p[0]), 3), round(float(p[1]), 3)] for p in trail_pts[::6]],
        "cameras": cameras,
    }


def main() -> None:
    TERRAIN_MODEL_DIR.mkdir(parents=True, exist_ok=True)
    print(f"Sculpting {WORLD_SIZE}m x {WORLD_SIZE}m ({GRID_RES}x{GRID_RES}) open-world terrain...")
    xx, zz, h, trail_dist, trail_pts = build_heightfield()
    normals, slope, ao, convexity = compute_normals_and_shading(h)

    print("Painting 1024x1024 terrain_splatmap.png and terrain_macro.png...")
    splat_grid = generate_splat_and_macro_maps(h, normals, ao, convexity, trail_dist, tex_size=1024)

    npz_path = TERRAIN_MODEL_DIR / "terrain_data.npz"
    np.savez_compressed(
        npz_path,
        xx=xx,
        zz=zz,
        height=h,
        normals=normals,
        slope=slope,
        ao=ao,
        convexity=convexity,
        trail_dist=trail_dist,
        splat=splat_grid,
    )

    layout = plan_open_world_layout(h, normals, splat_grid, trail_dist, trail_pts)
    h_min = float(h.min())
    h_max = float(h.max())
    layout["height_min"] = round(h_min, 5)
    layout["height_max"] = round(h_max, 5)

    # Save exact 16-bit heightmap encoded in RG8 (R=high byte, G=low byte, B=slope) for <1mm GDScript sampling
    h_norm = np.clip((h - h_min) / max(h_max - h_min, 1e-6), 0.0, 1.0)
    h_u16 = np.clip(np.round(h_norm * 65535.0), 0, 65535).astype(np.uint16)
    hi_byte = ((h_u16 >> 8) & 0xFF).astype(np.uint8)
    lo_byte = (h_u16 & 0xFF).astype(np.uint8)
    slope_byte = np.clip(np.round(slope * 255.0), 0, 255).astype(np.uint8)
    h16_rgb = np.stack([hi_byte, lo_byte, slope_byte], axis=-1)
    Image.fromarray(h16_rgb, mode="RGB").save(TERRAIN_TEX_DIR / "terrain_height16.png", optimize=True)

    layout_path = TERRAIN_MODEL_DIR / "terrain_layout.json"
    layout_path.write_text(json.dumps(layout, indent=2), encoding="utf-8")

    print(
        f"Terrain sculpted: elevation [{h_min:.2f}m .. {h_max:.2f}m], "
        f"trees={len(layout['trees'])}, bushes={len(layout['bushes'])}, rocks={len(layout['rocks'])}"
    )


if __name__ == "__main__":
    main()
