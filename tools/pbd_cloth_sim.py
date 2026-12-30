#!/usr/bin/env python3
"""
Studio-grade XPBD/PBD secondary cloth, pleated skirt, hair, bunny-ear, and
equipment-strap simulator for Kasumizawa Miyu's 165-bone rig.

Key improvements over naive per-frame PBD:
- Continuous substep linear interpolation of pin roots, rest targets, and body colliders
  (eliminates impulse spikes on fast Sprint, Run, Jump_Land, Dodge_Roll, and Death frames)
- Structural rod, weft/ring (pleat-friendly max stretch), shear, and 2-hop bend constraints
- Segment-midpoint (t = 0.25, 0.5, 0.75) collision projection so cloth & hair chords never
  slice between sparse particles into thighs, torso, head, or calves
- Post-constraint pure collision projection so ring/sheet constraints never push cloth
  back inside a leg or spine
- Measured mesh-matched tapered thigh/calf/torso/head capsules with cloth thickness margin
- Multi-cycle loop warm-up + cosine periodic seam blend for pop-free looping clips
- Subtle living idle breeze so serene idle clips feel softly alive
"""

from __future__ import annotations

from dataclasses import dataclass, field
import math

import bpy
from mathutils import Matrix, Quaternion, Vector

SKIRT_RING_ORDER = [
    ("Skirt_A", "F"),
    ("Skirt_A", "L"),
    ("Skirt_B", "L"),
    ("Skirt_C", "L"),
    ("Skirt_D", "L"),
    ("Skirt_A", "B"),
    ("Skirt_D", "R"),
    ("Skirt_C", "R"),
    ("Skirt_B", "R"),
    ("Skirt_A", "R"),
]

# Body collider bone pairs sampled per frame and interpolated across substeps.
# (a_name, a_tail, b_name, b_tail, ra_skirt, rb_skirt, ra_hair, rb_hair)
COLLIDER_SPECS = [
    # 0: pelvis -> spine
    ("Hips", False, "Spine", False, 0.120, 0.112, 0.122, 0.118),
    # 1: spine -> upper chest
    ("Spine", False, "UpperChest", False, 0.112, 0.116, 0.122, 0.128),
    # 2: upper chest -> neck
    ("UpperChest", False, "Neck", False, 0.095, 0.072, 0.118, 0.082),
    # 3: hip-width buttocks lobe (derived dynamically)
    # 4: left thigh (tapered, generous margin so inner skirt mesh verts stay clear)
    ("UpperLeg_L", False, "LowerLeg_L", False, 0.124, 0.084, 0.114, 0.078),
    # 5: right thigh
    ("UpperLeg_R", False, "LowerLeg_R", False, 0.124, 0.084, 0.114, 0.078),
    # 6: left calf
    ("LowerLeg_L", False, "Foot_L", False, 0.074, 0.056, 0.076, 0.058),
    # 7: right calf
    ("LowerLeg_R", False, "Foot_R", False, 0.074, 0.056, 0.076, 0.058),
    # 8: left upper arm
    ("UpperArm_L", False, "LowerArm_L", False, 0.054, 0.048, 0.064, 0.056),
    # 9: right upper arm
    ("UpperArm_R", False, "LowerArm_R", False, 0.054, 0.048, 0.064, 0.056),
]


@dataclass
class CapsuleCollider:
    a: Vector
    b: Vector
    ra: float
    rb: float


@dataclass
class ChainSpec:
    name: str
    bones: list[str]
    parent_bone: str
    kind: str  # "skirt", "hair_bang", "hair_side", "hair_back", "hair_tuft", "equip", "beast"
    stiff_root: float
    stiff_tip: float
    damping: float
    gravity_scale: float
    radius: float


@dataclass
class DistanceConstraint:
    i: int
    j: int
    rest_len: float
    compliance: float  # XPBD inverse stiffness (0 = rigid rod)
    min_ratio: float = 1.0
    max_ratio: float = 1.0
    kind: str = "struct"  # "struct", "weft", "shear", "bend", "sheet"


@dataclass
class ClothSystem:
    chains: list[ChainSpec]
    parent_map: dict[str, str | None]
    dst_rest: dict[str, Matrix]
    pos: list[Vector] = field(default_factory=list)
    prev: list[Vector] = field(default_factory=list)
    inv_mass: list[float] = field(default_factory=list)
    stiff: list[float] = field(default_factory=list)
    damp: list[float] = field(default_factory=list)
    grav_s: list[float] = field(default_factory=list)
    radius: list[float] = field(default_factory=list)
    chain_pidx: list[list[int]] = field(default_factory=list)
    chain_local_pts: list[list[Vector]] = field(default_factory=list)
    constraints: list[DistanceConstraint] = field(default_factory=list)
    skirt_chain_indices: list[int] = field(default_factory=list)
    hair_back_indices: list[int] = field(default_factory=list)
    rest_targets: list[Vector] = field(default_factory=list)
    particle_kind: list[str] = field(default_factory=list)
    ignore_head: list[bool] = field(default_factory=list)
    collided: list[bool] = field(default_factory=list)


def _chain_bones(arm: bpy.types.Object, prefix: str, suffix: str, count: int) -> list[str]:
    names = []
    for k in range(1, count + 1):
        cand = f"{prefix}.{k:02d}_{suffix}" if suffix else f"{prefix}.{k:02d}"
        if cand in arm.data.bones:
            names.append(cand)
    return names


