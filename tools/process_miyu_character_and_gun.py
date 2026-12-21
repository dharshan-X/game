#!/usr/bin/env python3
"""
Process Kasumizawa Miyu (Blue Archive) from blue-archivekasumizawa-miyu.zip:
  1. Unpacks source blend & 2048x2048 hand-painted PNG textures.
  2. Extracts Miyu's sniper rifle ('weapon' + Weapon_Root & Wp_Band.01..09 sling rig)
     into clean standalone unit-scale assets:
       - assets/models/weapons/miyu_rifle.blend
       - assets/models/weapons/miyu_rifle.glb
  3. Converts Miyu into an accurate, symmetrical, unit-scale (meters) T-pose:
       - Removes weapon, trash-can prop, floor/lights/empties, and loose thermos prop.
       - Strips inconsistent LBS inverted-hull solidify modifiers & baked head outline shell.
       - Moves floating Halo from floor (0,0,0) to its canonical upright position above Head.
       - Aligns shoulders, upper arms, forearms, sleeves (Shelves_L/R), wrists, and fingers
         horizontally along +/-X (palms facing down -Z, thumbs forward -Y, 0 deg elevation & yaw)
         and applies the pose as the true Rest Pose of the armature.
       - Normalizes armature & all child meshes (including all 29 facial shape keys and custom
         split normals) to clean unit-meter scale (1, 1, 1) at origin (0, 0, 0).
       - Builds glTF-compatible Principled BSDF materials linked to the 2048x2048 PNG textures.
       - Exports:
           - assets/models/characters/miyu/miyu_tpose.blend
           - assets/models/characters/miyu/miyu_tpose.glb

Usage:
  blender -b --python tools/process_miyu_character_and_gun.py
"""

import math
import os
import shutil
import sys
import zipfile

import bpy
from mathutils import Matrix, Quaternion, Vector


REPO_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
ZIP_PATH = os.path.join(REPO_ROOT, "blue-archivekasumizawa-miyu.zip")

CHAR_MODEL_DIR = os.path.join(REPO_ROOT, "assets", "models", "characters", "miyu")
WEAPON_MODEL_DIR = os.path.join(REPO_ROOT, "assets", "models", "weapons")

SOURCE_ART_ROOT = os.path.join(REPO_ROOT, "source_art")
CHAR_BLEND_DIR = os.path.join(SOURCE_ART_ROOT, "characters", "miyu")
WEAPON_BLEND_DIR = os.path.join(SOURCE_ART_ROOT, "weapons")

TMP_UNPACK_DIR = "/tmp/miyu_build_unpack"

# Material -> texture filename mapping
MAT_TEXTURE_MAP = {
    "Miyu_Body": "Character_Body.png",
    "Miyu_Head": "Character_Face.png",
    "Miyu_Cloth": "Cloth.png",
    "Miyu_Hair": "Hair.png",
    "Miyu_Misc": "Misc.png",
    "Miyu_Weapon": "Weapon.png",
}

WEAPON_BONE_NAMES = {"Weapon_Root"} | {f"Wp_Band.{i:02d}" for i in range(1, 10)}
BOTTLE_BONE_NAMES = {"Bottle_Root", "Bottle_rotate", "Bottle_Rope_Bend", "Bottle_Point"}

CHARACTER_MESH_NAMES = [
    "body",
    "equip",
    "hair",
    "hair.001",
    "hairband",
    "Halo",
    "head",
    "LeaveAndBranch",
    "outer_cloth",
    "shocks",
    "shoes",
    "speak",
    "teleport",
]


