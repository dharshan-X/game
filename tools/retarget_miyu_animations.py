#!/usr/bin/env python3
"""
Retarget 29 CC0 Mesh2Motion humanoid + rifle animations onto Kasumizawa Miyu's
165-bone horizontal T-pose skeleton using armature-space rotation deltas.

Outputs:
  preview/miyu_animated_preview.glb  (Miyu + all 29 baked animations, untouched game assets)

Run via:
  blender -b --python tools/retarget_miyu_animations.py
"""

from __future__ import annotations

import json
import math
import sys
from pathlib import Path

import bpy
from mathutils import Matrix, Quaternion, Vector

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "tools") not in sys.path:
    sys.path.insert(0, str(ROOT / "tools"))

from pbd_cloth_sim import ClothSystem, build_cloth_system, simulate_and_bake_clip_cloth
SRC_DIR = ROOT / "source_art" / "animations" / "mesh2motion_decoded"
MIYU_GLB = ROOT / "assets" / "models" / "characters" / "miyu" / "miyu_tpose.glb"
OUT_GLB = ROOT / "preview" / "miyu_animated_preview.glb"

# (filename, exported_clip_name, category, loop)
CLIP_MANIFEST: list[tuple[str, str, str, bool]] = [
    ("idle-subtle.glb", "Idle_Subtle", "Idle", True),
    ("idle-a.glb", "Idle_Alert", "Idle", True),
    ("walk-female.glb", "Walk", "Locomotion", True),
    ("walk-backwards.glb", "Walk_Backwards", "Locomotion", True),
    ("strafe-left.glb", "Strafe_Left", "Locomotion", True),
    ("strafe-right.glb", "Strafe_Right", "Locomotion", True),
    ("jog.glb", "Jog", "Locomotion", True),
    ("run-female.glb", "Run", "Locomotion", True),
    ("sprint.glb", "Sprint", "Locomotion", True),
    ("crouch-idle.glb", "Crouch_Idle", "Stealth", True),
    ("crouch-walk.glb", "Sneak_Walk", "Stealth", True),
    ("walk-stealth.glb", "Stealth_Walk_Stand", "Stealth", True),
    ("run-stealth.glb", "Stealth_Run", "Stealth", True),
    ("kneel.glb", "Kneel", "Stealth", False),
    ("jump-start.glb", "Jump_Start", "Air & Dodge", False),
    ("jump-air.glb", "Jump_Air", "Air & Dodge", True),
    ("jump-land.glb", "Jump_Land", "Air & Dodge", False),
    ("jump-running.glb", "Jump_Running", "Air & Dodge", False),
    ("roll.glb", "Dodge_Roll", "Air & Dodge", False),
    ("dodge-back.glb", "Dodge_Back", "Air & Dodge", False),
    ("dodge-left.glb", "Dodge_Left", "Air & Dodge", False),
    ("dodge-right.glb", "Dodge_Right", "Air & Dodge", False),
    ("rifle-idle.glb", "Rifle_Idle", "Rifle", True),
    ("rifle-walk.glb", "Rifle_Walk", "Rifle", True),
    ("rifle-run.glb", "Rifle_Run", "Rifle", True),
    ("rifle-fire.glb", "Rifle_Fire", "Rifle", False),
    ("rifle-reload.glb", "Rifle_Reload", "Rifle", False),
    ("hit-chest.glb", "Hit_Chest", "Reactions", False),
    ("death-a.glb", "Death", "Reactions", False),
    ("swim-idle.glb", "Swim_Idle", "Swim", True),
    ("swim-fwd.glb", "Swim_Forward", "Swim", True),
    ("swim-2.glb", "Swim_Fast", "Swim", True),
    ("climb-wall.glb", "Climb_Wall", "Climb", True),
    ("climb-ladder.glb", "Climb_Ladder", "Climb", True),
    ("climb-ladder.glb", "Climb_Idle", "Climb", True),
    ("ledge-hang.glb", "Ledge_Hang", "Climb", True),
    ("ledge-climb-up.glb", "Ledge_Climb_Up", "Climb", False),
    ("climbup-1m-rm.glb", "Climb_Mantle", "Climb", False),
]