# Per-particle skirt profiles for k = 0 (pin on Hips) .. 5 (hem):
# Stick waist/upper hip (k=1,2) tightly to body while lower pleats (k=3..5) expand smoothly
# around legs and promptly drape back down under gravity (never ratcheting upward).
SKIRT_STIFF = (1.0, 0.95, 0.78, 0.42, 0.20, 0.12)
SKIRT_DAMP = (0.14, 0.14, 0.10, 0.08, 0.07, 0.06)
SKIRT_GRAV = (0.0, 0.20, 0.40, 0.85, 1.15, 1.30)
SKIRT_RADIUS = (0.004, 0.004, 0.005, 0.007, 0.008, 0.008)
SKIRT_FLARE_W = (0.0, 0.0, 0.0, 0.0, 0.40, 0.80)
SKIRT_WEFT_LIMITS = {
    1: (0.97, 1.08, 0.00004),
    2: (0.94, 1.24, 0.00006),
    3: (0.90, 1.55, 0.00018),
    4: (0.86, 1.85, 0.00030),
    5: (0.82, 2.05, 0.00038),
}


def discover_chains(arm: bpy.types.Object) -> list[ChainSpec]:
    chains: list[ChainSpec] = []

    for prefix, suf in SKIRT_RING_ORDER:
        bs = _chain_bones(arm, prefix, suf, 5)
        if bs:
            chains.append(
                ChainSpec(
                    name=f"{prefix}_{suf}",
                    bones=bs,
                    parent_bone=arm.data.bones[bs[0]].parent.name,
                    kind="skirt",
                    stiff_root=0.92,
                    stiff_tip=0.03,
                    damping=0.032,
                    gravity_scale=0.72,
                    radius=0.008,
                )
            )

    for prefix, suf, cnt in [("Hair_A", "L", 3), ("Hair_A", "M", 3), ("Hair_A", "R", 4)]:
        bs = _chain_bones(arm, prefix, suf, cnt)
        if bs:
            chains.append(
                ChainSpec(
                    name=f"{prefix}_{suf}",
                    bones=bs,
                    parent_bone=arm.data.bones[bs[0]].parent.name,
                    kind="hair_bang",
                    stiff_root=0.68,
                    stiff_tip=0.34,
                    damping=0.08,
                    gravity_scale=0.28,
                    radius=0.012,
                )
            )

    for suf in ("L", "R"):
        bs = _chain_bones(arm, "Hair_B", suf, 4)
        if bs:
            chains.append(
                ChainSpec(
                    name=f"Hair_B_{suf}",
                    bones=bs,
                    parent_bone=arm.data.bones[bs[0]].parent.name,
                    kind="hair_side",
                    stiff_root=0.48,
                    stiff_tip=0.16,
                    damping=0.07,
                    gravity_scale=0.50,
                    radius=0.014,
                )
            )

    # Slight per-strand variation across L/M/R back hair so curtains layer organically.
    for suf, g_mul, d_add in (("L", 0.90, 0.008), ("M", 1.00, 0.0), ("R", 1.12, -0.006)):
        bs = _chain_bones(arm, "Hair_C", suf, 8)
        if bs:
            chains.append(
                ChainSpec(
                    name=f"Hair_C_{suf}",
                    bones=bs,
                    parent_bone=arm.data.bones[bs[0]].parent.name,
                    kind="hair_back",
                    stiff_root=0.34,
                    stiff_tip=0.04,
                    damping=0.055 + d_add,
                    gravity_scale=0.82 * g_mul,
                    radius=0.022,
                )
            )

    bs_d = [n for n in ("Hair_D_01", "Hair_D_02") if n in arm.data.bones]
    if bs_d:
        chains.append(
            ChainSpec(
                name="Hair_D",
                bones=bs_d,
                parent_bone=arm.data.bones[bs_d[0]].parent.name,
                kind="hair_tuft",
                stiff_root=0.58,
                stiff_tip=0.26,
                damping=0.09,
                gravity_scale=0.22,
                radius=0.010,
            )
        )

    for bs_cand, label in [
        (["Equip_01", "Equip_02", "Equip_03"], "Equip_0"),
        (["Equip_C", "Equip_C.01", "Equip_C.02"], "Equip_C"),
        (["Equip_B", "Equip_B.01", "Equip_B.02", "Equip_B.03", "Equip_B.04"], "Equip_B"),
    ]:
        bs = [n for n in bs_cand if n in arm.data.bones]
        if len(bs) >= 2:
            chains.append(
                ChainSpec(
                    name=label,
                    bones=bs,
                    parent_bone=arm.data.bones[bs[0]].parent.name,
                    kind="equip",
                    stiff_root=0.54,
                    stiff_tip=0.20,
                    damping=0.075,
                    gravity_scale=0.52,
                    radius=0.014,
                )
            )

    for bname in ("Beast_L", "Beast_R"):
        if bname in arm.data.bones:
            chains.append(
                ChainSpec(
                    name=bname,
                    bones=[bname],
                    parent_bone=arm.data.bones[bname].parent.name,
                    kind="beast",
                    stiff_root=0.72,
                    stiff_tip=0.48,
                    damping=0.09,
                    gravity_scale=0.16,
                    radius=0.010,
                )
            )

    return chains


