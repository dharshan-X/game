#!/usr/bin/env python3
"""
Blender 4.0 Headless 3D Modeler for High-Detail Open-World Terrain & Sculpted Rock Outcrops.

Run via:
  blender --background --python tools/build_terrain_and_rocks_blender.py

Exports:
  - assets/models/terrain/terrain_chunk.glb (321x321 vertices = 204,800 triangles, smooth normals, UVs, RGBA vertex colors)
  - assets/models/rocks/cliff_outcrop.glb
  - assets/models/rocks/mossy_boulder.glb
  - assets/models/rocks/trail_stones.glb
"""

from __future__ import annotations

import math
import random
from pathlib import Path
import numpy as np

import bpy
import bmesh
from mathutils import Vector, Matrix, noise

ROOT = Path(__file__).resolve().parents[1]
TERRAIN_DIR = ROOT / "assets" / "models" / "terrain"
ROCKS_DIR = ROOT / "assets" / "models" / "rocks"


def clear_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def export_selected_glb(filepath: Path) -> None:
    filepath.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(filepath),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_normals=True,
        export_texcoords=True,
        export_colors=True,
        export_materials="EXPORT",
    )


def create_placeholder_material(name: str, base_color: tuple[float, float, float, float]) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf is not None:
        bsdf.inputs["Base Color"].default_value = base_color
        bsdf.inputs["Roughness"].default_value = 0.85
    return mat


# ---------------------------------------------------------------------------
# 1. High-Detail 204,800-Triangle Terrain Mesh
# ---------------------------------------------------------------------------


def build_terrain_glb() -> None:
    clear_scene()
    data = np.load(TERRAIN_DIR / "terrain_data.npz")
    xx = data["xx"]  # (R, C) Godot X
    zz = data["zz"]  # (R, C) Godot Z
    hh = data["height"]  # (R, C) Godot Y (up)
    ao = data["ao"]
    slope = data["slope"]
    convexity = data["convexity"]
    trail_dist = data["trail_dist"]

    rows, cols = hh.shape
    num_verts = rows * cols
    num_quads = (rows - 1) * (cols - 1)

    # Map Godot (X_g, Y_g, Z_g) -> Blender (X_b = X_g, Y_b = -Z_g, Z_b = Y_g)
    # Under glTF export_yup=True, (X_b, Y_b, Z_b) -> (X_b, Z_b, -Y_b) == (X_g, Y_g, Z_g)
    xb = xx.ravel()
    yb = (-zz).ravel()
    zb = hh.ravel()
    coords = np.column_stack([xb, yb, zb]).astype(np.float32).ravel()

    # Build quad loop vertex indices with +Z_b upward normal in Blender:
    # [v00 (r,c), v10 (r+1,c), v11 (r+1,c+1), v01 (r,c+1)]
    r_idx = np.arange(rows - 1, dtype=np.int32)[:, None]
    c_idx = np.arange(cols - 1, dtype=np.int32)[None, :]
    v00 = r_idx * cols + c_idx
    v10 = (r_idx + 1) * cols + c_idx
    v11 = (r_idx + 1) * cols + (c_idx + 1)
    v01 = r_idx * cols + (c_idx + 1)
    loops = np.stack([v00, v10, v11, v01], axis=-1).astype(np.int32).ravel()

    loop_starts = (np.arange(num_quads, dtype=np.int32) * 4)
    loop_totals = np.full(num_quads, 4, dtype=np.int32)

    mesh = bpy.data.meshes.new("TerrainChunkMesh")
    mesh.vertices.add(num_verts)
    mesh.vertices.foreach_set("co", coords)

    mesh.loops.add(num_quads * 4)
    mesh.loops.foreach_set("vertex_index", loops)

    mesh.polygons.add(num_quads)
    mesh.polygons.foreach_set("loop_start", loop_starts)
    mesh.polygons.foreach_set("loop_total", loop_totals)
    mesh.polygons.foreach_set("use_smooth", np.ones(num_quads, dtype=bool))

    # UV map: Godot UV = (c / (cols-1), r / (rows-1)) matching terrain_splatmap.png row/col.
    # Blender glTF flips V_gltf = 1 - V_blender, so set V_blender = 1 - r / (rows-1).
    u_grid = (np.arange(cols, dtype=np.float32) / float(cols - 1))[None, :]
    v_grid = 1.0 - (np.arange(rows, dtype=np.float32) / float(rows - 1))[:, None]
    u_vert = np.broadcast_to(u_grid, (rows, cols)).ravel()
    v_vert = np.broadcast_to(v_grid, (rows, cols)).ravel()

    uv_layer = mesh.uv_layers.new(name="UVMap")
    loop_uvs = np.column_stack([u_vert[loops], v_vert[loops]]).astype(np.float32).ravel()
    uv_layer.data.foreach_set("uv", loop_uvs)

    # Vertex Color attribute "Color" (POINT domain):
    # R = cavity AO, G = slope, B = ridge convexity, A = trail mask
    trail_mask = np.clip(1.0 - (trail_dist - 1.5) / 2.2, 0.0, 1.0)
    vcol = np.column_stack(
        [
            ao.ravel(),
            slope.ravel(),
            convexity.ravel(),
            trail_mask.ravel(),
        ]
    ).astype(np.float32).ravel()
    col_attr = mesh.color_attributes.new(name="Color", type="FLOAT_COLOR", domain="POINT")
    col_attr.data.foreach_set("color", vcol)

    mesh.update(calc_edges=True)
    mesh. materials.append(create_placeholder_material("HandpaintedTerrainMat", (0.36, 0.60, 0.28, 1.0)))

    obj = bpy.data.objects.new("TerrainChunk", mesh)
    bpy.context.collection.objects.link(obj)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj

    out_path = TERRAIN_DIR / "terrain_chunk.glb"
    export_selected_glb(out_path)
    print(f"Exported terrain mesh: {out_path} ({num_verts} verts, {num_quads * 2} tris)")