# Top-down hierarchical order (parent always precedes child).
BONE_MAP: list[tuple[str, str]] = [
    ("pelvis", "Hips"),
    ("spine_01", "Spine"),
    ("spine_02", "Chest"),
    ("spine_03", "UpperChest"),
    ("neck_01", "Neck"),
    ("head", "Head"),
    ("clavicle_l", "Shoulder_L"),
    ("upperarm_l", "UpperArm_L"),
    ("lowerarm_l", "LowerArm_L"),
    ("hand_l", "Hand_L"),
    ("clavicle_r", "Shoulder_R"),
    ("upperarm_r", "UpperArm_R"),
    ("lowerarm_r", "LowerArm_R"),
    ("hand_r", "Hand_R"),
    ("thigh_l", "UpperLeg_L"),
    ("calf_l", "LowerLeg_L"),
    ("foot_l", "Foot_L"),
    ("ball_l", "Toes_L"),
    ("thigh_r", "UpperLeg_R"),
    ("calf_r", "LowerLeg_R"),
    ("foot_r", "Foot_R"),
    ("ball_r", "Toes_R"),
]

for side_s, side_d in (("l", "L"), ("r", "R")):
    for src_f, dst_f in (
        ("thumb", "Thumb"),
        ("index", "Index"),
        ("middle", "Middle"),
        ("ring", "Ring"),
        ("pinky", "Little"),
    ):
        for idx, seg in ((1, "Proximal"), (2, "Intermediate"), (3, "Distal")):
            BONE_MAP.append((f"{src_f}_0{idx}_{side_s}", f"{dst_f}_{seg}_{side_d}"))


# Ease extreme crouch thigh/hip flexion so Miyu's 0.23m miniskirt stays draped cleanly.
# Values are slerp weights toward rest identity (1.0 = original clip, 0.0 = rest pose).
CROUCH_EASE_PROFILES: dict[str, dict[str, float]] = {
    "Crouch_Idle": {
        "hips_pitch": 0.55,
        "leg": 0.58,
        "knee": 0.78,
        "torso": 0.80,
    },
    "Sneak_Walk": {
        "hips_pitch": 0.55,
        "leg": 0.58,
        "knee": 0.78,
        "torso": 0.80,
    },
    "Stealth_Walk_Stand": {
        "hips_pitch": 0.58,
        "leg": 0.68,
        "knee": 0.92,
        "torso": 0.85,
    },
}


def _slerp_toward_rest(q: Quaternion, keep_weight: float) -> Quaternion:
    """Shortest-arc slerp from rest identity toward q by keep_weight."""
    q_norm = q.normalized()
    if q_norm.w < 0.0:
        q_norm = -q_norm
    return Quaternion((1.0, 0.0, 0.0, 0.0)).slerp(q_norm, keep_weight).normalized()


def _keep_world_rot(
    arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    bone_name: str,
    target_world_rot: Matrix,
    prev_quats: dict[str, Quaternion],
) -> Quaternion:
    """Compute local quaternion matching target_world_rot under current parent pose."""
    pb = arm.pose.bones[bone_name]
    parent_pb = pb.parent
    p_pose = parent_pb.matrix
    p_rest_inv = dst_rest[parent_pb.name].inverted()
    ref_rot = (p_pose @ (p_rest_inv @ dst_rest[bone_name])).to_3x3()
    q = (ref_rot.inverted() @ target_world_rot).to_quaternion().normalized()
    prev = prev_quats.get(bone_name)
    if prev is not None and prev.dot(q) < 0.0:
        q = -q
    prev_quats[bone_name] = q
    return q