def build_cloth_system(
    arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    parent_map: dict[str, str | None],
) -> ClothSystem:
    chains = discover_chains(arm)
    sys = ClothSystem(chains=chains, parent_map=parent_map, dst_rest=dst_rest)

    for c_idx, spec in enumerate(chains):
        p_rest_inv = dst_rest[spec.parent_bone].inverted()
        pts_arm: list[Vector] = []
        for i, bn in enumerate(spec.bones):
            b = arm.data.bones[bn]
            pts_arm.append(b.head_local.copy())
            if i == len(spec.bones) - 1:
                pts_arm.append(b.tail_local.copy())

        p_indices: list[int] = []
        local_pts: list[Vector] = []
        n_pts = len(pts_arm)

        for k, pt in enumerate(pts_arm):
            pid = len(sys.pos)
            t = 0.0 if n_pts <= 1 else k / (n_pts - 1)
            sys.pos.append(pt.copy())
            sys.prev.append(pt.copy())
            sys.rest_targets.append(pt.copy())
            sys.inv_mass.append(0.0 if k == 0 else (1.0 - 0.15 * t))
            if spec.kind == "skirt" and k < len(SKIRT_STIFF):
                sys.stiff.append(SKIRT_STIFF[k])
                sys.damp.append(SKIRT_DAMP[k])
                sys.grav_s.append(SKIRT_GRAV[k])
                sys.radius.append(SKIRT_RADIUS[k])
            else:
                sys.stiff.append(spec.stiff_root + (spec.stiff_tip - spec.stiff_root) * t)
                sys.damp.append(spec.damping)
                sys.grav_s.append(spec.gravity_scale)
                sys.radius.append(spec.radius)
            sys.particle_kind.append(spec.kind)
            sys.ignore_head.append(spec.kind in ("hair_bang", "hair_tuft", "beast") and k <= 1)
            sys.collided.append(False)
            p_indices.append(pid)
            local_pts.append(p_rest_inv @ pt)

            # Hard structural bone-length rod constraint.
            if k > 0:
                seg_len = max(1e-4, (pts_arm[k] - pts_arm[k - 1]).length)
                sys.constraints.append(
                    DistanceConstraint(pid - 1, pid, seg_len, compliance=0.0, kind="struct")
                )
            # 2-hop bend constraint keeps upper skirt crisp while hem pleats bend freely.
            if k >= 2:
                bend_len = max(1e-4, (pts_arm[k] - pts_arm[k - 2]).length)
                comp = (0.0005 if k <= 2 else 0.006) if spec.kind == "skirt" else 0.004
                max_b = 1.25 if (spec.kind == "skirt" and k >= 3) else 1.08
                min_b = 0.80 if (spec.kind == "skirt" and k >= 3) else 0.86
                sys.constraints.append(
                    DistanceConstraint(
                        pid - 2,
                        pid,
                        bend_len,
                        compliance=comp,
                        min_ratio=min_b,
                        max_ratio=max_b,
                        kind="bend",
                    )
                )

        sys.chain_pidx.append(p_indices)
        sys.chain_local_pts.append(local_pts)
        if spec.kind == "skirt":
            sys.skirt_chain_indices.append(c_idx)
        elif spec.kind == "hair_back":
            sys.hair_back_indices.append(c_idx)

    # Tiered pleated skirt weft/shear: snug circular waist (k=1,2), freely expanding hem (k=4,5).
    sc = sys.skirt_chain_indices
    n_sc = len(sc)
    if n_sc >= 3:
        for i in range(n_sc):
            ci = sys.chain_pidx[sc[i]]
            cj = sys.chain_pidx[sc[(i + 1) % n_sc]]
            tiers = min(len(ci), len(cj))
            for k in range(1, tiers):
                min_r, max_r, comp_w = SKIRT_WEFT_LIMITS.get(k, (0.84, 2.25, 0.00035))
                rest_d = (sys.pos[cj[k]] - sys.pos[ci[k]]).length
                sys.constraints.append(
                    DistanceConstraint(
                        ci[k],
                        cj[k],
                        rest_d,
                        compliance=comp_w,
                        min_ratio=min_r,
                        max_ratio=max_r,
                        kind="weft",
                    )
                )
                if k + 1 < tiers:
                    d1 = (sys.pos[cj[k + 1]] - sys.pos[ci[k]]).length
                    d2 = (sys.pos[cj[k]] - sys.pos[ci[k + 1]]).length
                    s_min, s_max, s_comp = SKIRT_WEFT_LIMITS.get(k + 1, (0.84, 2.25, 0.0005))
                    sys.constraints.append(
                        DistanceConstraint(
                            ci[k],
                            cj[k + 1],
                            d1,
                            compliance=s_comp * 1.8,
                            min_ratio=s_min,
                            max_ratio=s_max,
                            kind="shear",
                        )
                    )
                    sys.constraints.append(
                        DistanceConstraint(
                            ci[k + 1],
                            cj[k],
                            d2,
                            compliance=s_comp * 1.8,
                            min_ratio=s_min,
                            max_ratio=s_max,
                            kind="shear",
                        )
                    )

    # Long back-hair sheet coupling (soft compliance so strands move cohesively with gentle lag).
    hb = sys.hair_back_indices
    if len(hb) == 3:
        for pair in ((0, 1), (1, 2)):
            ca = sys.chain_pidx[hb[pair[0]]]
            cb = sys.chain_pidx[hb[pair[1]]]
            # Long back-hair sheet coupling: soft compliance + per-strand variety so hair separates
            # gracefully instead of moving like a rigid slab.
            for k in range(1, min(len(ca), len(cb))):
                rest_d = (sys.pos[cb[k]] - sys.pos[ca[k]]).length
                sys.constraints.append(
                    DistanceConstraint(
                        ca[k],
                        cb[k],
                        rest_d,
                        compliance=0.015,
                        min_ratio=0.78,
                        max_ratio=1.55,
                        kind="sheet",
                    )
                )

    return sys


