class_name OpenWorldBuilder
extends Node3D

const LAYOUT_JSON_PATH := "res://assets/models/terrain/terrain_layout.json"
const HEIGHT16_TEX_PATH := "res://assets/textures/terrain/terrain_height16.png"
const SPLATMAP_TEX_PATH := "res://assets/textures/terrain/terrain_splatmap.png"
const TERRAIN_GLB_PATH := "res://assets/models/terrain/terrain_chunk.glb"

const TREE_GLBS := {
	"oak": "res://assets/models/trees/tree_ancient_oak.glb",
	"birch": "res://assets/models/trees/tree_silver_birch.glb",
	"pine": "res://assets/models/trees/tree_highland_pine.glb",
}

const BUSH_GLBS := {
	"lush_shrub": "res://assets/models/bushes/bush_lush_shrub.glb",
	"wildrose": "res://assets/models/bushes/bush_wildrose.glb",
	"fern_thicket": "res://assets/models/bushes/bush_fern_thicket.glb",
}

const ROCK_GLBS := {
	"cliff_outcrop": "res://assets/models/rocks/cliff_outcrop.glb",
	"mossy_boulder": "res://assets/models/rocks/mossy_boulder.glb",
	"trail_stones": "res://assets/models/rocks/trail_stones.glb",
}

const GRASS_GLBS := {
	"lush": "res://assets/models/grass/grass_tuft_lush.glb",
	"tall": "res://assets/models/grass/grass_tuft_tall.glb",
	"wildflower": "res://assets/models/grass/grass_wildflower_patch.glb",
}

@export var target_grass_candidates: int = 44000

var world_size: float = 240.0
var half_size: float = 120.0
var height_min: float = 0.0
var height_max: float = 50.0
var layout_data: Dictionary = {}
var materials: HandpaintedMaterials
## World-space origins of every placed grass/wildflower tuft (used by tests & gameplay queries).
var grass_positions: PackedVector3Array = PackedVector3Array()

var _height_img: Image
var _splat_img: Image
var _is_built: bool = false


func build_world() -> void:
	if _is_built:
		return
	materials = HandpaintedMaterials.new()
	_load_terrain_metadata()
	_build_terrain_mesh_and_collision()
	_build_rock_outcrops()
	_build_trees_and_colliders()
	_build_bushes()
	_build_grass_and_wildflowers()
	_is_built = true


func get_cameras() -> Array:
	if layout_data.has("cameras"):
		return layout_data["cameras"]
	return []


func sample_height(wx: float, wz: float) -> float:
	if _height_img == null:
		return 0.0
	var w := _height_img.get_width()
	var h := _height_img.get_height()
	var u := clampf((wx + half_size) / world_size, 0.0, 1.0) * float(w - 1)
	var v := clampf((wz + half_size) / world_size, 0.0, 1.0) * float(h - 1)
	var x0 := mini(int(floor(u)), w - 2)
	var z0 := mini(int(floor(v)), h - 2)
	var tx := u - float(x0)
	var tz := v - float(z0)

	var h00 := _decode_h16(_height_img.get_pixel(x0, z0))
	var h10 := _decode_h16(_height_img.get_pixel(x0 + 1, z0))
	var h01 := _decode_h16(_height_img.get_pixel(x0, z0 + 1))
	var h11 := _decode_h16(_height_img.get_pixel(x0 + 1, z0 + 1))

	var hx0 := lerpf(h00, h10, tx)
	var hx1 := lerpf(h01, h11, tx)
	return lerpf(hx0, hx1, tz)


func sample_normal(wx: float, wz: float) -> Vector3:
	var eps := 0.65
	var h_l := sample_height(wx - eps, wz)
	var h_r := sample_height(wx + eps, wz)
	var h_d := sample_height(wx, wz - eps)
	var h_u := sample_height(wx, wz + eps)
	return Vector3(h_l - h_r, 2.0 * eps, h_d - h_u).normalized()


func sample_splat(wx: float, wz: float) -> Color:
	if _splat_img == null:
		return Color(1.0, 0.0, 0.0, 0.0)
	var w := _splat_img.get_width()
	var h := _splat_img.get_height()
	var ix := clampi(int(round(((wx + half_size) / world_size) * float(w - 1))), 0, w - 1)
	var iz := clampi(int(round(((wz + half_size) / world_size) * float(h - 1))), 0, h - 1)
	return _splat_img.get_pixel(ix, iz)


func _load_terrain_metadata() -> void:
	var json_text := FileAccess.get_file_as_string(LAYOUT_JSON_PATH)
	var parsed: Variant = JSON.parse_string(json_text)
	if parsed is Dictionary:
		layout_data = parsed
		world_size = float(layout_data.get("world_size", 240.0))
		half_size = world_size * 0.5
		height_min = float(layout_data.get("height_min", 0.0))
		height_max = float(layout_data.get("height_max", 50.0))

	var h_tex := load(HEIGHT16_TEX_PATH) as Texture2D
	if h_tex != null:
		_height_img = h_tex.get_image()
	var s_tex := load(SPLATMAP_TEX_PATH) as Texture2D
	if s_tex != null:
		_splat_img = s_tex.get_image()