def _ease_crouch_clip(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    profile: dict[str, float],
    n_frames: int,
    scene: bpy.types.Scene,
    depsgraph: bpy.types.Depsgraph,
) -> None:
    """Transform deep squats into an athletic half-crouch with feet firmly ground-clamped."""
    hips_pb = dst_arm.pose.bones["Hips"]
    hips_rest_rot = dst_rest["Hips"].to_3x3()
    hips_rest_inv = dst_rest["Hips"].inverted()
    prev_quats: dict[str, Quaternion] = {}

    w_hips_pitch = profile["hips_pitch"]
    w_leg = profile["leg"]
    w_knee = profile["knee"]
    w_torso = profile["torso"]

    for f in range(n_frames):
        scene.frame_set(f)
        depsgraph.update()

        # Snapshot original world foot/head orientations and stance sole clearance before easing.
        orig_foot_rot = {
            s: dst_arm.pose.bones[f"Foot_{s}"].matrix.to_3x3().copy() for s in ("L", "R")
        }
        orig_head_rot = dst_arm.pose.bones["Head"].matrix.to_3x3().copy()
        orig_min_foot_z = min(
            dst_arm.pose.bones["Foot_L"].head.z,
            dst_arm.pose.bones["Foot_R"].head.z,
        )
        orig_min_toe_z = min(
            dst_arm.pose.bones["Toes_L"].head.z,
            dst_arm.pose.bones["Toes_R"].head.z,
        )

        # Reduce forward pelvis pitch (world X) while preserving hip yaw/roll sway.
        hips_delta = hips_pb.matrix.to_3x3() @ hips_rest_rot.inverted()
        up_w = hips_delta @ Vector((0.0, 0.0, 1.0))
        pitch_fwd = math.atan2(-up_w.y, max(1e-4, up_w.z))
        unpitch = Matrix.Rotation(-pitch_fwd * (1.0 - w_hips_pitch), 3, "X")
        new_hips_rot = unpitch @ hips_pb.matrix.to_3x3()
        q_hips = (hips_rest_rot.inverted() @ new_hips_rot).to_quaternion().normalized()
        prev_h = prev_quats.get("Hips")
        if prev_h is not None and prev_h.dot(q_hips) < 0.0:
            q_hips = -q_hips
        prev_quats["Hips"] = q_hips
        hips_pb.rotation_quaternion = q_hips
        hips_pb.keyframe_insert("rotation_quaternion", frame=f)

        for bn, weight in (
            ("Spine", w_torso),
            ("Chest", w_torso),
            ("UpperChest", w_torso),
            ("UpperLeg_L", w_leg),
            ("UpperLeg_R", w_leg),
            ("LowerLeg_L", w_knee),
            ("LowerLeg_R", w_knee),
        ):
            pb = dst_arm.pose.bones[bn]
            q = _slerp_toward_rest(pb.rotation_quaternion, weight)
            prev = prev_quats.get(bn)
            if prev is not None and prev.dot(q) < 0.0:
                q = -q
            prev_quats[bn] = q
            pb.rotation_quaternion = q
            pb.keyframe_insert("rotation_quaternion", frame=f)

        depsgraph.update()

        # Preserve level foot contact and forward gaze after easing torso/leg angles.
        for s in ("L", "R"):
            fn = f"Foot_{s}"
            fpb = dst_arm.pose.bones[fn]
            fpb.rotation_quaternion = _keep_world_rot(
                dst_arm, dst_rest, fn, orig_foot_rot[s], prev_quats
            )
            fpb.keyframe_insert("rotation_quaternion", frame=f)

        hpb = dst_arm.pose.bones["Head"]
        hpb.rotation_quaternion = _keep_world_rot(
            dst_arm, dst_rest, "Head", orig_head_rot, prev_quats
        )
        hpb.keyframe_insert("rotation_quaternion", frame=f)

        depsgraph.update()

        # Shift Hips.z so the lowest foot/toe lands cleanly at floor contact height.
        new_min_foot_z = min(
            dst_arm.pose.bones["Foot_L"].head.z,
            dst_arm.pose.bones["Foot_R"].head.z,
        )
        new_min_toe_z = min(
            dst_arm.pose.bones["Toes_L"].head.z,
            dst_arm.pose.bones["Toes_R"].head.z,
        )
        target_foot_z = max(0.082, orig_min_foot_z)
        target_toe_z = max(0.004, orig_min_toe_z)
        dz = max(target_foot_z - new_min_foot_z, target_toe_z - new_min_toe_z)
        world_pos = hips_pb.matrix.translation + Vector((0.0, 0.0, dz))
        hips_pb.location = (hips_rest_inv @ Matrix.Translation(world_pos)).translation
        hips_pb.keyframe_insert("location", frame=f)


def _apply_world_rot_delta(
    arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    bone_name: str,
    world_delta: Matrix,
    prev_quats: dict[str, Quaternion],
) -> None:
    """Apply an incremental world-space rotation to a pose bone cleanly."""
    pb = arm.pose.bones[bone_name]
    cur_world_rot = pb.matrix.to_3x3()
    target_world_rot = world_delta @ cur_world_rot
    pb.rotation_quaternion = _keep_world_rot(arm, dst_rest, bone_name, target_world_rot, prev_quats)


