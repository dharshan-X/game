#!/usr/bin/env python3
"""
Blender 4.0 Headless 3D Botanical Modeler for Hand-Painted Open World.

Run via:
  blender --background --python tools/build_foliage_models_blender.py

Models 9 high-detail 3D assets with sculpted organic trunks/roots, curved multi-segment
foliage cards & 3D blades, transferred spherical canopy-cloud vertex normals (Ghibli /
BotW / Genshin technique), atlas UVs, and RGBA vertex colors (wind weight, phase/tint, AO/height):

Trees (assets/models/trees/):
  1. tree_ancient_oak.glb
  2. tree_silver_birch.glb
  3. tree_highland_pine.glb

Bushes (assets/models/bushes/):
  4. bush_lush_shrub.glb
  5. bush_wildrose.glb
  6. bush_fern_thicket.glb

Grass & Meadow Flora (assets/models/grass/):
  7. grass_tuft_lush.glb
  8. grass_tuft_tall.glb
  9. grass_wildflower_patch.glb
"""

from __future__ import annotations

import math
import random
from dataclasses import dataclass, field
from pathlib import Path
import numpy as np

import bpy
from mathutils import Vector, Matrix

ROOT = Path(__file__).resolve().parents[1]
TREES_DIR = ROOT / "assets" / "models" / "trees"
BUSHES_DIR = ROOT / "assets" / "models" / "bushes"
GRASS_DIR = ROOT / "assets" / "models" / "grass"


# ---------------------------------------------------------------------------
# Explicit Geometry Builder with Custom Normals, UVs, Multi-Materials & VCols
# ---------------------------------------------------------------------------


@dataclass
class GeometryBuffer:
    """
    Accumulates vertices, triangles/quads, UVs, custom vertex normals, vertex colors,
    and material indices so complex multi-surface botanical models preserve exact
    transferred spherical canopy normals alongside sculptural bark normals!
    """

    verts: list[tuple[float, float, float]] = field(default_factory=list)
    normals: list[tuple[float, float, float]] = field(default_factory=list)
    vcols: list[tuple[float, float, float, float]] = field(default_factory=list)
    faces: list[tuple[int, ...]] = field(default_factory=list)
    face_uvs: list[list[tuple[float, float]]] = field(default_factory=list)
    face_mats: list[int] = field(default_factory=list)

    def add_vert(
        self,
        pos: Vector,
        normal: Vector,
        vcol: tuple[float, float, float, float],
    ) -> int:
        idx = len(self.verts)
        self.verts.append((float(pos.x), float(pos.y), float(pos.z)))
        n = normal.normalized() if normal.length > 1e-6 else Vector((0.0, 0.0, 1.0))
        self.normals.append((float(n.x), float(n.y), float(n.z)))
        self.vcols.append(
            (
                max(0.0, min(1.0, float(vcol[0]))),
                max(0.0, min(1.0, float(vcol[1]))),
                max(0.0, min(1.0, float(vcol[2]))),
                max(0.0, min(1.0, float(vcol[3]))),
            )
        )
        return idx

    def add_face(
        self,
        v_indices: tuple[int, ...],
        uvs: list[tuple[float, float]],
        mat_index: int,
    ) -> None:
        self.faces.append(v_indices)
        self.face_uvs.append(uvs)
        self.face_mats.append(mat_index)

    def to_blender_object(self, name: str, material_names: list[str]) -> bpy.types.Object:
        mesh = bpy.data.meshes.new(f"{name}Mesh")
        num_v = len(self.verts)
        num_f = len(self.faces)
        loop_counts = [len(f) for f in self.faces]
        total_loops = sum(loop_counts)

        mesh.vertices.add(num_v)
        mesh.vertices.foreach_set("co", np.array(self.verts, dtype=np.float32).ravel())

        flat_loops = [vi for f in self.faces for vi in f]
        loop_starts = []
        acc = 0
        for lc in loop_counts:
            loop_starts.append(acc)
            acc += lc

        mesh.loops.add(total_loops)
        mesh.loops.foreach_set("vertex_index", np.array(flat_loops, dtype=np.int32))

        mesh.polygons.add(num_f)
        mesh.polygons.foreach_set("loop_start", np.array(loop_starts, dtype=np.int32))
        mesh.polygons.foreach_set("loop_total", np.array(loop_counts, dtype=np.int32))
        mesh.polygons.foreach_set("material_index", np.array(self.face_mats, dtype=np.int32))
        mesh.polygons.foreach_set("use_smooth", np.ones(num_f, dtype=bool))

        uv_layer = mesh.uv_layers.new(name="UVMap")
        flat_uvs = np.array([uv for fuv in self.face_uvs for uv in fuv], dtype=np.float32).ravel()
        uv_layer.data.foreach_set("uv", flat_uvs)

        col_attr = mesh.color_attributes.new(name="Color", type="FLOAT_COLOR", domain="POINT")
        col_attr.data.foreach_set("color", np.array(self.vcols, dtype=np.float32).ravel())

        for mname in material_names:
            mat = bpy.data.materials.new(name=mname)
            mat.use_nodes = True
            mesh.materials.append(mat)

        mesh.update(calc_edges=True)
        if hasattr(mesh, "use_auto_smooth"):
            mesh.use_auto_smooth = True
        mesh.normals_split_custom_set_from_vertices([Vector(n) for n in self.normals])

        obj = bpy.data.objects.new(name, mesh)
        bpy.context.collection.objects.link(obj)
        return obj


def clear_scene() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)


def export_object_glb(obj: bpy.types.Object, filepath: Path) -> None:
    filepath.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj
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


def atlas_uv(qx: int, qy: int, local_u: float, local_v_bottom_to_top: float, pad: float = 0.025) -> tuple[float, float]:
    """
    Map card UV (local_u in [0..1], local_v in [0..1] from stem base -> leaf tip)
    to Blender UV for 2x2 PNG quadrant (qx in {0,1}, qy in {0,1} where qy=0 is top row).
    """
    u_img = (qx * 0.5) + pad + local_u * (0.5 - 2.0 * pad)
    v_img = ((qy + 1) * 0.5 - pad) - local_v_bottom_to_top * (0.5 - 2.0 * pad)
    return (u_img, 1.0 - v_img)


# ---------------------------------------------------------------------------
# Organic Branch, Root, & Bark Tube Generator
# ---------------------------------------------------------------------------


def orthonormal_frame(tangent: Vector) -> tuple[Vector, Vector]:
    t = tangent.normalized()
    up = Vector((0.0, 0.0, 1.0)) if abs(t.z) < 0.92 else Vector((1.0, 0.0, 0.0))
    n1 = t.cross(up).normalized()
    n2 = t.cross(n1).normalized()
    return n1, n2


def eval_catmull_spline_3d(pts: list[Vector], steps_per_seg: int) -> list[Vector]:
    ext = [pts[0]] + list(pts) + [pts[-1]]
    out: list[Vector] = []
    for i in range(1, len(ext) - 2):
        p0, p1, p2, p3 = ext[i - 1], ext[i], ext[i + 1], ext[i + 2]
        for s in range(steps_per_seg):
            t = s / float(steps_per_seg)
            t2 = t * t
            t3 = t2 * t
            pos = 0.5 * (
                (2.0 * p1)
                + (-p0 + p2) * t
                + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2
                + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3
            )
            out.append(pos)
    out.append(pts[-1].copy())
    return out