def _snapshot_targets_and_colliders(
    sys: ClothSystem, arm: bpy.types.Object
) -> tuple[list[Vector], list[tuple[Vector, Vector]], tuple[Vector, float]]:
    targets = [Vector() for _ in sys.pos]
    for c_idx, spec in enumerate(sys.chains):
        pm = arm.pose.bones[spec.parent_bone].matrix
        p_ids = sys.chain_pidx[c_idx]
        l_pts = sys.chain_local_pts[c_idx]
        for k, pid in enumerate(p_ids):
            targets[pid] = pm @ l_pts[k]

    def pt(name: str, tail: bool = False) -> Vector:
        pb = arm.pose.bones[name]
        return (pb.tail if tail else pb.head).copy()

    hips = pt("Hips")
    u_l = pt("UpperLeg_L")
    u_r = pt("UpperLeg_R")
    segs: list[tuple[Vector, Vector]] = [
        (hips, pt("Spine")),
        (pt("Spine"), pt("UpperChest")),
        (pt("UpperChest"), pt("Neck")),
        # Hip-width pelvis/buttocks lobe.
        (hips + (u_l - hips) * 0.48, hips + (u_r - hips) * 0.48),
        (u_l, pt("LowerLeg_L")),
        (u_r, pt("LowerLeg_R")),
        (pt("LowerLeg_L"), pt("Foot_L")),
        (pt("LowerLeg_R"), pt("Foot_R")),
        (pt("UpperArm_L"), pt("LowerArm_L")),
        (pt("UpperArm_R"), pt("LowerArm_R")),
    ]
    head = pt("Head")
    head_dir = (pt("Head", True) - head).normalized()
    head_center = head + head_dir * 0.052
    return targets, segs, (head_center, 0.104)


def _push_out_point(
    p: Vector,
    pr: float,
    a: Vector,
    b: Vector,
    ra: float,
    rb: float,
    up_bias: Vector | None = None,
) -> bool:
    ab = b - a
    ab_l2 = ab.length_squared
    if ab_l2 < 1e-8:
        t = 0.0
        closest = a
    else:
        t = max(0.0, min(1.0, (p - a).dot(ab) / ab_l2))
        closest = a + ab * t
    r = ra + (rb - ra) * t + pr
    diff = p - closest
    d2 = diff.length_squared
    if d2 < r * r:
        if up_bias is not None:
            # Wrap front/side skirt particles over the TOP of a raised thigh instead of trapping
            # them underneath between the legs.
            if d2 < 1e-10:
                dir_v = up_bias.copy()
            else:
                dir_v = diff / math.sqrt(d2)
                if dir_v.dot(up_bias) < 0.25:
                    dir_v = (dir_v + up_bias * 0.95).normalized()
            p.x = closest.x + dir_v.x * r
            p.y = closest.y + dir_v.y * r
            p.z = closest.z + dir_v.z * r
        else:
            if d2 < 1e-10:
                p.z += r
            else:
                d = math.sqrt(d2)
                p += diff * ((r - d) / d)
        return True
    return False


RADII_MAP = (
    # (ra_skirt, rb_skirt, ra_hair, rb_hair)
    # Sized from measured bone-to-skirt clearance (Skirt_A_F.02=0.090, Skirt_B_L.03=0.080)
    # so the upper skirt hugs the body tightly at rest instead of being puffed outward.
    (0.074, 0.074, 0.118, 0.115),  # 0 pelvis->spine
    (0.088, 0.094, 0.118, 0.124),  # 1 spine->u_chest
    (0.085, 0.068, 0.112, 0.080),  # 2 u_chest->neck
    (0.074, 0.074, 0.102, 0.102),  # 3 hip lobe
    (0.078, 0.064, 0.102, 0.074),  # 4 thigh_L (hugs rest skirt; adaptive lift expands during stride)
    (0.078, 0.064, 0.102, 0.074),  # 5 thigh_R
    (0.062, 0.048, 0.070, 0.054),  # 6 calf_L
    (0.062, 0.048, 0.070, 0.054),  # 7 calf_R
    (0.052, 0.044, 0.060, 0.052),  # 8 arm_L
    (0.052, 0.044, 0.060, 0.052),  # 9 arm_R
)

SKIRT_CHECK_CAPS = (0, 3, 4, 5, 6, 7)
ALL_CAPS = (0, 1, 2, 3, 4, 5, 6, 7, 8, 9)
MID_SAMPLES_FULL = (0.25, 0.5, 0.75)
MID_SAMPLES_FAST = (0.5,)


def _push_out_segment(
    pa: Vector,
    pb: Vector,
    inv_a: float,
    inv_b: float,
    pr: float,
    ca: Vector,
    cb: Vector,
    ra: float,
    rb: float,
    samples: tuple[float, ...] = MID_SAMPLES_FAST,
) -> bool:
    """Push segment interior sample points out so bone chords cannot slice through limbs/torso."""
    hit = False
    for u in samples:
        mid = pa * (1.0 - u) + pb * u
        before = mid.copy()
        if _push_out_point(mid, pr, ca, cb, ra, rb):
            corr = mid - before
            wa = inv_a * (1.0 - u)
            wb = inv_b * u
            denom = wa * (1.0 - u) + wb * u
            if denom > 1e-8:
                scale = 1.0 / denom
                pa += corr * (wa * scale)
                pb += corr * (wb * scale)
            hit = True
    return hit