def _polish_swim_clip(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    clip_name: str,
    n_frames: int,
    scene: bpy.types.Scene,
    depsgraph: bpy.types.Depsgraph,
) -> None:
    """Fix Swim_Idle T-pose stiffness and lift Neck/Head on prone swim so Miyu looks forward."""
    prev_quats: dict[str, Quaternion] = {}
    if clip_name in ("Swim_Forward", "Swim_Fast"):
        neck_up = Matrix.Rotation(math.radians(-11.0), 3, "X")
        head_up = Matrix.Rotation(math.radians(-19.0), 3, "X")
        for f in range(n_frames):
            scene.frame_set(f)
            depsgraph.update()
            _apply_world_rot_delta(dst_arm, dst_rest, "Neck", neck_up, prev_quats)
            dst_arm.pose.bones["Neck"].keyframe_insert("rotation_quaternion", frame=f)
            depsgraph.update()
            _apply_world_rot_delta(dst_arm, dst_rest, "Head", head_up, prev_quats)
            dst_arm.pose.bones["Head"].keyframe_insert("rotation_quaternion", frame=f)
    elif clip_name == "Swim_Idle":
        # Relax horizontal T-pose arms into natural relaxed water-treading sweeps.
        ua_l_rot = Matrix.Rotation(math.radians(-20.0), 3, "Z") @ Matrix.Rotation(math.radians(24.0), 3, "Y")
        ua_r_rot = Matrix.Rotation(math.radians(20.0), 3, "Z") @ Matrix.Rotation(math.radians(-24.0), 3, "Y")
        la_l_rot = Matrix.Rotation(math.radians(-18.0), 3, "Z")
        la_r_rot = Matrix.Rotation(math.radians(18.0), 3, "Z")
        for f in range(n_frames):
            scene.frame_set(f)
            depsgraph.update()
            for bn, rmat in (
                ("UpperArm_L", ua_l_rot),
                ("UpperArm_R", ua_r_rot),
            ):
                _apply_world_rot_delta(dst_arm, dst_rest, bn, rmat, prev_quats)
                dst_arm.pose.bones[bn].keyframe_insert("rotation_quaternion", frame=f)
            depsgraph.update()
            for bn, rmat in (
                ("LowerArm_L", la_l_rot),
                ("LowerArm_R", la_r_rot),
            ):
                _apply_world_rot_delta(dst_arm, dst_rest, bn, rmat, prev_quats)
                dst_arm.pose.bones[bn].keyframe_insert("rotation_quaternion", frame=f)


def _polish_climb_wall(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    n_frames: int,
    scene: bpy.types.Scene,
    depsgraph: bpy.types.Depsgraph,
) -> None:
    """Ease extreme high-knee leg flexion and forward hip pitch so skirt drapes cleanly on walls."""
    hips_pb = dst_arm.pose.bones["Hips"]
    hips_rest_rot = dst_rest["Hips"].to_3x3()
    prev_quats: dict[str, Quaternion] = {}
    for f in range(n_frames):
        scene.frame_set(f)
        depsgraph.update()
        hips_delta = hips_pb.matrix.to_3x3() @ hips_rest_rot.inverted()
        up_w = hips_delta @ Vector((0.0, 0.0, 1.0))
        pitch_fwd = math.atan2(-up_w.y, max(1e-4, up_w.z))
        excess = max(0.0, pitch_fwd - math.radians(14.0))
        if excess > 0.001:
            unpitch = Matrix.Rotation(-excess * 0.42, 3, "X")
            new_hips_rot = unpitch @ hips_pb.matrix.to_3x3()
            qh = (hips_rest_rot.inverted() @ new_hips_rot).to_quaternion().normalized()
            prev_h = prev_quats.get("Hips")
            if prev_h is not None and prev_h.dot(qh) < 0.0:
                qh = -qh
            prev_quats["Hips"] = qh
            hips_pb.rotation_quaternion = qh
            hips_pb.keyframe_insert("rotation_quaternion", frame=f)

        for bn, keep_w in (("UpperLeg_L", 0.78), ("UpperLeg_R", 0.78)):
            pb = dst_arm.pose.bones[bn]
            q = _slerp_toward_rest(pb.rotation_quaternion, keep_w)
            prev = prev_quats.get(bn)
            if prev is not None and prev.dot(q) < 0.0:
                q = -q
            prev_quats[bn] = q
            pb.rotation_quaternion = q
            pb.keyframe_insert("rotation_quaternion", frame=f)