def add_organic_branch_tube(
    buf: GeometryBuffer,
    ctrl_pts: list[Vector],
    r_start: float,
    r_end: float,
    radial_segs: int,
    steps_per_seg: int,
    mat_index: int,
    flute_amp: float = 0.0,
    flute_freq: int = 6,
    uv_u_scale: float = 1.6,
    uv_v_scale: float = 0.42,
    wind_base: float = 0.0,
    wind_tip: float = 0.15,
    phase_seed: float = 0.2,
    cap_tip: bool = True,
) -> list[tuple[Vector, Vector, float]]:
    """
    Sweep an organic bark tube with parallel-transport frames, root/bark fluting,
    seamless cylindrical UVs, and smooth outward geometric normals.
    Returns sampled spine [(pos, tangent, radius), ...].
    """
    spine = eval_catmull_spline_3d(ctrl_pts, steps_per_seg)
    n_rings = len(spine)

    # Parallel transport frame along spine to prevent twisting seams
    tangents: list[Vector] = []
    for i in range(n_rings):
        if i == 0:
            t = (spine[1] - spine[0]).normalized()
        elif i == n_rings - 1:
            t = (spine[-1] - spine[-2]).normalized()
        else:
            t = (spine[i + 1] - spine[i - 1]).normalized()
        tangents.append(t)

    n1, n2 = orthonormal_frame(tangents[0])
    frames: list[tuple[Vector, Vector]] = [(n1, n2)]
    for i in range(1, n_rings):
        prev_t = tangents[i - 1]
        cur_t = tangents[i]
        axis = prev_t.cross(cur_t)
        if axis.length > 1e-6:
            angle = math.acos(max(-1.0, min(1.0, prev_t.dot(cur_t))))
            rot = Matrix.Rotation(angle, 3, axis.normalized())
            n1 = (rot @ n1).normalized()
            n2 = cur_t.cross(n1).normalized()
        frames.append((n1, n2))

    # Build rings (radial_segs + 1 welded seam vertices for continuous UVs)
    ring_vert_ids: list[list[int]] = []
    arc_len = 0.0
    spine_info: list[tuple[Vector, Vector, float]] = []

    for i in range(n_rings):
        if i > 0:
            arc_len += (spine[i] - spine[i - 1]).length
        frac = i / float(max(n_rings - 1, 1))
        # Natural botanical taper + subtle basal flare when wind_base == 0
        flare = 1.28 * math.exp(-frac * 7.5) if wind_base == 0.0 and flute_amp > 0.0 else 0.0
        rad = (r_start * ((1.0 - frac) ** 0.82) + r_end * frac) * (1.0 + flare)
        spine_info.append((spine[i], tangents[i], rad))

        fn1, fn2 = frames[i]
        wind_w = wind_base + (wind_tip - wind_base) * (frac ** 1.4)
        # AO darker near ground roots and inner branch forks
        ao = max(0.38, min(1.0, 0.52 + 0.48 * min(1.0, spine[i].z / 2.2)))

        ring_ids: list[int] = []
        for j in range(radial_segs + 1):
            ang = (j / float(radial_segs)) * 2.0 * math.pi
            ca, sa = math.cos(ang), math.sin(ang)
            radial_dir = (fn1 * ca + fn2 * sa).normalized()

            # Longitudinal bark fluting & buttress creases (strongest near base)
            flute = 1.0 + flute_amp * ((1.0 - frac) ** 1.3) * math.cos(ang * flute_freq + frac * 2.4)
            pos = spine[i] + radial_dir * (rad * flute)

            # Perturb normal slightly by flute derivative for rich 3D bark groove shading
            flute_deriv = -flute_amp * ((1.0 - frac) ** 1.3) * flute_freq * math.sin(ang * flute_freq + frac * 2.4)
            tang_circle = (-fn1 * sa + fn2 * ca)
            norm = (radial_dir - tang_circle * (flute_deriv * 0.22)).normalized()

            vid = buf.add_vert(pos, norm, (wind_w, phase_seed, ao, 1.0))
            ring_ids.append(vid)
        ring_vert_ids.append(ring_ids)

    # Connect rings with quads
    arc_vals = [0.0]
    for i in range(1, n_rings):
        arc_vals.append(arc_vals[-1] + (spine[i] - spine[i - 1]).length)

    for i in range(n_rings - 1):
        v0_uv = arc_vals[i] * uv_v_scale
        v1_uv = arc_vals[i + 1] * uv_v_scale
        r0 = ring_vert_ids[i]
        r1 = ring_vert_ids[i + 1]
        for j in range(radial_segs):
            u0_uv = (j / float(radial_segs)) * uv_u_scale
            u1_uv = ((j + 1) / float(radial_segs)) * uv_u_scale
            buf.add_face(
                (r0[j], r0[j + 1], r1[j + 1], r1[j]),
                [(u0_uv, v0_uv), (u1_uv, v0_uv), (u1_uv, v1_uv), (u0_uv, v1_uv)],
                mat_index,
            )

    if cap_tip and r_end > 0.008:
        tip_pos = spine[-1] + tangents[-1] * (r_end * 0.8)
        tip_id = buf.add_vert(tip_pos, tangents[-1], (wind_tip, phase_seed, 0.9, 1.0))
        last_ring = ring_vert_ids[-1]
        for j in range(radial_segs):
            buf.add_face(
                (last_ring[j], last_ring[j + 1], tip_id),
                [(0.3, 0.5), (0.7, 0.5), (0.5, 0.9)],
                mat_index,
            )

    return spine_info


# ---------------------------------------------------------------------------
# Curved Foliage Bouquet Cards with Transferred Spherical Cloud Normals
# ---------------------------------------------------------------------------