FRONT_SIDE_SKIRT_NAMES = frozenset(
    ("Skirt_A_F", "Skirt_A_L", "Skirt_A_R", "Skirt_B_L", "Skirt_B_R")
)


def _compute_thigh_wrap_state(
    segs: list[tuple[Vector, Vector]],
) -> tuple[Vector, Vector, dict[int, float], dict[int, bool]]:
    """Compute hips origin, upward wrap axis, and adaptive thigh lift boost per leg."""
    hips_p, spine_p = segs[0]
    torso_up = spine_p - hips_p
    if torso_up.length_squared > 1e-8:
        torso_up.normalize()
    else:
        torso_up = Vector((0.0, 0.0, 1.0))

    thigh_boosts: dict[int, float] = {}
    thigh_is_raised: dict[int, bool] = {}
    for ci in (4, 5):
        ca, cb = segs[ci]
        td = cb - ca
        tl = td.length
        if tl > 1e-5:
            horiz = math.sqrt(td.x * td.x + td.y * td.y) / tl
            thigh_boosts[ci] = max(0.0, horiz - 0.45) * 0.040
            thigh_is_raised[ci] = horiz > 0.68
        else:
            thigh_boosts[ci] = 0.0
            thigh_is_raised[ci] = False

    # Keep wrap bias mostly forward/outward so pleats drape OVER thighs instead of flipping straight up.
    up_wrap_vec = (torso_up * 0.35 + Vector((0.0, 0.0, 0.15))).normalized()
    return hips_p, up_wrap_vec, thigh_boosts, thigh_is_raised


def _skirt_thigh_bias(
    spec_name: str,
    ca: Vector,
    cb: Vector,
    hips_p: Vector,
    up_wrap_vec: Vector,
) -> Vector:
    """Bias front/side pleats forward/outward around a high-lifted thigh without flipping upward."""
    thigh_mid = (ca + cb) * 0.5
    side_x = -0.35 if spec_name.endswith("_R") else (0.35 if spec_name.endswith("_L") else 0.0)
    fwd_dir = thigh_mid - hips_p
    fwd_dir.z = 0.0
    if fwd_dir.length_squared > 1e-6:
        fwd_dir.normalize()
    return (fwd_dir * 0.85 + Vector((side_x, 0.0, 0.0)) + up_wrap_vec * 0.25).normalized()


def _project_collisions(
    sys: ClothSystem,
    segs: list[tuple[Vector, Vector]],
    head_sphere: tuple[Vector, float],
    floor_margin: float = 0.055,
    full_segments: bool = False,
) -> None:
    hc, hr = head_sphere
    hips_p, up_wrap_vec, thigh_boosts, thigh_is_raised = _compute_thigh_wrap_state(segs)

    for i in range(len(sys.pos)):
        sys.collided[i] = False

    # 1. Particle collisions (skirt F/A/B chains wrap OVER raised thighs via up_wrap_vec).
    for c_idx, spec in enumerate(sys.chains):
        is_skirt = spec.kind == "skirt"
        is_short_head = spec.kind in ("hair_bang", "hair_tuft", "beast")
        is_front_side_skirt = is_skirt and spec.name in FRONT_SIDE_SKIRT_NAMES
        p_ids = sys.chain_pidx[c_idx]
        for k in range(1, len(p_ids)):
            i = p_ids[k]
            p = sys.pos[i]
            pr = sys.radius[i]

            fz = floor_margin + pr
            if p.z < fz:
                p.z = fz
                sys.collided[i] = True

            for ci, (ca, cb) in enumerate(segs):
                if is_skirt and ci in (2, 8, 9):
                    continue
                if is_short_head and ci in (0, 3, 4, 5, 6, 7):
                    continue
                ra_s, rb_s, ra_h, rb_h = RADII_MAP[ci]
                ra, rb = (ra_s, rb_s) if is_skirt else (ra_h, rb_h)
                bias = None
                if is_skirt and ci in (4, 5):
                    boost = thigh_boosts[ci]
                    ra += boost
                    rb += boost * 0.78
                    if is_front_side_skirt and thigh_is_raised[ci]:
                        bias = _skirt_thigh_bias(spec.name, ca, cb, hips_p, up_wrap_vec)
                if _push_out_point(p, pr, ca, cb, ra, rb, bias):
                    sys.collided[i] = True

            if not sys.ignore_head[i] and not is_skirt:
                if _push_out_point(p, pr, hc, hc, hr, hr):
                    sys.collided[i] = True

    # 2. Segment-interior chord collisions for skirt & long hair.
    samples = MID_SAMPLES_FULL if full_segments else MID_SAMPLES_FAST
    for c_idx, spec in enumerate(sys.chains):
        if spec.kind not in ("skirt", "hair_back", "hair_side"):
            continue
        p_ids = sys.chain_pidx[c_idx]
        is_skirt = spec.kind == "skirt"
        check_caps = SKIRT_CHECK_CAPS if is_skirt else ALL_CAPS
        for k in range(len(p_ids) - 1):
            ia, ib = p_ids[k], p_ids[k + 1]
            pa, pb = sys.pos[ia], sys.pos[ib]
            pr = max(sys.radius[ia], sys.radius[ib])
            for ci in check_caps:
                ca, cb = segs[ci]
                ra_s, rb_s, ra_h, rb_h = RADII_MAP[ci]
                ra, rb = (ra_s, rb_s) if is_skirt else (ra_h, rb_h)
                if is_skirt and ci in (4, 5):
                    boost = thigh_boosts[ci]
                    ra += boost
                    rb += boost * 0.78
                if _push_out_segment(
                    pa, pb, sys.inv_mass[ia], sys.inv_mass[ib], pr, ca, cb, ra, rb, samples
                ):
                    sys.collided[ia] = True
                    sys.collided[ib] = True