def _synthesize_climb_idle(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    n_frames: int,
    scene: bpy.types.Scene,
    depsgraph: bpy.types.Depsgraph,
) -> None:
    """Turn frame 0 of Climb_Ladder into a balanced two-handed wall-cling idle with subtle breath."""
    scene.frame_set(0)
    depsgraph.update()
    base_quats = {
        pb.name: pb.rotation_quaternion.copy()
        for pb in dst_arm.pose.bones
        if pb.name in dst_rest
    }
    hips_pb = dst_arm.pose.bones["Hips"]
    hips_rest_inv = dst_rest["Hips"].inverted()
    base_hips_w = hips_pb.matrix.translation.copy()
    base_hips_w.x = 0.0
    prev_quats: dict[str, Quaternion] = {}

    # Lift arms slightly higher into a natural wall-cling grip and add serene breathing sway.
    for f in range(n_frames):
        phase = (float(f) / float(max(1, n_frames - 1))) * math.tau
        breath = math.sin(phase)
        sway = math.sin(phase * 0.5)
        for bn, q0 in base_quats.items():
            dst_arm.pose.bones[bn].rotation_quaternion = q0.copy()

        w_pos = base_hips_w + Vector((sway * 0.006, 0.0, breath * 0.012))
        hips_pb.location = (hips_rest_inv @ Matrix.Translation(w_pos)).translation
        hips_pb.keyframe_insert("location", frame=f)
        depsgraph.update()

        _apply_world_rot_delta(
            dst_arm, dst_rest, "Spine", Matrix.Rotation(breath * math.radians(1.6), 3, "X"), prev_quats
        )
        _apply_world_rot_delta(
            dst_arm, dst_rest, "Chest", Matrix.Rotation(breath * math.radians(1.8), 3, "X"), prev_quats
        )
        depsgraph.update()
        # Slightly raise both hands toward shoulder/brow wall-hold height.
        _apply_world_rot_delta(
            dst_arm, dst_rest, "UpperArm_L", Matrix.Rotation(math.radians(-16.0), 3, "X"), prev_quats
        )
        _apply_world_rot_delta(
            dst_arm, dst_rest, "UpperArm_R", Matrix.Rotation(math.radians(-16.0), 3, "X"), prev_quats
        )
        for bn in base_quats:
            dst_arm.pose.bones[bn].keyframe_insert("rotation_quaternion", frame=f)


def _strip_mantle_root_motion(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    n_frames: int,
    scene: bpy.types.Scene,
    depsgraph: bpy.types.Depsgraph,
) -> None:
    """Remove net linear root-motion ramp from Hips so controller-driven mantling never doubles."""
    hips_pb = dst_arm.pose.bones["Hips"]
    hips_rest_inv = dst_rest["Hips"].inverted()
    hips_rest_w = dst_rest["Hips"].translation.copy()

    raw_pos: list[Vector] = []
    for f in range(n_frames):
        scene.frame_set(f)
        depsgraph.update()
        raw_pos.append(hips_pb.matrix.translation.copy())

    p0 = raw_pos[0]
    p1 = raw_pos[-1]
    base_z = hips_rest_w.z
    for f in range(n_frames):
        u = float(f) / float(max(1, n_frames - 1))
        s = u * u * (3.0 - 2.0 * u)
        ramp = p0.lerp(p1, s)
        # Keep organic hip dip/arc around capsule origin without flying off-capsule.
        residual = raw_pos[f] - ramp
        cleaned = Vector((
            residual.x * 0.4,
            residual.y * 0.35,
            max(0.52, base_z + residual.z * 0.65),
        ))
        hips_pb.location = (hips_rest_inv @ Matrix.Translation(cleaned)).translation
        hips_pb.keyframe_insert("location", frame=f)


def _polish_dodge_roll(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    n_frames: int,
    scene: bpy.types.Scene,
    depsgraph: bpy.types.Depsgraph,
) -> None:
    """Keep head, hips, and feet cleanly above ground plane during forward roll."""
    hips_pb = dst_arm.pose.bones["Hips"]
    hips_rest_inv = dst_rest["Hips"].inverted()
    for f in range(n_frames):
        scene.frame_set(f)
        depsgraph.update()
        head_z = dst_arm.pose.bones["Head"].head.z
        hips_z = hips_pb.matrix.translation.z
        min_foot_z = min(
            dst_arm.pose.bones["Foot_L"].head.z,
            dst_arm.pose.bones["Foot_R"].head.z,
        )
        lift = max(0.0, 0.22 - head_z, 0.24 - hips_z, 0.04 - min_foot_z)
        if lift > 0.002:
            w_pos = hips_pb.matrix.translation + Vector((0.0, 0.0, lift))
            hips_pb.location = (hips_rest_inv @ Matrix.Translation(w_pos)).translation
            hips_pb.keyframe_insert("location", frame=f)


def get_armature(objs) -> bpy.types.Object:
    for o in objs:
        if o.type == "ARMATURE":
            return o
    raise RuntimeError("No armature found")


def get_source_clip_duration(glb_path: Path) -> float:
    """Read exact animation duration in seconds from glTF input accessor."""
    import struct

    with open(glb_path, "rb") as f:
        f.read(12)
        jlen, _ = struct.unpack("<II", f.read(8))
        j = json.loads(f.read(jlen).decode("utf-8"))
    anim = j["animations"][0]
    return max(j["accessors"][s["input"]]["max"][0] for s in anim["samplers"])