def add_curved_foliage_card(
    buf: GeometryBuffer,
    center: Vector,
    normal_dir: Vector,
    up_hint: Vector,
    width: float,
    height: float,
    curvature: float,
    qx: int,
    qy: int,
    mat_index: int,
    lobe_center: Vector,
    crown_center: Vector,
    crown_normal_blend: float,
    wind_weight: float,
    tint_seed: float,
    ao_base: float,
    atlas_is_2x2: bool = True,
    pivot_at_bottom: bool = False,
) -> None:
    """
    Create a 2x2-quad (9-vertex, 4-quad = 8-tri) domed/cupped foliage bouquet card.
    Instead of flat face normals, every vertex receives a smooth outward canopy-cloud
    normal blended between the local lobe center and the overall tree/bush crown!
    """
    fwd = normal_dir.normalized()
    if abs(fwd.dot(up_hint.normalized())) > 0.95:
        up_hint = Vector((1.0, 0.0, 0.0)) if abs(fwd.x) < 0.8 else Vector((0.0, 1.0, 0.0))
    right = up_hint.cross(fwd).normalized()
    up = fwd.cross(right).normalized()

    grid_ids: list[list[int]] = []
    grid_uvs: list[list[tuple[float, float]]] = []

    for iv in range(3):
        lv = iv / 2.0  # 0.0 (bottom stem) -> 1.0 (top tip)
        y_off = (lv * height) if pivot_at_bottom else ((lv - 0.45) * height)
        row_ids: list[int] = []
        row_uvs: list[tuple[float, float]] = []
        for iu in range(3):
            lu = iu / 2.0  # 0.0 -> 1.0
            x_off = (lu - 0.5) * width
            # Gentle spherical/cupped dome camber so cards have 3D volume from every angle
            un = (lu - 0.5) * 2.0
            vn = (lv - 0.5) * 2.0
            dome_z = curvature * (1.0 - 0.55 * (un * un + vn * vn))

            pos = center + right * x_off + up * y_off + fwd * dome_z

            # Transferred Spherical Canopy Normal!
            lobe_n = (pos - lobe_center)
            lobe_n = lobe_n.normalized() if lobe_n.length > 1e-4 else fwd
            crown_n = (pos - crown_center)
            crown_n = crown_n.normalized() if crown_n.length > 1e-4 else Vector((0.0, 0.0, 1.0))
            # Slightly bias upward (+Z in Blender = +Y in Godot) for warm Ghibli sky light!
            custom_n = (lobe_n * (1.0 - crown_normal_blend) + crown_n * crown_normal_blend + Vector((0.0, 0.0, 0.22))).normalized()

            # Outer card vertices flutter more in wind than stem center
            edge_flutter = 0.35 + 0.65 * min(1.0, math.sqrt(un * un * 0.6 + lv * lv))
            v_ao = max(0.28, min(1.0, ao_base * (0.82 + 0.26 * lv)))

            vid = buf.add_vert(pos, custom_n, (wind_weight * edge_flutter, tint_seed, v_ao, 1.0))
            row_ids.append(vid)
            if atlas_is_2x2:
                row_uvs.append(atlas_uv(qx, qy, lu, lv))
            else:
                row_uvs.append((lu, lv))
        grid_ids.append(row_ids)
        grid_uvs.append(row_uvs)

    for iv in range(2):
        for iu in range(2):
            buf.add_face(
                (
                    grid_ids[iv][iu],
                    grid_ids[iv][iu + 1],
                    grid_ids[iv + 1][iu + 1],
                    grid_ids[iv + 1][iu],
                ),
                [
                    grid_uvs[iv][iu],
                    grid_uvs[iv][iu + 1],
                    grid_uvs[iv + 1][iu + 1],
                    grid_uvs[iv + 1][iu],
                ],
                mat_index,
            )