def _solve_xpbd_constraint(
    sys: ClothSystem, c: DistanceConstraint, lambdas: list[float], idx: int, inv_dt2: float
) -> None:
    wi = sys.inv_mass[c.i]
    wj = sys.inv_mass[c.j]
    w_sum = wi + wj
    if w_sum <= 0.0:
        return
    pi = sys.pos[c.i]
    pj = sys.pos[c.j]
    delta = pj - pi
    dist = delta.length
    if dist < 1e-7:
        return
    lo = c.rest_len * c.min_ratio
    hi = c.rest_len * c.max_ratio
    if lo <= dist <= hi:
        return
    target = lo if dist < lo else hi
    err = dist - target
    alpha = c.compliance * inv_dt2
    d_lambda = (-err - alpha * lambdas[idx]) / (w_sum + alpha)
    lambdas[idx] += d_lambda
    corr = (delta / dist) * d_lambda
    if wi > 0.0:
        pi -= corr * wi
    if wj > 0.0:
        pj += corr * wj


def _enforce_exact_chain_lengths(sys: ClothSystem) -> None:
    """Follow-the-leader rod projection guarantees 0% bone stretch so baking matches solved points."""
    for c_idx in range(len(sys.chains)):
        p_ids = sys.chain_pidx[c_idx]
        l_pts = sys.chain_local_pts[c_idx]
        for k in range(1, len(p_ids)):
            a = sys.pos[p_ids[k - 1]]
            b = sys.pos[p_ids[k]]
            rest_len = (l_pts[k] - l_pts[k - 1]).length
            d = b - a
            dl = d.length
            if dl > 1e-7:
                b.x = a.x + d.x * (rest_len / dl)
                b.y = a.y + d.y * (rest_len / dl)
                b.z = a.z + d.z * (rest_len / dl)


def _smooth_skirt_ring(sys: ClothSystem, blend: float = 0.22) -> None:
    """Smooth radial elevation across adjacent skirt chains to prevent sharp angular creases."""
    sc = sys.skirt_chain_indices
    n = len(sc)
    if n < 3:
        return
    # Record target blend positions so updates are symmetric.
    updates: list[tuple[int, Vector]] = []
    for i in range(n):
        ci = sys.chain_pidx[sc[i]]
        c_prev = sys.chain_pidx[sc[(i - 1) % n]]
        c_next = sys.chain_pidx[sc[(i + 1) % n]]
        tiers = min(len(ci), len(c_prev), len(c_next))
        for k in range(3, tiers):
            p = sys.pos[ci[k]]
            avg_z = 0.5 * (sys.pos[c_prev[k]].z + sys.pos[c_next[k]].z)
            # Symmetric smoothing avoids the one-way upward ratchet that lifted the skirt while running.
            np = p.copy()
            np.z = p.z + (avg_z - p.z) * blend
            updates.append((ci[k], np))
    for pid, np in updates:
        sys.pos[pid] = np