def unpack_archive() -> str:
    if not os.path.exists(ZIP_PATH):
        raise FileNotFoundError(f"Missing archive: {ZIP_PATH}")

    if os.path.exists(TMP_UNPACK_DIR):
        shutil.rmtree(TMP_UNPACK_DIR)
    os.makedirs(TMP_UNPACK_DIR, exist_ok=True)

    with zipfile.ZipFile(ZIP_PATH, "r") as zf:
        zf.extractall(TMP_UNPACK_DIR)

    for d in (CHAR_MODEL_DIR, WEAPON_MODEL_DIR, CHAR_BLEND_DIR, WEAPON_BLEND_DIR):
        os.makedirs(d, exist_ok=True)

    gdignore_path = os.path.join(SOURCE_ART_ROOT, ".gdignore")
    if not os.path.exists(gdignore_path):
        with open(gdignore_path, "w", encoding="utf-8") as fh:
            fh.write("")

    blend_path = os.path.join(TMP_UNPACK_DIR, "source", "Miyu_Akey_Rigging.blend")
    if not os.path.exists(blend_path):
        raise FileNotFoundError(f"Expected source blend not found: {blend_path}")
    return blend_path


def rebuild_gltf_principled_materials() -> None:
    """Replace custom LBS shader node trees with clean glTF-ready Principled BSDF materials."""
    src_tex_dir = os.path.join(TMP_UNPACK_DIR, "textures")
    loaded_images = {}
    for mat_name, tex_filename in MAT_TEXTURE_MAP.items():
        tex_path = os.path.join(src_tex_dir, tex_filename)
        if not os.path.exists(tex_path):
            raise FileNotFoundError(f"Missing texture: {tex_path}")

        if tex_filename not in loaded_images:
            img = bpy.data.images.load(tex_path, check_existing=True)
            img.name = tex_filename
            loaded_images[tex_filename] = img
        img = loaded_images[tex_filename]

        mat = bpy.data.materials.get(mat_name)
        if mat is None:
            continue

        mat.use_nodes = True
        mat.blend_method = "OPAQUE"
        mat.shadow_method = "OPAQUE"
        # Hair, cloth skirt/collar, sleeves, and weapon wraps need double-sided rendering
        mat.use_backface_culling = mat_name in ("Miyu_Head", "Miyu_Body")

        nt = mat.node_tree
        nt.nodes.clear()

        out_node = nt.nodes.new("ShaderNodeOutputMaterial")
        out_node.location = (320, 0)

        bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
        bsdf.location = (20, 0)
        bsdf.inputs["Roughness"].default_value = 0.92
        bsdf.inputs["Metallic"].default_value = 0.0
        if "Specular IOR Level" in bsdf.inputs:
            bsdf.inputs["Specular IOR Level"].default_value = 0.08
        elif "Specular" in bsdf.inputs:
            bsdf.inputs["Specular"].default_value = 0.08

        tex_node = nt.nodes.new("ShaderNodeTexImage")
        tex_node.location = (-300, 0)
        tex_node.image = img

        nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
        nt.links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])


def focus_only(obj: bpy.types.Object) -> None:
    if bpy.context.view_layer.objects.active and bpy.context.view_layer.objects.active.mode != "OBJECT":
        bpy.ops.object.mode_set(mode="OBJECT")
    for o in bpy.context.view_layer.objects:
        o.select_set(False)
    obj.hide_set(False)
    obj.hide_viewport = False
    obj.select_set(True)
    bpy.context.view_layer.objects.active = obj