# ---------------------------------------------------------------------------
# 2. High-Detail Sculpted Hand-Painted Chiseled Rock Outcrops & Boulders
# ---------------------------------------------------------------------------


def sculpt_chiseled_rock_bmesh(
    bm: bmesh.types.BMesh,
    seed: int,
    scale_xyz: tuple[float, float, float],
    offset_xyz: tuple[float, float, float],
    num_planes: int = 16,
    chisel_sharpness: float = 0.72,
    strata_strength: float = 0.14,
) -> None:
    """
    Append a subdivided icosphere to `bm` and sculpt bold Ghibli/Wayfinder chiseled
    rock fracture planes, sedimentary strata ledges, and a grounded base.
    """
    rng = random.Random(seed)
    res = bmesh.ops.create_icosphere(bm, subdivisions=4, radius=1.0)
    verts = res["verts"]

    # Generate random planar cut normals + plane distances from center
    planes: list[tuple[Vector, float]] = []
    for _ in range(num_planes):
        theta = rng.uniform(0.0, 2.0 * math.pi)
        phi = math.acos(rng.uniform(-0.75, 0.95))
        n = Vector((math.sin(phi) * math.cos(theta), math.sin(phi) * math.sin(theta), math.cos(phi))).normalized()
        dist = rng.uniform(0.62, 0.94)
        planes.append((n, dist))

    seed_vec = Vector((seed * 1.37, seed * 2.91, seed * 0.73))

    for v in verts:
        p = v.co.copy()
        # 1. Multi-plane Voronoi/convex chiseled rock slicing (softened slightly for beveled edges)
        for pn, pdist in planes:
            proj = p.dot(pn)
            if proj > pdist:
                excess = proj - pdist
                p -= pn * (excess * chisel_sharpness)

        # 2. Ridged rock displacement + horizontal sedimentary strata steps
        n_val = noise.turbulence_vector(p * 1.45 + seed_vec, 3, False)
        ridged = 1.0 - abs(noise.noise(p * 2.1 + seed_vec))
        p += p.normalized() * (0.11 * ridged) + n_val * 0.08

        # Terraced horizontal strata shelves along Z_b (height)
        strata = math.sin((p.z * 3.6 + n_val.x * 1.2) * math.pi) * strata_strength
        p.x *= 1.0 + strata * 0.35
        p.y *= 1.0 + strata * 0.35

        # Scale to target rock proportions
        p.x *= scale_xyz[0]
        p.y *= scale_xyz[1]
        p.z *= scale_xyz[2]

        # Shift so bottom sits cleanly below Z=0 (preventing floating rocks on slopes!)
        p.z += scale_xyz[2] * 0.58
        if p.z < -0.28:
            p.z = -0.28 + (p.z + 0.28) * 0.2

        v.co = p + Vector(offset_xyz)