def populate_canopy_cloud_lobe(
    buf: GeometryBuffer,
    rng: random.Random,
    lobe_center: Vector,
    radii: Vector,
    crown_center: Vector,
    num_cards: int,
    card_size_range: tuple[float, float],
    qx: int,
    qy: int,
    mat_index: int,
    wind_base: float = 0.55,
    ao_lobe: float = 0.85,
) -> None:
    """
    Build a lush, fluffy 3D painted foliage cloud lobe using a Fibonacci-distributed shell
    of overlapping domed leaf-bouquet cards + interior core volume cards (no hollow gaps!).
    """
    golden_angle = math.pi * (3.0 - math.sqrt(5.0))

    # 1. Dense inner core crossed cards (darker AO prevents see-through holes)
    core_count = max(4, num_cards // 4)
    for k in range(core_count):
        ang = (k / float(core_count)) * math.pi + rng.uniform(-0.25, 0.25)
        tilt = rng.uniform(-0.4, 0.4)
        ndir = Vector((math.cos(ang), math.sin(ang), tilt)).normalized()
        offset = Vector((rng.uniform(-0.25, 0.25) * radii.x, rng.uniform(-0.25, 0.25) * radii.y, rng.uniform(-0.2, 0.2) * radii.z))
        csize = rng.uniform(card_size_range[0] * 1.05, card_size_range[1] * 1.18)
        add_curved_foliage_card(
            buf,
            center=lobe_center + offset,
            normal_dir=ndir,
            up_hint=Vector((0.0, 0.0, 1.0)),
            width=csize,
            height=csize * 0.95,
            curvature=csize * 0.14,
            qx=qx,
            qy=qy,
            mat_index=mat_index,
            lobe_center=lobe_center,
            crown_center=crown_center,
            crown_normal_blend=0.35,
            wind_weight=wind_base * 0.65,
            tint_seed=rng.random(),
            ao_base=ao_lobe * 0.62,
        )

    # 2. Fluffy outer Fibonacci shell cards oriented mostly outward with organic tilt
    for i in range(num_cards):
        z_unit = 1.0 - (2.0 * (i + 0.5) / float(num_cards))
        # Bias slightly more cards toward upper & side hemispheres than very bottom
        z_unit = z_unit * 0.88 + 0.12
        z_unit = max(-0.95, min(0.98, z_unit))
        r_xy = math.sqrt(max(0.0, 1.0 - z_unit * z_unit))
        theta = i * golden_angle + rng.uniform(-0.28, 0.28)

        unit_dir = Vector((r_xy * math.cos(theta), r_xy * math.sin(theta), z_unit))
        shell_r = rng.uniform(0.66, 0.98)
        local_offset = Vector((unit_dir.x * radii.x * shell_r, unit_dir.y * radii.y * shell_r, unit_dir.z * radii.z * shell_r))
        card_pos = lobe_center + local_offset

        # Tilt normal outward with slight random yaw/pitch so silhouettes overlap organically
        jitter = Vector((rng.uniform(-0.42, 0.42), rng.uniform(-0.42, 0.42), rng.uniform(-0.32, 0.38)))
        card_n = (unit_dir + jitter).normalized()
        up_rot = Vector((rng.uniform(-0.35, 0.35), rng.uniform(-0.35, 0.35), 1.0)).normalized()

        csize = rng.uniform(card_size_range[0], card_size_range[1])
        # Higher cards on lobe receive brighter sunlit AO
        height_ao = ao_lobe * (0.76 + 0.28 * (z_unit * 0.5 + 0.5))

        add_curved_foliage_card(
            buf,
            center=card_pos,
            normal_dir=card_n,
            up_hint=up_rot,
            width=csize,
            height=csize * rng.uniform(0.90, 1.08),
            curvature=csize * 0.20,
            qx=qx,
            qy=qy,
            mat_index=mat_index,
            lobe_center=lobe_center,
            crown_center=crown_center,
            crown_normal_blend=0.30,
            wind_weight=wind_base * rng.uniform(0.85, 1.20),
            tint_seed=rng.random(),
            ao_base=height_ao,
        )


# ---------------------------------------------------------------------------
# 1. Tree Builders (Ancient Oak, Silver Birch, Highland Pine)
# ---------------------------------------------------------------------------


def build_ancient_oak() -> None:
    clear_scene()
    rng = random.Random(1001)
    buf = GeometryBuffer()
    # Material 0: OakBarkMat, Material 1: TreeLeavesMat
    BARK, LEAVES = 0, 1

    # Main gnarled S-curved trunk from z=-0.25 up to z=5.2m
    trunk_pts = [
        Vector((0.0, 0.0, -0.25)),
        Vector((0.08, -0.05, 1.1)),
        Vector((-0.18, 0.12, 2.5)),
        Vector((-0.06, 0.22, 3.8)),
        Vector((0.12, 0.10, 5.1)),
    ]
    add_organic_branch_tube(
        buf,
        trunk_pts,
        r_start=0.68,
        r_end=0.34,
        radial_segs=14,
        steps_per_seg=6,
        mat_index=BARK,
        flute_amp=0.14,
        flute_freq=7,
        uv_u_scale=2.2,
        uv_v_scale=0.38,
        wind_base=0.0,
        wind_tip=0.06,
        cap_tip=False,
    )

    # 6 Sinuous Flared Buttress Roots gripping the earth
    for r_i in range(6):
        ang = (r_i / 6.0) * 2.0 * math.pi + rng.uniform(-0.22, 0.22)
        ca, sa = math.cos(ang), math.sin(ang)
        reach = rng.uniform(1.55, 2.15)
        r_pts = [
            Vector((ca * 0.34, sa * 0.34, 1.05)),
            Vector((ca * 0.78, sa * 0.78, 0.42)),
            Vector((ca * (reach * 0.72) - sa * 0.18, sa * (reach * 0.72) + ca * 0.18, 0.08)),
            Vector((ca * reach, sa * reach, -0.26)),
        ]
        add_organic_branch_tube(
            buf,
            r_pts,
            r_start=0.28,
            r_end=0.06,
            radial_segs=8,
            steps_per_seg=5,
            mat_index=BARK,
            flute_amp=0.08,
            flute_freq=4,
            uv_u_scale=1.0,
            uv_v_scale=0.5,
            wind_base=0.0,
            wind_tip=0.0,
        )

    # Sweeping Primary Boughs & Secondary Limbs + Canopy Cloud Lobes
    crown_center = Vector((0.0, 0.0, 7.2))
    bough_specs = [
        # (start_z, azimuth_deg, reach_xy, end_z, lobe_radii, cards)
        (3.5, 18.0, 3.6, 6.6, Vector((2.25, 2.15, 1.65)), 24),
        (3.7, 94.0, 3.4, 6.9, Vector((2.15, 2.25, 1.60)), 24),
        (3.4, 172.0, 3.8, 6.4, Vector((2.35, 2.10, 1.65)), 24),
        (3.9, 248.0, 3.5, 7.1, Vector((2.15, 2.20, 1.65)), 24),
        (4.1, 315.0, 3.2, 7.3, Vector((2.10, 2.05, 1.55)), 22),
        # Upper crown boughs
        (4.8, 52.0, 2.2, 8.6, Vector((2.20, 2.15, 1.75)), 24),
        (4.9, 140.0, 2.1, 8.8, Vector((2.15, 2.10, 1.70)), 24),
        (5.0, 225.0, 2.0, 8.7, Vector((2.10, 2.15, 1.70)), 22),
        (5.0, 305.0, 1.8, 9.0, Vector((2.05, 2.05, 1.65)), 22),
        # Central apex crown dome
        (5.0, 10.0, 0.45, 9.8, Vector((2.50, 2.45, 1.90)), 28),
    ]

    for b_idx, (sz, az_deg, reach, ez, l_rad, n_cards) in enumerate(bough_specs):
        az = math.radians(az_deg)
        ca, sa = math.cos(az), math.sin(az)
        p0 = Vector((0.05 * ca, 0.10 + 0.05 * sa, sz))
        pmid1 = Vector((ca * reach * 0.42 - sa * 0.25, sa * reach * 0.42 + ca * 0.25, sz + (ez - sz) * 0.46))
        pmid2 = Vector((ca * reach * 0.78 + sa * 0.18, sa * reach * 0.78 - ca * 0.18, sz + (ez - sz) * 0.80))
        pend = Vector((ca * reach, sa * reach, ez))

        add_organic_branch_tube(
            buf,
            [p0, pmid1, pmid2, pend],
            r_start=0.25 if sz < 4.5 else 0.19,
            r_end=0.055,
            radial_segs=8,
            steps_per_seg=5,
            mat_index=BARK,
            uv_u_scale=1.2,
            uv_v_scale=0.45,
            wind_base=0.05,
            wind_tip=0.22,
            phase_seed=(b_idx * 0.17) % 1.0,
        )

        # Forking sub-branch cradling lower/outer satellite foliage puff
        sub_az = az + rng.uniform(-0.55, 0.55)
        sca, ssa = math.cos(sub_az), math.sin(sub_az)
        sub_end = pmid2 + Vector((sca * 1.45, ssa * 1.45, rng.uniform(0.4, 1.1)))
        add_organic_branch_tube(
            buf,
            [pmid1, pmid2, sub_end],
            r_start=0.12,
            r_end=0.035,
            radial_segs=6,
            steps_per_seg=4,
            mat_index=BARK,
            uv_u_scale=0.9,
            uv_v_scale=0.5,
            wind_base=0.10,
            wind_tip=0.28,
            phase_seed=((b_idx + 3) * 0.23) % 1.0,
        )

        # Main bough canopy cloud lobe (Q(0,0) Oak Broadleaf Bouquet)
        ao_val = 0.78 + 0.22 * min(1.0, (ez - 5.5) / 4.2)
        populate_canopy_cloud_lobe(
            buf,
            rng,
            lobe_center=pend + Vector((0.0, 0.0, 0.35)),
            radii=l_rad,
            crown_center=crown_center,
            num_cards=n_cards,
            card_size_range=(1.75, 2.45),
            qx=0,
            qy=0,
            mat_index=LEAVES,
            wind_base=0.58,
            ao_lobe=ao_val,
        )

        # Satellite sub-cloud on alternating boughs for rich Ghibli silhouette breakup!
        if b_idx % 2 == 0:
            populate_canopy_cloud_lobe(
                buf,
                rng,
                lobe_center=sub_end + Vector((0.0, 0.0, 0.15)),
                radii=l_rad * 0.65,
                crown_center=crown_center,
                num_cards=13,
                card_size_range=(1.45, 2.00),
                qx=0,
                qy=0,
                mat_index=LEAVES,
                wind_base=0.68,
                ao_lobe=ao_val * 0.90,
            )

    obj = buf.to_blender_object("TreeAncientOak", ["OakBarkMat", "TreeLeavesMat"])
    export_object_glb(obj, TREES_DIR / "tree_ancient_oak.glb")
    print(f"Exported tree_ancient_oak.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")


def build_silver_birch() -> None:
    clear_scene()
    rng = random.Random(2002)
    buf = GeometryBuffer()
    BARK, LEAVES = 0, 1
    crown_center = Vector((0.0, 0.0, 6.4))

    # Graceful twin leaning birch trunks + slender third stem
    stem_defs = [
        # Main tall graceful stem
        (
            [
                Vector((-0.08, 0.0, -0.22)),
                Vector((-0.24, 0.12, 2.2)),
                Vector((-0.42, 0.25, 4.8)),
                Vector((-0.30, 0.18, 7.6)),
                Vector((-0.15, 0.08, 9.6)),
            ],
            0.26,
            0.05,
        ),
        # Companion arching stem
        (
            [
                Vector((0.12, -0.04, -0.22)),
                Vector((0.46, -0.22, 2.0)),
                Vector((0.88, -0.38, 4.3)),
                Vector((1.05, -0.28, 6.8)),
                Vector((0.92, -0.15, 8.4)),
            ],
            0.20,
            0.045,
        ),
        # Young side sapling stem
        (
            [
                Vector((0.02, 0.14, -0.22)),
                Vector((-0.18, 0.58, 1.6)),
                Vector((-0.48, 1.02, 3.4)),
                Vector((-0.62, 1.18, 5.2)),
            ],
            0.13,
            0.035,
        ),
    ]

    for s_idx, (pts, r0, r1) in enumerate(stem_defs):
        spine = add_organic_branch_tube(
            buf,
            pts,
            r_start=r0,
            r_end=r1,
            radial_segs=10,
            steps_per_seg=5,
            mat_index=BARK,
            flute_amp=0.06,
            flute_freq=5,
            uv_u_scale=1.4,
            uv_v_scale=0.45,
            wind_base=0.0,
            wind_tip=0.22,
            phase_seed=s_idx * 0.31,
        )

        # Delicate ascending branches & airy birch foliage puffs along upper 60% of each stem
        branch_count = 6 if s_idx == 0 else (5 if s_idx == 1 else 3)
        for b in range(branch_count):
            t_frac = 0.38 + 0.56 * (b / float(max(branch_count - 1, 1)))
            sp_i = min(len(spine) - 1, int(t_frac * (len(spine) - 1)))
            origin = spine[sp_i][0]
            az = b * 2.35 + s_idx * 1.4 + rng.uniform(-0.3, 0.3)
            reach = rng.uniform(1.15, 2.05) * (1.15 - 0.35 * t_frac)
            rise = rng.uniform(1.0, 1.8)
            bend = origin + Vector((math.cos(az) * reach * 0.55, math.sin(az) * reach * 0.55, rise * 0.6))
            tip = origin + Vector((math.cos(az) * reach, math.sin(az) * reach, rise))

            add_organic_branch_tube(
                buf,
                [origin, bend, tip],
                r_start=max(0.04, r0 * (1.0 - t_frac * 0.65) * 0.45),
                r_end=0.02,
                radial_segs=6,
                steps_per_seg=4,
                mat_index=BARK,
                uv_u_scale=0.8,
                uv_v_scale=0.5,
                wind_base=0.12,
                wind_tip=0.35,
                phase_seed=((s_idx + b) * 0.19) % 1.0,
            )

            lobe_scale = rng.uniform(1.15, 1.65) * (1.12 - 0.22 * t_frac)
            populate_canopy_cloud_lobe(
                buf,
                rng,
                lobe_center=tip + Vector((0.0, 0.0, 0.2)),
                radii=Vector((lobe_scale, lobe_scale, lobe_scale * 0.85)),
                crown_center=crown_center,
                num_cards=16,
                card_size_range=(1.30, 1.85),
                qx=1,
                qy=0,  # Airy Sunlit Birch/Aspen Leaf Spray!
                mat_index=LEAVES,
                wind_base=0.72,
                ao_lobe=0.82 + 0.18 * t_frac,
            )

        # Crown puff at top of each birch stem
        populate_canopy_cloud_lobe(
            buf,
            rng,
            lobe_center=pts[-1] + Vector((0.0, 0.0, 0.35)),
            radii=Vector((1.45, 1.45, 1.30)) * (0.85 if s_idx == 2 else 1.0),
            crown_center=crown_center,
            num_cards=18,
            card_size_range=(1.35, 1.85),
            qx=1,
            qy=0,
            mat_index=LEAVES,
            wind_base=0.78,
            ao_lobe=0.96,
        )

    obj = buf.to_blender_object("TreeSilverBirch", ["BirchBarkMat", "TreeLeavesMat"])
    export_object_glb(obj, TREES_DIR / "tree_silver_birch.glb")
    print(f"Exported tree_silver_birch.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")


def build_highland_pine() -> None:
    clear_scene()
    rng = random.Random(3003)
    buf = GeometryBuffer()
    BARK, LEAVES = 0, 1

    # Tall subtly wind-curved highland pine trunk (13.2m tall)
    trunk_pts = [
        Vector((0.0, 0.0, -0.25)),
        Vector((0.06, -0.03, 2.8)),
        Vector((-0.10, 0.08, 6.2)),
        Vector((0.05, 0.14, 9.8)),
        Vector((0.12, 0.08, 13.0)),
    ]
    spine = add_organic_branch_tube(
        buf,
        trunk_pts,
        r_start=0.44,
        r_end=0.04,
        radial_segs=11,
        steps_per_seg=5,
        mat_index=BARK,
        flute_amp=0.10,
        flute_freq=6,
        uv_u_scale=1.6,
        uv_v_scale=0.42,
        wind_base=0.0,
        wind_tip=0.26,
    )

    # 5 Flared roots
    for r_i in range(5):
        ang = (r_i / 5.0) * 2.0 * math.pi + rng.uniform(-0.2, 0.2)
        ca, sa = math.cos(ang), math.sin(ang)
        reach = rng.uniform(1.1, 1.45)
        add_organic_branch_tube(
            buf,
            [
                Vector((ca * 0.24, sa * 0.24, 0.72)),
                Vector((ca * 0.65, sa * 0.65, 0.20)),
                Vector((ca * reach, sa * reach, -0.24)),
            ],
            r_start=0.18,
            r_end=0.045,
            radial_segs=6,
            steps_per_seg=4,
            mat_index=BARK,
            wind_base=0.0,
            wind_tip=0.0,
        )

    # 13 Dense Cascading Conical Whorls of Sweeping Drooping Pine Boughs (no bare stem gaps!)
    crown_center = Vector((0.0, 0.0, 7.2))
    num_tiers = 13
    for tier in range(num_tiers):
        t_frac = tier / float(num_tiers - 1)  # 0 (z~1.65m) -> 1 (z~12.45m)
        z_attach = 1.65 + t_frac * 10.80
        sp_idx = min(len(spine) - 1, int((z_attach / 13.0) * (len(spine) - 1)))
        trunk_p = spine[sp_idx][0]

        tier_radius = (3.45 * ((1.0 - t_frac) ** 0.78) + 0.55) * rng.uniform(0.93, 1.07)
        boughs_in_tier = max(5, int(round(8 - 3.0 * t_frac)))
        tier_rot = tier * 0.85

        for b in range(boughs_in_tier):
            az = tier_rot + (b / float(boughs_in_tier)) * 2.0 * math.pi + rng.uniform(-0.20, 0.20)
            ca, sa = math.cos(az), math.sin(az)
            reach = tier_radius * rng.uniform(0.90, 1.12)
            droop = (0.95 * (1.0 - t_frac) + 0.22)

            p_mid = trunk_p + Vector((ca * reach * 0.55, sa * reach * 0.55, -droop * 0.85))
            p_tip = trunk_p + Vector((ca * reach, sa * reach, -droop * 0.65 + 0.16))

            add_organic_branch_tube(
                buf,
                [trunk_p, p_mid, p_tip],
                r_start=0.09 * (1.0 - 0.55 * t_frac),
                r_end=0.018,
                radial_segs=5,
                steps_per_seg=3,
                mat_index=BARK,
                wind_base=0.08 + 0.16 * t_frac,
                wind_tip=0.35 + 0.20 * t_frac,
                phase_seed=((tier * 5 + b) * 0.13) % 1.0,
            )

            # Fuller cascading Pine Needle Bough Fan cards (Q(0,1)) overlapping the tier below!
            fan_w = (2.15 * (1.0 - 0.50 * t_frac) + 0.68)
            fan_h = fan_w * 1.12
            out_dir = Vector((ca, sa, 0.0)).normalized()
            lobe_c = trunk_p + Vector((0.0, 0.0, -0.45))

            for sub_f, (along, pitch_up, roll_j) in enumerate([(0.34, 0.52, -0.24), (0.64, 0.42, 0.24), (0.90, 0.30, 0.0)]):
                c_pos = trunk_p.lerp(p_tip, along) + Vector((0.0, 0.0, 0.06))
                card_up = (out_dir * 0.88 + Vector((0.0, 0.0, -0.14 + 0.10 * sub_f))).normalized()
                side_vec = Vector((-sa, ca, 0.0))
                card_n = (Vector((0.0, 0.0, pitch_up)) + out_dir * 0.42 + side_vec * roll_j).normalized()

                add_curved_foliage_card(
                    buf,
                    center=c_pos,
                    normal_dir=card_n,
                    up_hint=card_up,
                    width=fan_w * (1.06 - 0.10 * sub_f),
                    height=fan_h * (1.04 - 0.08 * sub_f),
                    curvature=fan_w * 0.20,
                    qx=0,
                    qy=1,
                    mat_index=LEAVES,
                    lobe_center=lobe_c,
                    crown_center=crown_center,
                    crown_normal_blend=0.22,
                    wind_weight=0.42 + 0.35 * along,
                    tint_seed=rng.random(),
                    ao_base=(0.64 + 0.34 * t_frac) * (0.78 + 0.22 * along),
                    pivot_at_bottom=False,
                )

    # Dense conical crown spire at apex (z = 12.3..13.5m)
    apex = trunk_pts[-1]
    for k in range(7):
        az = (k / 7.0) * 2.0 * math.pi
        ca, sa = math.cos(az), math.sin(az)
        add_curved_foliage_card(
            buf,
            center=apex + Vector((ca * 0.20, sa * 0.20, -0.22)),
            normal_dir=Vector((ca * 0.82, sa * 0.82, 0.48)).normalized(),
            up_hint=Vector((ca * 0.22, sa * 0.22, 1.0)).normalized(),
            width=1.18,
            height=1.35,
            curvature=0.20,
            qx=0,
            qy=1,
            mat_index=LEAVES,
            lobe_center=apex - Vector((0.0, 0.0, 0.5)),
            crown_center=crown_center,
            crown_normal_blend=0.2,
            wind_weight=0.85,
            tint_seed=rng.random(),
            ao_base=0.98,
        )

    obj = buf.to_blender_object("TreeHighlandPine", ["PineBarkMat", "TreeLeavesMat"])
    export_object_glb(obj, TREES_DIR / "tree_highland_pine.glb")
    print(f"Exported tree_highland_pine.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")


# ---------------------------------------------------------------------------
# 2. Hand-Painted Bush & Shrub Builders (Lush Shrub, Wildrose Bush, Fern Thicket)
# ---------------------------------------------------------------------------


def build_bush_base(
    buf: GeometryBuffer,
    rng: random.Random,
    lobe_defs: list[tuple[Vector, Vector, int]],
    bark_mat: int,
    leaves_mat: int,
) -> None:
    """Build tangled woody basal stems + overlapping spherical-normal shrub foliage domes."""
    crown_c = Vector((0.0, 0.0, 0.65))
    for i, (l_center, l_rad, n_cards) in enumerate(lobe_defs):
        mid = Vector((l_center.x * 0.55, l_center.y * 0.55, l_center.z * 0.45))
        add_organic_branch_tube(
            buf,
            [Vector((0.0, 0.0, -0.10)), mid, l_center * 0.85],
            r_start=0.055,
            r_end=0.018,
            radial_segs=6,
            steps_per_seg=3,
            mat_index=bark_mat,
            wind_base=0.0,
            wind_tip=0.20,
            phase_seed=i * 0.21,
        )
        populate_canopy_cloud_lobe(
            buf,
            rng,
            lobe_center=l_center,
            radii=l_rad,
            crown_center=crown_c,
            num_cards=n_cards,
            card_size_range=(0.58, 0.84),
            qx=1,
            qy=1,
            mat_index=leaves_mat,
            wind_base=0.52,
            ao_lobe=0.86,
        )


def build_bushes() -> None:
    # --- 1. Lush Woodland Shrub ---
    clear_scene()
    rng = random.Random(4004)
    buf = GeometryBuffer()
    lobes_shrub = [
        (Vector((0.0, 0.0, 0.70)), Vector((0.70, 0.66, 0.55)), 22),
        (Vector((0.48, 0.24, 0.50)), Vector((0.54, 0.50, 0.42)), 16),
        (Vector((-0.46, 0.26, 0.48)), Vector((0.52, 0.52, 0.40)), 16),
        (Vector((0.06, -0.46, 0.46)), Vector((0.54, 0.50, 0.40)), 16),
    ]
    build_bush_base(buf, rng, lobes_shrub, bark_mat=0, leaves_mat=1)
    obj = buf.to_blender_object("BushLushShrub", ["OakBarkMat", "TreeLeavesMat"])
    export_object_glb(obj, BUSHES_DIR / "bush_lush_shrub.glb")
    print(f"Exported bush_lush_shrub.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")

    # --- 2. Flowering Wildrose Bush (Woody Stems + Bush Leaves + 30 Prominent 3D Cupped Blossoms!) ---
    clear_scene()
    rng = random.Random(5005)
    buf = GeometryBuffer()
    BARK, LEAVES, FLOWERS = 0, 1, 2
    lobes_rose = [
        (Vector((0.0, 0.0, 0.64)), Vector((0.62, 0.60, 0.50)), 18),
        (Vector((0.42, -0.22, 0.48)), Vector((0.48, 0.46, 0.40)), 14),
        (Vector((-0.40, -0.18, 0.46)), Vector((0.46, 0.48, 0.38)), 14),
        (Vector((0.04, 0.42, 0.45)), Vector((0.48, 0.45, 0.38)), 14),
    ]
    build_bush_base(buf, rng, lobes_rose, bark_mat=BARK, leaves_mat=LEAVES)

    # Scatter 30 prominent 3D cupped Wildrose Blossoms proud of the outer foliage dome!
    crown_c = Vector((0.0, 0.0, 0.50))
    golden_angle = math.pi * (3.0 - math.sqrt(5.0))
    for k in range(30):
        z_u = 0.08 + 0.88 * (k / 29.0)
        r_xy = math.sqrt(max(0.0, 1.0 - z_u * z_u))
        th = k * golden_angle + rng.uniform(-0.22, 0.22)
        dir_v = Vector((r_xy * math.cos(th), r_xy * math.sin(th), z_u)).normalized()

        best_pos = crown_c + Vector((dir_v.x * 1.04, dir_v.y * 1.02, dir_v.z * 0.78))
        for lc, lr, _ in lobes_rose:
            cand = lc + Vector((dir_v.x * (lr.x + 0.30), dir_v.y * (lr.y + 0.30), dir_v.z * (lr.z + 0.28)))
            if cand.z > 0.28 and (cand - crown_c).length > (best_pos - crown_c).length:
                best_pos = cand

        fsize = rng.uniform(0.28, 0.39)
        add_curved_foliage_card(
            buf,
            center=best_pos,
            normal_dir=(dir_v + Vector((0.0, 0.0, 0.28))).normalized(),
            up_hint=Vector((rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5), 1.0)).normalized(),
            width=fsize,
            height=fsize,
            curvature=-fsize * 0.24,
            qx=0,
            qy=0,  # Wildrose Blossom!
            mat_index=FLOWERS,
            lobe_center=crown_c,
            crown_center=crown_c,
            crown_normal_blend=0.5,
            wind_weight=0.68,
            tint_seed=rng.random(),
            ao_base=1.0,
        )

    obj = buf.to_blender_object("BushWildrose", ["OakBarkMat", "TreeLeavesMat", "FlowersFrondsMat"])
    export_object_glb(obj, BUSHES_DIR / "bush_wildrose.glb")
    print(f"Exported bush_wildrose.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")

    # --- 3. Multi-Crown Woodland Fern Thicket (3 Clustered Fern Crowns = 51 Arching 3D Fronds!) ---
    clear_scene()
    rng = random.Random(6006)
    buf = GeometryBuffer()
    FRONDS = 0

    crown_offsets = [
        (Vector((0.0, 0.0, 0.0)), 1.05, 0.0),
        (Vector((0.46, 0.26, -0.02)), 0.86, 0.7),
        (Vector((-0.42, 0.22, -0.02)), 0.82, 1.5),
    ]
    rosette_tiers = [
        (5, 0.44, 0.78, 0.40, -0.03),
        (6, 0.82, 0.96, 0.48, -0.04),
        (6, 1.14, 0.90, 0.45, -0.05),
    ]
    segs = 4
    for c_offset, c_scale, rot_off in crown_offsets:
        for tier_i, (cnt, lean, flen, fwid, bz) in enumerate(rosette_tiers):
            for i in range(cnt):
                az = rot_off + tier_i * 0.55 + (i / float(cnt)) * 2.0 * math.pi + rng.uniform(-0.18, 0.18)
                ca, sa = math.cos(az), math.sin(az)
                rad_dir = Vector((ca, sa, 0.0))
                side_dir = Vector((-sa, ca, 0.0))
                cur_len = flen * c_scale * rng.uniform(0.90, 1.12)
                cur_wid = fwid * c_scale * rng.uniform(0.92, 1.10)
                cur_lean = lean + rng.uniform(-0.09, 0.09)
                tint = rng.random()

                ring_ids: list[tuple[int, int, int]] = []
                ring_uvs: list[tuple[tuple[float, float], tuple[float, float], tuple[float, float]]] = []

                for s in range(segs + 1):
                    t = s / float(segs)
                    pitch = cur_lean * (0.34 + 0.94 * (t ** 1.25))
                    reach = cur_len * (t * math.sin(pitch) * 0.95 + 0.08 * t)
                    height_z = bz + cur_len * (t * math.cos(pitch * 0.76) - 0.16 * (t ** 2.4))

                    center_p = c_offset + rad_dir * reach + Vector((0.0, 0.0, height_z))
                    v_fold = 0.05 * c_scale * math.sin(t * math.pi)
                    p_left = center_p - side_dir * (cur_wid * 0.5) + Vector((0.0, 0.0, v_fold))
                    p_mid = center_p
                    p_right = center_p + side_dir * (cur_wid * 0.5) + Vector((0.0, 0.0, v_fold))

                    dome_n = (Vector((ca * 0.40, sa * 0.40, 0.92))).normalized()
                    n_left = (dome_n - side_dir * 0.18).normalized()
                    n_right = (dome_n + side_dir * 0.18).normalized()

                    wind_w = 0.65 * (t ** 1.5)
                    ao = 0.52 + 0.48 * min(1.0, t * 1.35)

                    id_l = buf.add_vert(p_left, n_left, (wind_w, tint, ao, 1.0))
                    id_m = buf.add_vert(p_mid, dome_n, (wind_w, tint, ao, 1.0))
                    id_r = buf.add_vert(p_right, n_right, (wind_w, tint, ao, 1.0))
                    ring_ids.append((id_l, id_m, id_r))

                    uv_l = atlas_uv(0, 1, 0.0, t, pad=0.02)
                    uv_m = atlas_uv(0, 1, 0.5, t, pad=0.02)
                    uv_r = atlas_uv(0, 1, 1.0, t, pad=0.02)
                    ring_uvs.append((uv_l, uv_m, uv_r))

                for s in range(segs):
                    l0, m0, r0 = ring_ids[s]
                    l1, m1, r1 = ring_ids[s + 1]
                    uv_l0, uv_m0, uv_r0 = ring_uvs[s]
                    uv_l1, uv_m1, uv_r1 = ring_uvs[s + 1]
                    buf.add_face((l0, m0, m1, l1), [uv_l0, uv_m0, uv_m1, uv_l1], FRONDS)
                    buf.add_face((m0, r0, r1, m1), [uv_m0, uv_r0, uv_r1, uv_m1], FRONDS)

    obj = buf.to_blender_object("BushFernThicket", ["FlowersFrondsMat"])
    export_object_glb(obj, BUSHES_DIR / "bush_fern_thicket.glb")
    print(f"Exported bush_fern_thicket.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")