def strip_outline_shell_and_solidify(mesh_obj: bpy.types.Object) -> None:
    """
    Remove unapplied LBS Solidify Outline modifiers, remove baked inverted-hull outline
    polygons on slot 0 (present on 'head'), and keep only the clean surface material slot.
    """
    for mod in list(mesh_obj.modifiers):
        if mod.type == "SOLIDIFY":
            mesh_obj.modifiers.remove(mod)

    vg_outline = mesh_obj.vertex_groups.get("LBS Solidify Outline")
    if vg_outline is not None:
        mesh_obj.vertex_groups.remove(vg_outline)

    me = mesh_obj.data
    outline_slot_indices = {
        idx
        for idx, slot in enumerate(mesh_obj.material_slots)
        if slot.material is None or "Outline" in slot.material.name
    }

    if outline_slot_indices:
        # Check if any polygons actually reference an outline slot (true on 'head')
        has_outline_polys = any(p.material_index in outline_slot_indices for p in me.polygons)
        if has_outline_polys:
            me.calc_normals_split()
            uv_layer = me.uv_layers.active.data if me.uv_layers.active else None

            def _loop_key(poly, loop_idx):
                v_co = me.vertices[me.loops[loop_idx].vertex_index].co
                uv = uv_layer[loop_idx].uv if uv_layer else (0.0, 0.0)
                return (
                    round(poly.center.x, 4),
                    round(poly.center.y, 4),
                    round(poly.center.z, 4),
                    round(v_co.x, 4),
                    round(v_co.y, 4),
                    round(v_co.z, 4),
                    round(uv[0], 4),
                    round(uv[1], 4),
                )

            normal_map = {}
            for p in me.polygons:
                if p.material_index not in outline_slot_indices:
                    for li in p.loop_indices:
                        normal_map[_loop_key(p, li)] = Vector(me.corner_normals[li].vector)

            focus_only(mesh_obj)

            # Ensure Basis shape key is active before entering Edit Mode
            if me.shape_keys:
                mesh_obj.active_shape_key_index = 0

            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.select_all(action="DESELECT")
            bpy.ops.mesh.select_mode(type="FACE")
            bpy.ops.object.mode_set(mode="OBJECT")

            for p in me.polygons:
                p.select = p.material_index in outline_slot_indices

            bpy.ops.object.mode_set(mode="EDIT")
            bpy.ops.mesh.delete(type="FACE")
            bpy.ops.mesh.select_all(action="DESELECT")
            bpy.ops.mesh.select_mode(type="VERT")
            bpy.ops.mesh.select_loose()
            bpy.ops.mesh.delete(type="VERT")
            bpy.ops.object.mode_set(mode="OBJECT")

            uv_layer_after = me.uv_layers.active.data if me.uv_layers.active else None
            restored_normals = [Vector((0.0, 0.0, 1.0))] * len(me.loops)
            matched = 0
            for p in me.polygons:
                for li in p.loop_indices:
                    v_co = me.vertices[me.loops[li].vertex_index].co
                    uv = uv_layer_after[li].uv if uv_layer_after else (0.0, 0.0)
                    k = (
                        round(p.center.x, 4),
                        round(p.center.y, 4),
                        round(p.center.z, 4),
                        round(v_co.x, 4),
                        round(v_co.y, 4),
                        round(v_co.z, 4),
                        round(uv[0], 4),
                        round(uv[1], 4),
                    )
                    n = normal_map.get(k)
                    if n is not None:
                        restored_normals[li] = n
                        matched += 1
                    else:
                        restored_normals[li] = Vector(p.normal)
            print(f"  Restored custom normals on '{mesh_obj.name}': matched {matched}/{len(me.loops)} loops")
            me.use_auto_smooth = True
            me.normals_split_custom_set(restored_normals)

        # Collapse material slots so only the real surface material(s) remain
        kept_mats = [
            slot.material
            for idx, slot in enumerate(mesh_obj.material_slots)
            if idx not in outline_slot_indices and slot.material is not None
        ]
        old_to_new = {}
        new_idx = 0
        for idx, slot in enumerate(mesh_obj.material_slots):
            if idx not in outline_slot_indices and slot.material is not None:
                old_to_new[idx] = new_idx
                new_idx += 1

        remapped_indices = [old_to_new.get(p.material_index, 0) for p in me.polygons]

        me.materials.clear()
        for m in kept_mats:
            me.materials.append(m)

        for p, mat_idx in zip(me.polygons, remapped_indices):
            p.material_index = mat_idx