def finalize_rock_object(name: str, bm: bmesh.types.BMesh, uv_scale: float = 0.42) -> bpy.types.Object:
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # Smooth normals on shallow bevels, crisp crease feeling via vertex attributes
    for f in bm.faces:
        f.smooth = True

    # Box-projected seamless UVs so rock texture never stretches on steep sides
    uv_layer = bm.loops.layers.uv.verify()
    for f in bm.faces:
        fn = f.normal
        ax, ay, az = abs(fn.x), abs(fn.y), abs(fn.z)
        for loop in f.loops:
            co = loop.vert.co
            if az >= ax and az >= ay:
                uv = (co.x * uv_scale, co.y * uv_scale)
            elif ax >= ay:
                uv = (co.y * uv_scale, co.z * uv_scale)
            else:
                uv = (co.x * uv_scale, co.z * uv_scale)
            loop[uv_layer].uv = uv

    mesh = bpy.data.meshes.new(f"{name}Mesh")
    bm.to_mesh(mesh)
    bm.free()

    mesh.update()

    # Bake vertex colors:
    # R = upward moss cap weight, G = chiseled ridge highlight weight, B = ground/cavity AO
    num_v = len(mesh.vertices)
    z_vals = [v.co.z for v in mesh.vertices]
    z_min, z_max = min(z_vals), max(z_vals)
    z_span = max(z_max - z_min, 1e-4)

    # Estimate ridge convexity by comparing vertex normal alignment with neighbor average position
    bm_tmp = bmesh.new()
    bm_tmp.from_mesh(mesh)
    bm_tmp.verts.ensure_lookup_table()

    colors = np.zeros((num_v, 4), dtype=np.float32)
    for i, bv in enumerate(bm_tmp.verts):
        vn = bv.normal
        # Upward-facing ledges above bottom 25% collect lush moss!
        h_frac = (bv.co.z - z_min) / z_span
        up_moss = max(0.0, min(1.0, (vn.z - 0.42) * 2.4)) * max(0.0, min(1.0, (h_frac - 0.22) * 2.2))

        # Local convexity for painted edge highlight
        if len(bv.link_edges) > 0:
            avg_nb = sum((e.other_vert(bv).co for e in bv.link_edges), Vector((0.0, 0.0, 0.0))) / len(bv.link_edges)
            conv = (bv.co - avg_nb).dot(vn)
            ridge = max(0.0, min(1.0, conv * 14.0))
            cavity_ao = max(0.32, min(1.0, 0.72 + conv * 6.0)) * (0.55 + 0.45 * min(1.0, h_frac * 2.2))
        else:
            ridge = 0.0
            cavity_ao = 0.85

        colors[i] = (up_moss, ridge, cavity_ao, 1.0)

    bm_tmp.free()

    col_attr = mesh.color_attributes.new(name="Color", type="FLOAT_COLOR", domain="POINT")
    col_attr.data.foreach_set("color", colors.ravel())
    mesh.materials.append(create_placeholder_material(f"{name}Mat", (0.52, 0.53, 0.55, 1.0)))

    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    return obj


def build_rock_variants() -> None:
    # Variant 1: Tall Stratified Cliff Outcrop Cluster (3 interlocking monolith slabs)
    clear_scene()
    bm = bmesh.new()
    sculpt_chiseled_rock_bmesh(bm, seed=101, scale_xyz=(1.65, 1.25, 1.95), offset_xyz=(0.0, 0.0, 0.0), num_planes=18, chisel_sharpness=0.78, strata_strength=0.18)
    sculpt_chiseled_rock_bmesh(bm, seed=102, scale_xyz=(1.15, 1.05, 1.20), offset_xyz=(1.15, 0.45, -0.15), num_planes=15, chisel_sharpness=0.76, strata_strength=0.16)
    sculpt_chiseled_rock_bmesh(bm, seed=103, scale_xyz=(0.95, 0.85, 0.82), offset_xyz=(-1.05, -0.35, -0.20), num_planes=14, chisel_sharpness=0.74, strata_strength=0.14)
    obj = finalize_rock_object("CliffOutcrop", bm, uv_scale=0.36)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    export_selected_glb(ROCKS_DIR / "cliff_outcrop.glb")

    # Variant 2: Mossy Meadow Boulder Duo
    clear_scene()
    bm = bmesh.new()
    sculpt_chiseled_rock_bmesh(bm, seed=204, scale_xyz=(1.25, 1.05, 0.92), offset_xyz=(0.0, 0.0, 0.0), num_planes=14, chisel_sharpness=0.62, strata_strength=0.09)
    sculpt_chiseled_rock_bmesh(bm, seed=205, scale_xyz=(0.68, 0.62, 0.52), offset_xyz=(0.92, -0.42, -0.10), num_planes=12, chisel_sharpness=0.65, strata_strength=0.08)
    obj = finalize_rock_object("MossyBoulder", bm, uv_scale=0.45)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    export_selected_glb(ROCKS_DIR / "mossy_boulder.glb")

    # Variant 3: Trailside Chiseled Stones Trio
    clear_scene()
    bm = bmesh.new()
    sculpt_chiseled_rock_bmesh(bm, seed=307, scale_xyz=(0.62, 0.52, 0.44), offset_xyz=(-0.32, 0.12, 0.0), num_planes=13, chisel_sharpness=0.70, strata_strength=0.08)
    sculpt_chiseled_rock_bmesh(bm, seed=308, scale_xyz=(0.45, 0.40, 0.34), offset_xyz=(0.38, -0.18, -0.04), num_planes=12, chisel_sharpness=0.72, strata_strength=0.08)
    sculpt_chiseled_rock_bmesh(bm, seed=309, scale_xyz=(0.32, 0.28, 0.24), offset_xyz=(0.10, 0.42, -0.06), num_planes=10, chisel_sharpness=0.68, strata_strength=0.06)
    obj = finalize_rock_object("TrailStones", bm, uv_scale=0.58)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
    export_selected_glb(ROCKS_DIR / "trail_stones.glb")
    print("Exported 3 sculpted hand-painted rock outcrop variants.")


def main() -> None:
    build_terrain_glb()
    build_rock_variants()


if __name__ == "__main__":
    main()