# ---------------------------------------------------------------------------
# 3. 3D Sculpted Curved Grass Clumps & Wildflower Patches
# ---------------------------------------------------------------------------


def add_3d_grass_blade(
    buf: GeometryBuffer,
    base_pos: Vector,
    azimuth: float,
    height: float,
    base_width: float,
    arch_dist: float,
    twist_rad: float,
    segs: int,
    mat_index: int,
    tint_seed: float,
) -> Vector:
    """
    Sculpt an individual 3D curved, tapering polygon grass blade (segs quads + acute tip triangle)
    with upward-blended terrain-matching normals and root->tip wind & color weights.
    """
    ca, sa = math.cos(azimuth), math.sin(azimuth)
    fwd = Vector((ca, sa, 0.0))
    side0 = Vector((-sa, ca, 0.0))
    blade_norm = Vector((ca * 0.20, sa * 0.20, 0.96)).normalized()

    ring_pairs: list[tuple[int, int]] = []
    ring_t: list[float] = []

    for s in range(segs):
        t = s / float(segs)
        reach = arch_dist * (t ** 1.75)
        z_h = -0.03 + height * (t - 0.16 * (t ** 2.6))
        center = base_pos + fwd * reach + Vector((0.0, 0.0, z_h))

        tw = twist_rad * t
        side = (side0 * math.cos(tw) + fwd * math.sin(tw)).normalized()
        half_w = base_width * 0.5 * (1.0 - 0.70 * (t ** 1.3))

        vcol = (t ** 1.65, tint_seed, t, 1.0)
        id_l = buf.add_vert(center - side * half_w, blade_norm, vcol)
        id_r = buf.add_vert(center + side * half_w, blade_norm, vcol)
        ring_pairs.append((id_l, id_r))
        ring_t.append(t)

    tip_pos = base_pos + fwd * arch_dist + Vector((0.0, 0.0, -0.03 + height * 0.84))
    tip_id = buf.add_vert(tip_pos, blade_norm, (1.0, tint_seed, 1.0, 1.0))

    for s in range(segs - 1):
        l0, r0 = ring_pairs[s]
        l1, r1 = ring_pairs[s + 1]
        t0, t1 = ring_t[s], ring_t[s + 1]
        buf.add_face((l0, r0, r1, l1), [(0.1, t0), (0.9, t0), (0.9, t1), (0.1, t1)], mat_index)

    l_last, r_last = ring_pairs[-1]
    t_last = ring_t[-1]
    buf.add_face((l_last, r_last, tip_id), [(0.15, t_last), (0.85, t_last), (0.5, 0.99)], mat_index)
    return tip_pos