def clear_all_animation_and_reset_pose(arm_obj: bpy.types.Object) -> None:
    """Exit NLA tweak mode, strip actions/NLA tracks, and reset all pose bones to rest."""
    if arm_obj.animation_data:
        arm_obj.animation_data.use_tweak_mode = False
        arm_obj.animation_data.use_nla = False
        for tr in list(arm_obj.animation_data.nla_tracks):
            arm_obj.animation_data.nla_tracks.remove(tr)
        arm_obj.animation_data.action = None
        arm_obj.animation_data_clear()

    arm_obj.data.pose_position = "POSE"
    for pb in arm_obj.pose.bones:
        pb.location = (0.0, 0.0, 0.0)
        pb.rotation_mode = "QUATERNION"
        pb.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        pb.rotation_euler = (0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)


def apply_evaluated_deformation_to_base_mesh(mesh_obj: bpy.types.Object, dg) -> None:
    """
    Bake current armature pose deformation into mesh_obj.data vertices & custom split normals
    without destroying vertex groups, shape keys, or UV maps.
    """
    eval_obj = mesh_obj.evaluated_get(dg)
    eval_me = eval_obj.to_mesh()
    base_me = mesh_obj.data

    if len(eval_me.vertices) != len(base_me.vertices):
        eval_obj.to_mesh_clear()
        raise RuntimeError(
            f"Vertex count mismatch on {mesh_obj.name}: eval={len(eval_me.vertices)} vs base={len(base_me.vertices)}"
        )

    deltas = [eval_me.vertices[i].co - base_me.vertices[i].co for i in range(len(base_me.vertices))]
    max_delta = max((d.length for d in deltas), default=0.0)

    if max_delta > 1e-7:
        if base_me.shape_keys and base_me.shape_keys.key_blocks:
            for kb in base_me.shape_keys.key_blocks:
                for i, d in enumerate(deltas):
                    kb.data[i].co = kb.data[i].co + d
            # Sync base mesh vertices with Basis
            basis = base_me.shape_keys.key_blocks[0]
            for i in range(len(base_me.vertices)):
                base_me.vertices[i].co = basis.data[i].co
        else:
            for i, v in enumerate(eval_me.vertices):
                base_me.vertices[i].co = v.co

        base_me.update()
        if len(eval_me.loops) == len(base_me.loops):
            eval_me.calc_normals_split()
            loop_normals = [Vector(eval_me.corner_normals[li].vector) for li in range(len(eval_me.loops))]
            base_me.use_auto_smooth = True
            base_me.normals_split_custom_set(loop_normals)

    eval_obj.to_mesh_clear()
    base_me.update()


def normalize_armature_and_children_to_meters(
    arm_obj: bpy.types.Object, child_meshes: list[bpy.types.Object]
) -> None:
    """
    Bake arm_obj.matrix_world (0.01 scale) and each child mesh's matrix_world into mesh
    geometry (including shape keys & custom normals) and bone rest positions so every
    exported object has clean identity transform: loc=(0,0,0), rot=(0,0,0), scale=(1,1,1).
    """
    bpy.context.view_layer.update()

    # 1. Transform each child mesh from its current matrix_world into world meter space
    for m_obj in child_meshes:
        mw = m_obj.matrix_world.copy()
        rot_3x3 = mw.to_3x3().normalized()
        me = m_obj.data

        loop_normals = None
        if me.has_custom_normals:
            me.calc_normals_split()
            loop_normals = [(rot_3x3 @ Vector(me.corner_normals[li].vector)).normalized() for li in range(len(me.loops))]

        if me.shape_keys and me.shape_keys.key_blocks:
            for kb in me.shape_keys.key_blocks:
                for i in range(len(kb.data)):
                    kb.data[i].co = mw @ kb.data[i].co
            basis = me.shape_keys.key_blocks[0]
            for i in range(len(me.vertices)):
                me.vertices[i].co = basis.data[i].co
        else:
            me.transform(mw)

        me.update()
        if loop_normals is not None:
            me.use_auto_smooth = True
            me.normals_split_custom_set(loop_normals)
            me.update()

    # 2. Unparent children temporarily while applying armature object scale
    for m_obj in child_meshes:
        m_obj.parent = None
        m_obj.matrix_world = Matrix.Identity(4)
        m_obj.rotation_mode = "QUATERNION"

    focus_only(arm_obj)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # 3. Re-parent children cleanly with identity local & world matrices
    for m_obj in child_meshes:
        m_obj.parent = arm_obj
        m_obj.matrix_parent_inverse = Matrix.Identity(4)
        m_obj.location = (0.0, 0.0, 0.0)
        m_obj.rotation_quaternion = (1.0, 0.0, 0.0, 0.0)
        m_obj.scale = (1.0, 1.0, 1.0)
        # Ensure Armature modifier points to arm_obj
        for mod in m_obj.modifiers:
            if mod.type == "ARMATURE":
                mod.object = arm_obj

    bpy.context.view_layer.update()