def reset_pose(arm: bpy.types.Object) -> None:
    for pb in arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)


def build_bone_rest_cache(arm: bpy.types.Object, names: list[str]) -> dict[str, Matrix]:
    return {n: arm.data.bones[n].matrix_local.copy() for n in names if n in arm.data.bones}


def retarget_clip(
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    dst_parent_map: dict[str, str | None],
    cloth_sys: ClothSystem,
    src_path: Path,
    clip_name: str,
    is_loop: bool,
    hip_scale: float,
    fps: int = 30,
) -> tuple[bpy.types.Action, float]:
    before = set(bpy.data.objects)
    before_acts = set(bpy.data.actions)
    bpy.ops.import_scene.gltf(filepath=str(src_path))
    imported_objs = [o for o in bpy.data.objects if o not in before]
    imported_acts = [a for a in bpy.data.actions if a not in before_acts]

    src_arm = get_armature(imported_objs)
    src_arm.animation_data_create()
    src_act = src_arm.animation_data.action or (imported_acts[0] if imported_acts else None)
    if src_act is None:
        raise RuntimeError(f"No action in {src_path}")

    src_rest = build_bone_rest_cache(src_arm, [s for s, _ in BONE_MAP])
    src_pelvis_rest = src_rest["pelvis"].translation.copy()
    dst_hips_rest = dst_rest["Hips"].translation.copy()

    src_duration = get_source_clip_duration(src_path)
    duration = src_duration
    n_frames = max(2, int(round(duration * fps)) + 1)
    src_frame_limit = float(n_frames - 1)
    if clip_name == "Ledge_Climb_Up":
        # Trim dead idle tail past 80% and compress into a snappy 1.40s pull-up.
        src_frame_limit = src_duration * fps * 0.80
        n_frames = 43
        duration = float(n_frames - 1) / float(fps)
    elif clip_name == "Climb_Idle":
        n_frames = 73
        duration = float(n_frames - 1) / float(fps)

    # Create target action and assign it to Miyu armature.
    dst_act = bpy.data.actions.new(name=clip_name)
    dst_act.use_fake_user = True
    dst_arm.animation_data_create()
    dst_arm.animation_data.action = dst_act
    reset_pose(dst_arm)

    active_pairs = [
        (s, d) for s, d in BONE_MAP if s in src_arm.pose.bones and d in dst_arm.pose.bones
    ]
    prev_quats: dict[str, Quaternion] = {}
    min_foot_z = 999.0

    # Bake every frame from source animation evaluated at fps.
    scene = bpy.context.scene
    scene.render.fps = fps
    depsgraph = bpy.context.evaluated_depsgraph_get()

    sample_count = 1 if clip_name == "Climb_Idle" else n_frames
    for f in range(sample_count):
        if clip_name == "Ledge_Climb_Up":
            src_f = (float(f) / float(max(1, n_frames - 1))) * src_frame_limit
            base_f = int(math.floor(src_f))
            scene.frame_set(base_f, subframe=src_f - float(base_f))
        else:
            scene.frame_set(f)
        depsgraph.update()

        dst_pose_mats: dict[str, Matrix] = {}

        for src_name, dst_name in active_pairs:
            src_pb = src_arm.pose.bones[src_name]
            dst_pb = dst_arm.pose.bones[dst_name]

            s_rest_rot = src_rest[src_name].to_3x3()
            s_pose_rot = src_pb.matrix.to_3x3()
            r_delta = s_pose_rot @ s_rest_rot.inverted()

            d_rest_mat = dst_rest[dst_name]
            d_target_rot = r_delta @ d_rest_mat.to_3x3()

            parent_name = dst_parent_map.get(dst_name)
            if parent_name and parent_name in dst_pose_mats:
                p_pose = dst_pose_mats[parent_name]
                p_rest_inv = dst_rest[parent_name].inverted()
                ref_mat = p_pose @ (p_rest_inv @ d_rest_mat)
            elif parent_name and parent_name in dst_arm.data.bones:
                p_rest = dst_arm.data.bones[parent_name].matrix_local
                ref_mat = d_rest_mat
            else:
                ref_mat = d_rest_mat

            if dst_name == "Hips":
                pelvis_delta = (src_pb.matrix.translation - src_pelvis_rest) * hip_scale
                d_target_pos = dst_hips_rest + pelvis_delta
                d_target_mat = Matrix.Translation(d_target_pos) @ d_target_rot.to_4x4()
                basis = ref_mat.inverted() @ d_target_mat
                dst_pb.location = basis.translation
                q = basis.to_quaternion().normalized()
                dst_pose_mats[dst_name] = d_target_mat
                dst_pb.keyframe_insert("location", frame=f)
            else:
                d_target_pos = ref_mat.translation
                d_target_mat = Matrix.Translation(d_target_pos) @ d_target_rot.to_4x4()
                q = (ref_mat.to_3x3().inverted() @ d_target_rot).to_quaternion().normalized()
                dst_pose_mats[dst_name] = d_target_mat

            prev = prev_quats.get(dst_name)
            if prev is not None and prev.dot(q) < 0.0:
                q = -q
            prev_quats[dst_name] = q
            dst_pb.rotation_quaternion = q
            dst_pb.keyframe_insert("rotation_quaternion", frame=f)

            if dst_name in ("Foot_L", "Foot_R"):
                min_foot_z = min(min_foot_z, d_target_mat.translation.z)

    # Gently clear source import objects & actions so memory stays clean.
    for o in imported_objs:
        bpy.data.objects.remove(o, do_unlink=True)
    for a in imported_acts:
        if a.users == 0:
            bpy.data.actions.remove(a)

    # Lift Hips on floor-contact clips (Death) so head/halo/toes never sink below z=0.
    if clip_name == "Death":
        hips_pb = dst_arm.pose.bones["Hips"]
        for f in range(n_frames):
            scene.frame_set(f)
            depsgraph.update()
            # Keep head center >= 0.14m (halo clears floor) and feet/toes >= 0.01m.
            head_z = dst_arm.pose.bones["Head"].head.z
            min_foot = min(
                dst_arm.pose.bones["Foot_L"].head.z,
                dst_arm.pose.bones["Foot_R"].head.z,
                dst_arm.pose.bones["Toes_L"].head.z,
                dst_arm.pose.bones["Toes_R"].head.z,
            )
            lift = max(0.0, 0.14 - head_z, 0.03 - min_foot)
            if lift > 0.001:
                world_pos = hips_pb.matrix.translation + Vector((0.0, 0.0, lift))
                p_rest_inv = dst_rest["Hips"].inverted()
                hips_pb.location = (p_rest_inv @ Matrix.Translation(world_pos)).translation
                hips_pb.keyframe_insert("location", frame=f)

    # Ease extreme crouch/stealth flexion before cloth simulation so pleats drape cleanly.
    if clip_name in CROUCH_EASE_PROFILES:
        _ease_crouch_clip(dst_arm, dst_rest, CROUCH_EASE_PROFILES[clip_name], n_frames, scene, depsgraph)
    if clip_name == "Climb_Idle":
        _synthesize_climb_idle(dst_arm, dst_rest, n_frames, scene, depsgraph)
    elif clip_name == "Climb_Wall":
        _polish_climb_wall(dst_arm, dst_rest, n_frames, scene, depsgraph)
    elif clip_name in ("Climb_Mantle", "Ledge_Climb_Up"):
        _strip_mantle_root_motion(dst_arm, dst_rest, n_frames, scene, depsgraph)
    elif clip_name.startswith("Swim_"):
        _polish_swim_clip(dst_arm, dst_rest, clip_name, n_frames, scene, depsgraph)
    elif clip_name == "Dodge_Roll":
        _polish_dodge_roll(dst_arm, dst_rest, n_frames, scene, depsgraph)

    # Buoyant soft water drift for swimming; serene breeze on stationary idles; relaxed hair on Death.
    is_swim = clip_name.startswith("Swim_")
    idle_breeze = (
        0.55 if clip_name in ("Swim_Forward", "Swim_Fast")
        else (0.40 if clip_name == "Swim_Idle"
        else (0.35 if clip_name in ("Idle_Subtle", "Idle_Alert", "Rifle_Idle", "Crouch_Idle") else 0.0))
    )
    stiff_scale = 0.22 if clip_name == "Death" else (0.68 if is_swim else 1.0)
    gravity_mult = (
        0.14 if clip_name in ("Swim_Forward", "Swim_Fast")
        else (0.26 if clip_name == "Swim_Idle" else 1.0)
    )
    simulate_and_bake_clip_cloth(
        dst_arm=dst_arm,
        sys=cloth_sys,
        n_frames=n_frames,
        fps=fps,
        is_loop=is_loop,
        substeps=4,
        breeze_amp=idle_breeze,
        stiff_scale=stiff_scale,
        gravity_mult=gravity_mult,
    )

    # Push baked action onto its own muted NLA track so glTF exports all clips cleanly.
    track = dst_arm.animation_data.nla_tracks.new()
    track.name = clip_name
    strip = track.strips.new(clip_name, 0, dst_act)
    strip.action_frame_start = 0
    strip.action_frame_end = n_frames - 1
    track.mute = True
    dst_arm.animation_data.action = None

    print(
        f"RETARGETED {clip_name:20s} frames={n_frames:3d} dur={duration:.2f}s min_foot_z={min_foot_z:.3f}m",
        flush=True,
    )
    return dst_act, duration