func _decode_h16(c: Color) -> float:
	var hi := roundf(c.r * 255.0)
	var lo := roundf(c.g * 255.0)
	var norm := (hi * 256.0 + lo) / 65535.0
	return lerpf(height_min, height_max, norm)


func _build_terrain_mesh_and_collision() -> void:
	var terrain_mesh := materials.load_styled_mesh(TERRAIN_GLB_PATH, "terrain")
	var mi := MeshInstance3D.new()
	mi.name = "TerrainMesh"
	mi.mesh = terrain_mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)

	var body := StaticBody3D.new()
	body.name = "TerrainStaticBody"
	var col := CollisionShape3D.new()
	col.name = "TerrainCollision"
	col.shape = terrain_mesh.create_trimesh_shape()
	body.add_child(col)
	mi.add_child(body)


func _build_rock_outcrops() -> void:
	var rocks_root := Node3D.new()
	rocks_root.name = "Rocks"
	add_child(rocks_root)

	var rock_entries: Array = layout_data.get("rocks", [])
	var grouped := {"cliff_outcrop": [], "mossy_boulder": [], "trail_stones": []}
	for entry in rock_entries:
		var kind := String(entry.get("kind", "mossy_boulder"))
		if grouped.has(kind):
			grouped[kind].append(entry)

	var rock_body := StaticBody3D.new()
	rock_body.name = "RockColliders"
	rocks_root.add_child(rock_body)

	for kind in grouped.keys():
		var items: Array = grouped[kind]
		if items.is_empty():
			continue
		var mesh := materials.load_styled_mesh(ROCK_GLBS[kind], "rock")
		var mmi := _create_multimesh_group("Rocks_" + kind, mesh, items.size(), 180.0)
		rocks_root.add_child(mmi)

		for i in range(items.size()):
			var item: Dictionary = items[i]
			var xform := _entry_to_transform(item)
			mmi.multimesh.set_instance_transform(i, xform)

			var sphere := SphereShape3D.new()
			sphere.radius = 0.95 * float(item.get("scale", 1.0))
			var cshape := CollisionShape3D.new()
			cshape.shape = sphere
			cshape.position = xform.origin + Vector3(0.0, sphere.radius * 0.55, 0.0)
			rock_body.add_child(cshape)


func _build_trees_and_colliders() -> void:
	var trees_root := Node3D.new()
	trees_root.name = "Trees"
	add_child(trees_root)

	var tree_entries: Array = layout_data.get("trees", [])
	var grouped := {"oak": [], "birch": [], "pine": []}
	for entry in tree_entries:
		var sp := String(entry.get("species", "oak"))
		if grouped.has(sp):
			grouped[sp].append(entry)

	var trunk_body := StaticBody3D.new()
	trunk_body.name = "TreeTrunkColliders"
	trees_root.add_child(trunk_body)

	for sp in grouped.keys():
		var items: Array = grouped[sp]
		if items.is_empty():
			continue
		var mesh := materials.load_styled_mesh(TREE_GLBS[sp], "tree")
		var mmi := _create_multimesh_group("Trees_" + sp, mesh, items.size(), 240.0)
		trees_root.add_child(mmi)

		var trunk_r := 0.55 if sp == "oak" else (0.38 if sp == "pine" else 0.30)
		for i in range(items.size()):
			var item: Dictionary = items[i]
			var xform := _entry_to_transform(item)
			mmi.multimesh.set_instance_transform(i, xform)

			var cyl := CylinderShape3D.new()
			var sc := float(item.get("scale", 1.0))
			cyl.radius = trunk_r * sc
			cyl.height = 4.5 * sc
			var cshape := CollisionShape3D.new()
			cshape.shape = cyl
			cshape.position = xform.origin + Vector3(0.0, cyl.height * 0.5, 0.0)
			trunk_body.add_child(cshape)


func _build_bushes() -> void:
	var bushes_root := Node3D.new()
	bushes_root.name = "Bushes"
	add_child(bushes_root)

	var bush_entries: Array = layout_data.get("bushes", [])
	var grouped := {"lush_shrub": [], "wildrose": [], "fern_thicket": []}
	for entry in bush_entries:
		var sp := String(entry.get("species", "lush_shrub"))
		if grouped.has(sp):
			grouped[sp].append(entry)

	for sp in grouped.keys():
		var items: Array = grouped[sp]
		if items.is_empty():
			continue
		var mesh := materials.load_styled_mesh(BUSH_GLBS[sp], "bush")
		var mmi := _create_multimesh_group("Bushes_" + sp, mesh, items.size(), 150.0)
		bushes_root.add_child(mmi)

		for i in range(items.size()):
			var xform := _entry_to_transform(items[i])
			mmi.multimesh.set_instance_transform(i, xform)