def purge_unused_datablocks() -> None:
    # Remove all actions so exports contain pure clean bind pose without stale NLA clips
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    bpy.ops.outliner.orphans_purge(do_local_ids=True, do_linked_ids=True, do_recursive=True)


def extract_standalone_gun(source_blend_path: str) -> None:
    """Load source blend, isolate Miyu's rifle & sling rig at 1.0 m scale, and export .blend + .glb."""
    print("\n=== STEP 1: EXTRACTING STANDALONE GUN ===")
    bpy.ops.wm.open_mainfile(filepath=source_blend_path)
    rebuild_gltf_principled_materials()

    arm_obj = bpy.data.objects["MIyu"]
    wp_obj = bpy.data.objects["weapon"]

    clear_all_animation_and_reset_pose(arm_obj)
    strip_outline_shell_and_solidify(wp_obj)

    # Remove all objects except MIyu armature and weapon mesh
    keep_objs = {arm_obj, wp_obj}
    for obj in list(bpy.data.objects):
        if obj not in keep_objs:
            bpy.data.objects.remove(obj, do_unlink=True)

    # Rename cleanly for standalone weapon asset
    arm_obj.name = "Miyu_Rifle_Rig"
    arm_obj.data.name = "Miyu_Rifle_Rig"
    wp_obj.name = "Miyu_Rifle"
    wp_obj.data.name = "Miyu_Rifle"

    # Keep ONLY Weapon_Root and Wp_Band.01..09 in the weapon armature
    focus_only(arm_obj)
    bpy.ops.object.mode_set(mode="EDIT")
    for eb in list(arm_obj.data.edit_bones):
        if eb.name not in WEAPON_BONE_NAMES:
            arm_obj.data.edit_bones.remove(eb)
        elif eb.name == "Weapon_Root":
            eb.parent = None
    bpy.ops.object.mode_set(mode="OBJECT")

    # Normalize weapon rig & mesh to true 1.0 meter scale
    normalize_armature_and_children_to_meters(arm_obj, [wp_obj])
    purge_unused_datablocks()

    # Verify weapon bounds in meters
    pts = [wp_obj.matrix_world @ v.co for v in wp_obj.data.vertices]
    mn = Vector((min(p.x for p in pts), min(p.y for p in pts), min(p.z for p in pts)))
    mx = Vector((max(p.x for p in pts), max(p.y for p in pts), max(p.z for p in pts)))
    print(
        f"Standalone Gun 'Miyu_Rifle': verts={len(wp_obj.data.vertices)} polys={len(wp_obj.data.polygons)} "
        f"bones={len(arm_obj.data.bones)} size_m=({(mx-mn).x:.4f}, {(mx-mn).y:.4f}, {(mx-mn).z:.4f})"
    )

    blend_out = os.path.join(WEAPON_BLEND_DIR, "miyu_rifle.blend")
    glb_out = os.path.join(WEAPON_MODEL_DIR, "miyu_rifle.glb")

    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=blend_out)
    if os.path.exists(blend_out + "1"):
        os.remove(blend_out + "1")
    bpy.ops.export_scene.gltf(
        filepath=glb_out,
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_animations=False,
        export_skins=True,
        export_morph=False,
        export_normals=True,
    )
    print(f"Saved gun: {blend_out} & {glb_out}")