def _parse_only_clips() -> set[str]:
    if "--only" not in sys.argv:
        return set()
    idx = sys.argv.index("--only")
    if idx + 1 >= len(sys.argv):
        return set()
    return {c.strip() for c in sys.argv[idx + 1].split(",") if c.strip()}


def main() -> None:
    only_clips = _parse_only_clips()
    base_glb = OUT_GLB if (only_clips and OUT_GLB.exists()) else MIYU_GLB

    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 30
    bpy.ops.import_scene.gltf(filepath=str(base_glb))

    # Drop any glTF bone-display helper Icosphere imported with the armature.
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o.name.startswith("Icosphere"):
            bpy.data.objects.remove(o, do_unlink=True)

    dst_arm = get_armature(bpy.data.objects)
    dst_arm.animation_data_create()
    dst_arm.animation_data.action = None
    if only_clips:
        # Preserve all existing baked NLA tracks cleanly; remove only the tracks we are re-baking.
        for tr in list(dst_arm.animation_data.nla_tracks):
            if tr.name in only_clips:
                dst_arm.animation_data.nla_tracks.remove(tr)
            else:
                tr.mute = True
    reset_pose(dst_arm)

    all_dst_names = [b.name for b in dst_arm.data.bones]
    dst_rest = build_bone_rest_cache(dst_arm, all_dst_names)
    dst_parent_map = {
        b.name: (b.parent.name if b.parent else None) for b in dst_arm.data.bones
    }

    # Compute exact leg scale ratio from rest pelvis->ankle height.
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=str(SRC_DIR / "skeleton.glb"))
    ref_objs = [o for o in bpy.data.objects if o not in before]
    ref_arm = get_armature(ref_objs)
    src_leg_h = ref_arm.data.bones["pelvis"].head_local.z - ref_arm.data.bones["foot_l"].head_local.z
    dst_leg_h = dst_rest["Hips"].translation.z - dst_rest["Foot_L"].translation.z
    hip_scale = dst_leg_h / src_leg_h
    print(f"HIP_SCALE={hip_scale:.4f} (src_leg={src_leg_h:.3f}m dst_leg={dst_leg_h:.3f}m)")
    for o in ref_objs:
        bpy.data.objects.remove(o, do_unlink=True)

    # Remove old unused analytical skirt helper; replaced by full PBD cloth solver.
    cloth_sys = build_cloth_system(dst_arm, dst_rest, dst_parent_map)
    print(
        f"CLOTH_SYS chains={len(cloth_sys.chains)} particles={len(cloth_sys.pos)} "
        f"constraints={len(cloth_sys.constraints)} only={sorted(only_clips) if only_clips else 'ALL'}"
    )

    for fname, clip_name, _cat, is_loop in CLIP_MANIFEST:
        if only_clips and clip_name not in only_clips:
            continue
        retarget_clip(
            dst_arm=dst_arm,
            dst_rest=dst_rest,
            dst_parent_map=dst_parent_map,
            cloth_sys=cloth_sys,
            src_path=SRC_DIR / fname,
            clip_name=clip_name,
            is_loop=is_loop,
            hip_scale=hip_scale,
            fps=30,
        )

    # Restore rest pose before export.
    reset_pose(dst_arm)

    # Ensure Root stays clean if not keyed.
    OUT_GLB.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(OUT_GLB),
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_texcoords=True,
        export_normals=True,
        export_materials="EXPORT",
        export_morph=True,
        export_skins=True,
        export_animations=True,
        export_animation_mode="NLA_TRACKS",
        export_nla_strips=True,
        export_nla_strips_merged_animation_name="",
        export_optimize_animation_size=True,
        export_optimize_animation_keep_anim_armature=True,
        export_force_sampling=True,
    )
    print(f"EXPORTED {OUT_GLB} ({OUT_GLB.stat().st_size / (1024 * 1024):.2f} MB)")


if __name__ == "__main__":
    main()