def build_grass_models() -> None:
    # --- 1. Lush Meadow Grass Tuft (20 fuller curved 3D blades) ---
    clear_scene()
    rng = random.Random(7007)
    buf = GeometryBuffer()
    for i in range(20):
        az = (i / 20.0) * 2.0 * math.pi + rng.uniform(-0.26, 0.26)
        r_off = rng.uniform(0.02, 0.34)
        base_p = Vector((math.cos(az) * r_off, math.sin(az) * r_off, 0.0))
        h = rng.uniform(0.38, 0.74)
        w = rng.uniform(0.062, 0.096)
        arch = h * rng.uniform(0.32, 0.58)
        add_3d_grass_blade(
            buf,
            base_pos=base_p,
            azimuth=az + rng.uniform(-0.35, 0.35),
            height=h,
            base_width=w,
            arch_dist=arch,
            twist_rad=rng.uniform(-0.45, 0.45),
            segs=4,
            mat_index=0,
            tint_seed=rng.random(),
        )
    obj = buf.to_blender_object("GrassTuftLush", ["GrassBladeMat"])
    export_object_glb(obj, GRASS_DIR / "grass_tuft_lush.glb")
    print(f"Exported grass_tuft_lush.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")

    # --- 2. Tall Windswept Fescue Grass Tuft (18 slender tall arching 3D blades) ---
    clear_scene()
    rng = random.Random(8008)
    buf = GeometryBuffer()
    for i in range(18):
        az = (i / 18.0) * 2.0 * math.pi + rng.uniform(-0.25, 0.25)
        r_off = rng.uniform(0.02, 0.32)
        base_p = Vector((math.cos(az) * r_off, math.sin(az) * r_off, 0.0))
        h = rng.uniform(0.66, 1.12)
        w = rng.uniform(0.052, 0.080)
        arch = h * rng.uniform(0.42, 0.68)
        add_3d_grass_blade(
            buf,
            base_pos=base_p,
            azimuth=az * 0.75 + 0.35 + rng.uniform(-0.3, 0.3),
            height=h,
            base_width=w,
            arch_dist=arch,
            twist_rad=rng.uniform(-0.55, 0.55),
            segs=4,
            mat_index=0,
            tint_seed=rng.random(),
        )
    obj = buf.to_blender_object("GrassTuftTall", ["GrassBladeMat"])
    export_object_glb(obj, GRASS_DIR / "grass_tuft_tall.glb")
    print(f"Exported grass_tuft_tall.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")

    # --- 3. Meadow Wildflower & Grass Patch (14 3D grass blades + 7 vibrant 3D cupped wildflowers!) ---
    clear_scene()
    rng = random.Random(9009)
    buf = GeometryBuffer()
    GRASS_MAT, FLOWER_MAT = 0, 1
    for i in range(14):
        az = (i / 14.0) * 2.0 * math.pi + rng.uniform(-0.25, 0.25)
        r_off = rng.uniform(0.03, 0.30)
        base_p = Vector((math.cos(az) * r_off, math.sin(az) * r_off, 0.0))
        h = rng.uniform(0.36, 0.66)
        add_3d_grass_blade(
            buf,
            base_pos=base_p,
            azimuth=az,
            height=h,
            base_width=rng.uniform(0.055, 0.084),
            arch_dist=h * rng.uniform(0.30, 0.52),
            twist_rad=rng.uniform(-0.4, 0.4),
            segs=3,
            mat_index=GRASS_MAT,
            tint_seed=rng.random(),
        )

    # 7 Meadow Flower Stems + 3D Cupped Blossoms (Sunlit Daisies, Sky-Blue Forget-Me-Nots, Coral Wildroses)
    flower_quads = [(1, 0), (1, 1), (0, 0), (1, 0), (1, 1), (1, 0), (0, 0)]
    for f_i, (fqx, fqy) in enumerate(flower_quads):
        az = (f_i / 7.0) * 2.0 * math.pi + rng.uniform(-0.22, 0.22)
        r_off = rng.uniform(0.05, 0.30)
        stem_base = Vector((math.cos(az) * r_off, math.sin(az) * r_off, 0.0))
        stem_h = rng.uniform(0.54, 0.84)
        tip = add_3d_grass_blade(
            buf,
            base_pos=stem_base,
            azimuth=az,
            height=stem_h,
            base_width=0.026,
            arch_dist=stem_h * 0.20,
            twist_rad=0.0,
            segs=3,
            mat_index=GRASS_MAT,
            tint_seed=0.45,
        )
        fsize = rng.uniform(0.24, 0.34)
        tilt_n = Vector((math.cos(az) * 0.28, math.sin(az) * 0.28, 0.96)).normalized()
        add_curved_foliage_card(
            buf,
            center=tip + Vector((0.0, 0.0, 0.02)),
            normal_dir=tilt_n,
            up_hint=Vector((-math.sin(az), math.cos(az), 0.2)).normalized(),
            width=fsize,
            height=fsize,
            curvature=-fsize * 0.22,
            qx=fqx,
            qy=fqy,
            mat_index=FLOWER_MAT,
            lobe_center=Vector((0.0, 0.0, 0.1)),
            crown_center=Vector((0.0, 0.0, 0.1)),
            crown_normal_blend=0.5,
            wind_weight=0.92,
            tint_seed=rng.random(),
            ao_base=1.0,
        )

    obj = buf.to_blender_object("GrassWildflowerPatch", ["GrassBladeMat", "FlowersFrondsMat"])
    export_object_glb(obj, GRASS_DIR / "grass_wildflower_patch.glb")
    print(f"Exported grass_wildflower_patch.glb ({len(buf.verts)} verts, {len(buf.faces)} faces)")


def main() -> None:
    build_ancient_oak()
    build_silver_birch()
    build_highland_pine()
    build_bushes()
    build_grass_models()


if __name__ == "__main__":
    main()