def align_bone_direction_world(
    arm_obj: bpy.types.Object,
    bone_name: str,
    target_dir_arm_space: Vector,
) -> None:
    """
    Rotate pose bone `bone_name` around its current head using the shortest-arc rotation
    so its head->tail direction in armature space equals `target_dir_arm_space`.
    """
    bpy.context.view_layer.update()
    pb = arm_obj.pose.bones[bone_name]
    cur_dir = (pb.tail - pb.head).normalized()
    tgt_dir = target_dir_arm_space.normalized()

    rot_delta_arm = cur_dir.rotation_difference(tgt_dir).to_matrix().to_4x4()
    head_pos = pb.head.copy()
    pivot_xform = Matrix.Translation(head_pos) @ rot_delta_arm @ Matrix.Translation(-head_pos)
    pb.matrix = pivot_xform @ pb.matrix
    bpy.context.view_layer.update()


def rotate_bone_axis_angle_arm_space(
    arm_obj: bpy.types.Object,
    bone_name: str,
    axis_arm_space: Vector,
    angle_rad: float,
) -> None:
    """Rotate pose bone around an axis in armature space passing through pb.head."""
    bpy.context.view_layer.update()
    pb = arm_obj.pose.bones[bone_name]
    rot_mat = Quaternion(axis_arm_space.normalized(), angle_rad).to_matrix().to_4x4()
    head_pos = pb.head.copy()
    pivot_xform = Matrix.Translation(head_pos) @ rot_mat @ Matrix.Translation(-head_pos)
    pb.matrix = pivot_xform @ pb.matrix
    bpy.context.view_layer.update()


def pose_character_into_true_tpose(arm_obj: bpy.types.Object) -> None:
    """
    Pose Miyu from her ~41 deg A-pose rest state into an exact symmetrical horizontal T-pose:
      - Halo lifted from floor (0,0,0) to its canonical position centered above Head.
      - Clavicles (Shoulder_L/R) gently elevated +4.5 deg for smooth deltoid/collar transition.
      - UpperArm_L/R, LowerArm_L/R (carrying Shelves_L/R coat sleeves), and Hand_L/R aligned
        straight along +X (Left) and -X (Right) at 0.00 deg elevation and 0.00 deg yaw,
        palms flat downward (-Z), thumbs forward (-Y), fingers level horizontally.
    """
    # 1. Place Halo in its canonical upright bind position above Head (centered on X = 0)
    pb_halo = arm_obj.pose.bones["Halo"]
    pb_halo.location = Vector((0.0, -167.417, 3.455))
    pb_halo.rotation_quaternion = Quaternion((0.993629, -0.112700, 0.0, 0.0)).normalized()
    bpy.context.view_layer.update()

    # 2. Symmetrical T-pose for Left (+X) and Right (-X) arms
    for side, sign_x in (("L", 1.0), ("R", -1.0)):
        out_dir = Vector((sign_x, 0.0, 0.0))

        # Slight natural clavicle elevation (+4.5 deg upward around +/-Y) so sailor collar &
        # tactical shoulder straps transition smoothly without deltoid pinching.
        # For Left (+X), rotating around -Y lifts +X toward +Z; for Right (-X), +Y lifts -X toward +Z.
        clavicle_lift_axis = Vector((0.0, -sign_x, 0.0))
        rotate_bone_axis_angle_arm_space(
            arm_obj, f"Shoulder_{side}", clavicle_lift_axis, math.radians(4.5)
        )

        # Align UpperArm straight out horizontally along (+/-1, 0, 0)
        align_bone_direction_world(arm_obj, f"UpperArm_{side}", out_dir)

        # Align LowerArm straight out horizontally along (+/-1, 0, 0)
        # Note: Shelves_{side} (coat cuff) is a child of LowerArm_{side} and rides cleanly with it!
        align_bone_direction_world(arm_obj, f"LowerArm_{side}", out_dir)

        # Align Shelves_{side} cleanly along (+/-1, 0, 0) as well (0.12 deg residual)
        align_bone_direction_world(arm_obj, f"Shelves_{side}", out_dir)

        # Align Hand straight out horizontally along (+/-1, 0, 0)
        align_bone_direction_world(arm_obj, f"Hand_{side}", out_dir)

        # Level fingers horizontally (0 deg elevation) while preserving their natural anatomical fan yaw!
        for finger in ("Index", "Middle", "Ring", "Little"):
            for seg in ("Proximal", "Intermediate", "Distal"):
                bname = f"{finger}_{seg}_{side}"
                pb = arm_obj.pose.bones[bname]
                cur = (pb.tail - pb.head).normalized()
                horiz = Vector((cur.x, cur.y, 0.0))
                if horiz.length > 1e-5:
                    align_bone_direction_world(arm_obj, bname, horiz.normalized())

        # Level thumb slightly (keep subtle -8 deg natural downward thumb relaxation below palm plane)
        for seg in ("Proximal", "Intermediate", "Distal"):
            bname = f"Thumb_{seg}_{side}"
            pb = arm_obj.pose.bones[bname]
            cur = (pb.tail - pb.head).normalized()
            xy_len = math.hypot(cur.x, cur.y)
            target_z = -xy_len * math.tan(math.radians(8.0))
            tgt = Vector((cur.x, cur.y, target_z)).normalized()
            align_bone_direction_world(arm_obj, bname, tgt)