func _build_grass_and_wildflowers() -> void:
	var grass_root := Node3D.new()
	grass_root.name = "Grass"
	add_child(grass_root)

	var rng := RandomNumberGenerator.new()
	rng.seed = 987654321

	var noise := FastNoiseLite.new()
	noise.seed = 13579
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.045

	var flower_noise := FastNoiseLite.new()
	flower_noise.seed = 24680
	flower_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	flower_noise.frequency = 0.068

	var lush_xforms: Array[Transform3D] = []
	var tall_xforms: Array[Transform3D] = []
	var flower_xforms: Array[Transform3D] = []

	for _i in range(target_grass_candidates):
		# Concentrate 68% of tufts in the scenic central 140m x 150m valley & knoll,
		# and 32% across the broader 212m x 212m open-world meadows!
		var wx: float
		var wz: float
		if rng.randf() < 0.68:
			wx = rng.randf_range(-62.0, 62.0)
			wz = rng.randf_range(-62.0, 82.0)
		else:
			wx = rng.randf_range(-106.0, 106.0)
			wz = rng.randf_range(-102.0, 104.0)

		var splat := sample_splat(wx, wz)
		var grass_w := splat.r
		var dirt_w := splat.g
		var rock_w := splat.b
		var moss_w := splat.a

		# Keep dirt trail & steep rock cliffs clean!
		if dirt_w > 0.34 or rock_w > 0.32 or (grass_w + moss_w) < 0.42:
			continue

		var clump := noise.get_noise_2d(wx, wz) * 0.5 + 0.5
		if rng.randf() > (0.32 + 0.85 * clump) * (grass_w + moss_w * 0.7):
			continue

		var wy := sample_height(wx, wz)
		var nrm := sample_normal(wx, wz)
		if nrm.y < 0.78:
			continue

		# Align tuft softly (45%) toward terrain slope normal so hills read cleanly
		var up_dir := Vector3.UP.lerp(nrm, 0.45).normalized()
		var yaw := rng.randf_range(0.0, TAU)
		var sc := rng.randf_range(0.88, 1.38) * (0.82 + 0.36 * clump)
		if dirt_w > 0.12:
			sc *= 0.72

		var basis := _aligned_basis(up_dir, yaw).scaled(Vector3(sc, sc, sc))
		var xform := Transform3D(basis, Vector3(wx, wy - 0.02, wz))
		grass_positions.append(xform.origin)

		var f_patch := flower_noise.get_noise_2d(wx, wz)
		var near_showcase := Vector2(wx + 4.0, wz - 36.2).length() < 5.5
		if (
			(near_showcase and rng.randf() < 0.48)
			or (f_patch > 0.18 and rng.randf() < 0.38 and dirt_w < 0.18)
		):
			flower_xforms.append(xform)
		elif clump > 0.58 and rng.randf() < 0.32:
			tall_xforms.append(xform)
		else:
			lush_xforms.append(xform)

	_populate_grass_layer(grass_root, "Grass_LushMeadow", GRASS_GLBS["lush"], lush_xforms, false)
	_populate_grass_layer(grass_root, "Grass_TallFescue", GRASS_GLBS["tall"], tall_xforms, false)
	_populate_grass_layer(
		grass_root, "Grass_Wildflowers", GRASS_GLBS["wildflower"], flower_xforms, false
	)


func _populate_grass_layer(
	parent: Node3D,
	layer_name: String,
	glb_path: String,
	xforms: Array[Transform3D],
	cast_shadows: bool
) -> void:
	if xforms.is_empty():
		return
	var mesh := materials.load_styled_mesh(glb_path, "grass")
	var mmi := _create_multimesh_group(layer_name, mesh, xforms.size(), 115.0)
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shadows
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	parent.add_child(mmi)
	for i in range(xforms.size()):
		mmi.multimesh.set_instance_transform(i, xforms[i])


func _create_multimesh_group(
	node_name: String, mesh: ArrayMesh, count: int, vis_end: float
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = count

	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.visibility_range_end = vis_end
	mmi.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return mmi


func _entry_to_transform(entry: Dictionary) -> Transform3D:
	var p: Array = entry.get("pos", [0.0, 0.0, 0.0])
	var sc := float(entry.get("scale", 1.0))
	var rot_y := float(entry.get("rot_y", 0.0))
	var basis := Basis(Vector3.UP, rot_y).scaled(Vector3(sc, sc, sc))
	return Transform3D(basis, Vector3(float(p[0]), float(p[1]), float(p[2])))


func _aligned_basis(up_vec: Vector3, yaw: float) -> Basis:
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var right := fwd.cross(up_vec).normalized()
	if right.length_squared() < 1e-5:
		right = Vector3.RIGHT
	var ortho_fwd := up_vec.cross(right).normalized()
	return Basis(right, up_vec, ortho_fwd)