def _step_xpbd(
    sys: ClothSystem,
    targets: list[Vector],
    segs: list[tuple[Vector, Vector]],
    head_sphere: tuple[Vector, float],
    dt: float,
    time_s: float,
    breeze_amp: float,
    iters: int = 4,
    stiff_scale: float = 1.0,
    gravity_mult: float = 1.0,
) -> None:
    dt2 = dt * dt
    inv_dt2 = 1.0 / max(1e-10, dt2)
    n_p = len(sys.pos)

    hips_cur, _spine_cur = segs[0]
    if sys.skirt_chain_indices:
        pin_id = sys.chain_pidx[sys.skirt_chain_indices[0]][0]
        hips_vel = (targets[pin_id] - sys.rest_targets[pin_id]) / max(1e-4, dt)
    else:
        hips_vel = Vector((0.0, 0.0, 0.0))
    hips_speed = math.sqrt(hips_vel.x * hips_vel.x + hips_vel.y * hips_vel.y)
    drop_speed = max(0.0, -hips_vel.z)

    for i in range(n_p):
        sys.rest_targets[i] = targets[i]
        if sys.inv_mass[i] <= 0.0:
            sys.pos[i] = targets[i].copy()
            sys.prev[i] = targets[i].copy()

    # Build per-particle skirt tier lookup once via chain lists.
    skirt_tier = {}
    for ci in sys.skirt_chain_indices:
        for k, pid in enumerate(sys.chain_pidx[ci]):
            skirt_tier[pid] = k

    wind_x = math.sin(time_s * 1.45) * breeze_amp
    wind_y = math.cos(time_s * 0.92) * breeze_amp * 0.65
    for i in range(n_p):
        if sys.inv_mass[i] <= 0.0:
            continue
        p = sys.pos[i]
        drag = 1.0 - sys.damp[i]
        vel = (p - sys.prev[i]) * drag
        sys.prev[i] = p.copy()
        p += vel
        p.z += -9.81 * sys.grav_s[i] * gravity_mult * dt2
        if breeze_amp > 0.0 and sys.particle_kind[i] in ("skirt", "hair_back", "hair_side", "hair_tuft"):
            phase = p.x * 4.5 + p.z * 2.2
            p.x += (wind_x + math.sin(time_s * 2.1 + phase) * breeze_amp * 0.4) * dt2
            p.y += (wind_y + math.cos(time_s * 1.7 + phase) * breeze_amp * 0.3) * dt2

        tier = skirt_tier.get(i)
        if tier is not None:
            # Gentle bounded motion flare driven only by hips/drop motion (no pv_xy feedback loop).
            flare_w = SKIRT_FLARE_W[min(tier, len(SKIRT_FLARE_W) - 1)]
            if flare_w > 0.0:
                flare_mag = min(0.75, hips_speed * 0.35 + drop_speed * 0.85) * flare_w
                if flare_mag > 0.04:
                    out = Vector((p.x - hips_cur.x, p.y - hips_cur.y, 0.0))
                    if out.length_squared > 1e-6:
                        out.normalize()
                        p += out * (flare_mag * dt2)
            # Upper skirt sticks tightly to hips; lower hem expands around thighs and drapes back down.
            if tier <= 2:
                k = sys.stiff[i] * max(stiff_scale, 0.50) * (0.20 if sys.collided[i] else 0.45)
            else:
                k = sys.stiff[i] * stiff_scale * (0.10 if sys.collided[i] else 0.28)
        else:
            k = sys.stiff[i] * stiff_scale * (0.06 if sys.collided[i] else 0.24)
        p += (targets[i] - p) * k

    lambdas = [0.0] * len(sys.constraints)
    for _ in range(iters):
        for ci, c in enumerate(sys.constraints):
            _solve_xpbd_constraint(sys, c, lambdas, ci, inv_dt2)
        _enforce_exact_chain_lengths(sys)
        _project_collisions(sys, segs, head_sphere, full_segments=False)

    # Light symmetric smoothing on lower pleats (no upward ratchet).
    _smooth_skirt_ring(sys, blend=0.08)
    for _ in range(2):
        _project_collisions(sys, segs, head_sphere, full_segments=True)
        _enforce_exact_chain_lengths(sys)
    _project_collisions(sys, segs, head_sphere, full_segments=True)
    # One final outward-preserving length fix per bone using the shared thigh boost + wrap bias.
    hips_p, up_wrap_vec, thigh_boosts, thigh_is_raised = _compute_thigh_wrap_state(segs)
    for c_idx, spec in enumerate(sys.chains):
        p_ids = sys.chain_pidx[c_idx]
        l_pts = sys.chain_local_pts[c_idx]
        is_front_side_skirt = spec.kind == "skirt" and spec.name in FRONT_SIDE_SKIRT_NAMES
        for k in range(1, len(p_ids)):
            ia, ib = p_ids[k - 1], p_ids[k]
            a, b = sys.pos[ia], sys.pos[ib]
            rest_len = (l_pts[k] - l_pts[k - 1]).length
            d = b - a
            dl = d.length
            if dl > 1e-7:
                b.x = a.x + d.x * (rest_len / dl)
                b.y = a.y + d.y * (rest_len / dl)
                b.z = a.z + d.z * (rest_len / dl)
                if spec.kind == "skirt":
                    for ci in (4, 5):
                        ca, cb = segs[ci]
                        ra, rb, _, _ = RADII_MAP[ci]
                        boost = thigh_boosts[ci]
                        ra += boost
                        rb += boost * 0.78
                        bias = (
                            _skirt_thigh_bias(spec.name, ca, cb, hips_p, up_wrap_vec)
                            if (is_front_side_skirt and thigh_is_raised[ci])
                            else None
                        )
                        _push_out_point(b, sys.radius[ib], ca, cb, ra, rb, bias)
                    d2 = b - a
                    dl2 = d2.length
                    if dl2 > 1e-7:
                        b.x = a.x + d2.x * (rest_len / dl2)
                        b.y = a.y + d2.y * (rest_len / dl2)
                        b.z = a.z + d2.z * (rest_len / dl2)


def _bake_chain_quats(
    sys: ClothSystem,
    arm: bpy.types.Object,
    pos_frame: list[Vector],
    prev_quats: dict[str, Quaternion],
    frame: int,
) -> None:
    for c_idx, spec in enumerate(sys.chains):
        p_ids = sys.chain_pidx[c_idx]
        cur_parent_mat = arm.pose.bones[spec.parent_bone].matrix.copy()
        cur_parent_name = spec.parent_bone

        for k, bname in enumerate(spec.bones):
            d_rest = sys.dst_rest[bname]
            p_rest_inv = sys.dst_rest[cur_parent_name].inverted()
            ref_mat = cur_parent_mat @ (p_rest_inv @ d_rest)

            desired = pos_frame[p_ids[k + 1]] - pos_frame[p_ids[k]]
            if desired.length_squared < 1e-10:
                q_local = Quaternion((1.0, 0.0, 0.0, 0.0))
                bone_mat = ref_mat
            else:
                desired_dir = desired.normalized()
                ref_rot = ref_mat.to_3x3()
                ref_dir = ref_rot.col[1].normalized()
                swing_arm = ref_dir.rotation_difference(desired_dir)
                target_rot = swing_arm.to_matrix() @ ref_rot
                q_local = (ref_rot.inverted() @ target_rot).to_quaternion().normalized()
                bone_mat = Matrix.Translation(ref_mat.translation) @ target_rot.to_4x4()

            prev_q = prev_quats.get(bname)
            if prev_q is not None and prev_q.dot(q_local) < 0.0:
                q_local = -q_local
            prev_quats[bname] = q_local

            pb = arm.pose.bones[bname]
            pb.rotation_mode = "QUATERNION"
            pb.rotation_quaternion = q_local
            pb.keyframe_insert("rotation_quaternion", frame=frame)

            cur_parent_mat = bone_mat
            cur_parent_name = bname