def build_tpose_character(source_blend_path: str) -> None:
    """Load source blend, remove gun/props, pose & apply true T-pose rest pose, normalize to meters, and export."""
    print("\n=== STEP 2: BUILDING TRUE T-POSE CHARACTER ===")
    bpy.ops.wm.open_mainfile(filepath=source_blend_path)
    rebuild_gltf_principled_materials()

    arm_obj = bpy.data.objects["MIyu"]
    clear_all_animation_and_reset_pose(arm_obj)

    char_meshes = [bpy.data.objects[name] for name in CHARACTER_MESH_NAMES]
    keep_objs = {arm_obj} | set(char_meshes)

    # Remove weapon, GarbageBox, Garbage armature, water_Bottle, Ground, Cameras, Lights, LBS Empties
    for obj in list(bpy.data.objects):
        if obj not in keep_objs:
            bpy.data.objects.remove(obj, do_unlink=True)

    # Rename 'Halo' mesh object to lowercase 'halo' (matching 'head', 'body', 'hair')
    # so glTF node names never collide with the 'Halo' bone in Skeleton3D.
    halo_mesh_obj = bpy.data.objects.get("Halo")
    if halo_mesh_obj is not None and halo_mesh_obj.type == "MESH":
        halo_mesh_obj.name = "halo"
        halo_mesh_obj.data.name = "halo"

    # Strip LBS Solidify Outline modifiers & baked head outline shell
    for m_obj in char_meshes:
        strip_outline_shell_and_solidify(m_obj)
        # Also remove unused weapon/bottle vertex groups from character meshes
        for vg in list(m_obj.vertex_groups):
            if vg.name in WEAPON_BONE_NAMES or vg.name in BOTTLE_BONE_NAMES:
                m_obj.vertex_groups.remove(vg)

    # Remove weapon & bottle bones from character armature
    focus_only(arm_obj)
    bpy.ops.object.mode_set(mode="EDIT")
    for eb in list(arm_obj.data.edit_bones):
        if eb.name in WEAPON_BONE_NAMES or eb.name in BOTTLE_BONE_NAMES:
            arm_obj.data.edit_bones.remove(eb)
    bpy.ops.object.mode_set(mode="OBJECT")

    # Pose character into exact T-pose + lift Halo above Head
    pose_character_into_true_tpose(arm_obj)

    # Bake evaluated armature deformation into every character mesh (preserving custom normals & 29 shape keys)
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    for m_obj in char_meshes:
        apply_evaluated_deformation_to_base_mesh(m_obj, dg)

    # Apply the T-pose as the true Rest Pose of the armature
    focus_only(arm_obj)
    bpy.ops.object.mode_set(mode="POSE")
    bpy.ops.pose.armature_apply(selected=False)
    bpy.ops.object.mode_set(mode="OBJECT")

    # Rename armature cleanly and normalize all transforms to unit meters (1, 1, 1)
    arm_obj.name = "Miyu_Armature"
    arm_obj.data.name = "Miyu_Armature"
    normalize_armature_and_children_to_meters(arm_obj, char_meshes)
    purge_unused_datablocks()

    # Verify T-pose rest bone vectors & symmetry in meters
    print("--- Verified T-Pose Rest Bone Vectors (Meters) ---")
    for side, expected_x in (("L", 1.0), ("R", -1.0)):
        for prefix in ("Shoulder", "UpperArm", "LowerArm", "Shelves", "Hand", "Middle_Proximal"):
            b = arm_obj.data.bones[f"{prefix}_{side}"]
            v = b.tail_local - b.head_local
            u = v.normalized()
            elev = math.degrees(math.atan2(u.z, abs(u.x)))
            yaw = math.degrees(math.atan2(u.y, abs(u.x)))
            print(
                f"  {b.name:20s}: head=({b.head_local.x:7.4f},{b.head_local.y:7.4f},{b.head_local.z:7.4f}) "
                f"tail=({b.tail_local.x:7.4f},{b.tail_local.y:7.4f},{b.tail_local.z:7.4f}) "
                f"elev={elev:6.2f} deg yaw={yaw:6.2f} deg"
            )
            if prefix in ("UpperArm", "LowerArm", "Hand"):
                assert abs(u.x - expected_x) < 1e-4 and abs(elev) < 0.05 and abs(yaw) < 0.05, (
                    f"T-pose alignment error on {b.name}: dir={tuple(u)}"
                )

    halo_b = arm_obj.data.bones["Halo"]
    head_obj = bpy.data.objects["head"]
    sk_count = len(head_obj.data.shape_keys.key_blocks) if head_obj.data.shape_keys else 0
    print(
        f"  Halo rest_head=({halo_b.head_local.x:.4f}, {halo_b.head_local.y:.4f}, {halo_b.head_local.z:.4f}), "
        f"head shape_keys={sk_count}, total_bones={len(arm_obj.data.bones)}"
    )
    assert halo_b.head_local.z > 1.55, f"Halo rest_head z too low: {halo_b.head_local.z}"
    assert sk_count == 29, f"Expected 29 facial shape keys on head, got {sk_count}"

    blend_out = os.path.join(CHAR_BLEND_DIR, "miyu_tpose.blend")
    glb_out = os.path.join(CHAR_MODEL_DIR, "miyu_tpose.glb")

    bpy.ops.file.pack_all()
    bpy.ops.wm.save_as_mainfile(filepath=blend_out)
    if os.path.exists(blend_out + "1"):
        os.remove(blend_out + "1")
    bpy.ops.export_scene.gltf(
        filepath=glb_out,
        export_format="GLB",
        export_yup=True,
        export_apply=False,
        export_animations=False,
        export_skins=True,
        export_morph=True,
        export_normals=True,
    )
    print(f"Saved T-pose character: {blend_out} & {glb_out}")


def main() -> None:
    source_blend = unpack_archive()
    extract_standalone_gun(source_blend)
    build_tpose_character(source_blend)
    shutil.rmtree(TMP_UNPACK_DIR, ignore_errors=True)
    print("\nALL MIYU CHARACTER & GUN PROCESSING COMPLETE.")


if __name__ == "__main__":
    main()