def _lerp_vec(a: Vector, b: Vector, u: float) -> Vector:
    return a + (b - a) * u


def simulate_and_bake_clip_cloth(
    dst_arm: bpy.types.Object,
    sys: ClothSystem,
    n_frames: int,
    fps: int,
    is_loop: bool,
    substeps: int = 4,
    breeze_amp: float = 0.0,
    stiff_scale: float = 1.0,
    gravity_mult: float = 1.0,
) -> None:
    """Pre-sample body animation, run XPBD with substep interpolation, blend loop seams, bake."""
    scene = bpy.context.scene
    depsgraph = bpy.context.evaluated_depsgraph_get()
    dt = 1.0 / (fps * substeps)

    # Pre-sample targets and colliders across all frames once (much faster than re-evaluating depsgraph).
    frame_targets: list[list[Vector]] = []
    frame_segs: list[list[tuple[Vector, Vector]]] = []
    frame_heads: list[tuple[Vector, float]] = []
    for f in range(n_frames):
        scene.frame_set(f)
        depsgraph.update()
        t, s, h = _snapshot_targets_and_colliders(sys, dst_arm)
        frame_targets.append(t)
        frame_segs.append(s)
        frame_heads.append(h)

    # Initialize particles on frame 0 and pre-wrap skirt chains above any raised thigh immediately.
    for i in range(len(sys.pos)):
        sys.pos[i] = frame_targets[0][i].copy()
        sys.prev[i] = frame_targets[0][i].copy()
        sys.collided[i] = False
    for _ in range(4):
        _project_collisions(sys, frame_segs[0], frame_heads[0], full_segments=True)
        _enforce_exact_chain_lengths(sys)
    for i in range(len(sys.pos)):
        sys.prev[i] = sys.pos[i].copy()

    def run_frame(prev_f: int, cur_f: int, sim_time_base: float) -> None:
        t0, t1 = frame_targets[prev_f], frame_targets[cur_f]
        s0, s1 = frame_segs[prev_f], frame_segs[cur_f]
        h0, h1 = frame_heads[prev_f], frame_heads[cur_f]
        for s in range(substeps):
            u = (s + 1) / substeps
            ti = [_lerp_vec(t0[i], t1[i], u) for i in range(len(t0))]
            si = [
                (_lerp_vec(s0[ci][0], s1[ci][0], u), _lerp_vec(s0[ci][1], s1[ci][1], u))
                for ci in range(len(s0))
            ]
            hi = (_lerp_vec(h0[0], h1[0], u), h0[1])
            _step_xpbd(
                sys, ti, si, hi, dt, sim_time_base + s * dt, breeze_amp,
                iters=3, stiff_scale=stiff_scale, gravity_mult=gravity_mult,
            )

    # Warm-up passes eliminate startup snap and converge loops to steady-state periodic motion.
    if is_loop:
        for wp in range(2):
            for f in range(n_frames):
                pf = (f - 1) % n_frames
                run_frame(pf, f, (wp * n_frames + f) / fps)
    else:
        for s in range(16):
            _step_xpbd(
                sys,
                frame_targets[0],
                frame_segs[0],
                frame_heads[0],
                dt,
                s * dt,
                breeze_amp,
                iters=3,
                stiff_scale=stiff_scale,
                gravity_mult=gravity_mult,
            )

    # Record final solved particle trajectories.
    recorded: list[list[Vector]] = []
    time_offset = (2 * n_frames) / fps if is_loop else 0.0
    for f in range(n_frames):
        pf = (f - 1) % n_frames if is_loop else max(0, f - 1)
        run_frame(pf, f, time_offset + f / fps)
        recorded.append([p.copy() for p in sys.pos])

    # Exact cosine seam closure on looping clips so frame N-1 flows seamlessly into frame 0.
    if is_loop and n_frames >= 8:
        blend_len = min(10, n_frames // 2)
        end_err = [recorded[0][i] - recorded[n_frames - 1][i] for i in range(len(sys.pos))]
        for k in range(blend_len):
            f = n_frames - blend_len + k
            w = 0.5 - 0.5 * math.cos(math.pi * (k + 1) / blend_len)
            pts = recorded[f]
            for i in range(len(pts)):
                if sys.inv_mass[i] > 0.0:
                    pts[i] += end_err[i] * w
            # Re-project collisions & structural bone lengths (keep last frame aligned to frame 0).
            sys.pos = pts
            _project_collisions(sys, frame_segs[f], frame_heads[f], full_segments=True)
            _enforce_exact_chain_lengths(sys)
            recorded[f] = [p.copy() for p in sys.pos]
        # Guarantee smooth closure on final frame even when thighs sweep rapidly (e.g. Sprint).
        if n_frames >= 2:
            sys.pos = [p.copy() for p in recorded[0]]
            _project_collisions(sys, frame_segs[n_frames - 1], frame_heads[n_frames - 1], full_segments=True)
            _enforce_exact_chain_lengths(sys)
            recorded[n_frames - 1] = [p.copy() for p in sys.pos]

    # Bake solved trajectories into exact armature bone rotations.
    prev_quats: dict[str, Quaternion] = {}
    for f in range(n_frames):
        scene.frame_set(f)
        depsgraph.update()
        _bake_chain_quats(sys, dst_arm, recorded[f], prev_quats, f)
