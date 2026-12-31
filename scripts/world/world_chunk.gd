class_name WorldChunk
extends Node3D

## Self-contained 48m x 48m streaming world tile with distance LODs and scoped physics.

const LAYER_TERRAIN := 1
const LAYER_OBSTACLES := 2
const LAYER_TREES := 16
const LAYER_FOLIAGE := 32

var chunk_coord: Vector2i = Vector2i.ZERO
var center_world: Vector3 = Vector3.ZERO
var tree_count: int = 0
var bush_count: int = 0
var rock_count: int = 0
var grass_count: int = 0
var has_water: bool = false

var _terrain_mi: MeshInstance3D
var _water_mi: MeshInstance3D
var _terrain_lods: Array[ArrayMesh] = []
var _terrain_lod: int = -1
var _terrain_body: StaticBody3D
var _obstacle_body: StaticBody3D
var _tree_body: StaticBody3D
var _foliage_body: StaticBody3D
var _bush_canopies: Array[Vector3] = []
var _tree_mmis: Array[Dictionary] = []
var _bush_mmis: Array[Dictionary] = []
var _rock_mmis: Array[Dictionary] = []
var _grass_mmis: Array[Dictionary] = []
var _physics_enabled: bool = true


func build(
	coord: Vector2i,
	gen: WorldGenerator,
	assets: Dictionary,
	terrain_mat: Material,
	water_mat: Material,
	terrain_phys: PhysicsMaterial,
	obstacle_phys: PhysicsMaterial
) -> void:
	chunk_coord = coord
	name = "Chunk_%d_%d" % [coord.x, coord.y]
	var ox := float(coord.x) * WorldGenerator.CHUNK_SIZE
	var oz := float(coord.y) * WorldGenerator.CHUNK_SIZE
	var half := WorldGenerator.CHUNK_SIZE * 0.5
	position = Vector3(ox, 0.0, oz)

	# 1. Seamless LOD terrain mesh + HeightMapShape3D collider.
	var tdata := TerrainChunkBuilder.build_terrain_lods(gen, coord.x, coord.y, terrain_mat)
	_terrain_lods = tdata["lods"]
	center_world = Vector3(ox + half, float(tdata["center_y"]), oz + half)

	_terrain_mi = MeshInstance3D.new()
	_terrain_mi.name = "Terrain"
	_terrain_mi.mesh = _terrain_lods[0]
	_terrain_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_terrain_mi)

	# 1b. Optional chunk ocean/lake/river surface mesh (zero overhead on dry highland chunks).
	var w_mesh := WaterChunkBuilder.build_water_mesh(gen, coord.x, coord.y, water_mat)
	if w_mesh != null:
		has_water = true
		_water_mi = MeshInstance3D.new()
		_water_mi.name = "Water"
		_water_mi.mesh = w_mesh
		_water_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_water_mi)

	_terrain_body = StaticBody3D.new()
	_terrain_body.name = "TerrainBody"
	_terrain_body.collision_layer = LAYER_TERRAIN
	_terrain_body.collision_mask = 0
	_terrain_body.physics_material_override = terrain_phys
	var tcol := CollisionShape3D.new()
	tcol.shape = tdata["heightmap"]
	var step := float(tdata["step"])
	tcol.position = Vector3(half, 0.0, half)
	tcol.scale = Vector3(step, 1.0, step)
	_terrain_body.add_child(tcol)
	add_child(_terrain_body)

	# 2. Deterministic props & grass.
	var props := gen.generate_chunk_props(coord.x, coord.y)
	_obstacle_body = StaticBody3D.new()
	_obstacle_body.name = "ObstacleBody"
	_obstacle_body.collision_layer = LAYER_OBSTACLES
	_obstacle_body.collision_mask = 0
	_obstacle_body.physics_material_override = obstacle_phys
	add_child(_obstacle_body)

	# Keep smooth tree trunks on their own layer so player collides cleanly without wall-climbing trees.
	_tree_body = StaticBody3D.new()
	_tree_body.name = "TreeBody"
	_tree_body.collision_layer = LAYER_TREES
	_tree_body.collision_mask = 0
	_tree_body.physics_material_override = obstacle_phys
	add_child(_tree_body)

	# Low woody shrub stem cores block dead-center clipping without popping camera or triggering climbs.
	_foliage_body = StaticBody3D.new()
	_foliage_body.name = "FoliageBody"
	_foliage_body.collision_layer = LAYER_FOLIAGE
	_foliage_body.collision_mask = 0
	_foliage_body.physics_material_override = obstacle_phys
	add_child(_foliage_body)

	var local_shift := Vector3(-ox, 0.0, -oz)
	_build_trees(props["trees"], assets["tree_lods"], assets["tree_shapes"], local_shift)
	_build_rocks(props["rocks"], assets["rock_lods"], assets["rock_shapes"], local_shift)
	_build_bushes(props["bushes"], assets["bush_lods"], assets["bush_shapes"], local_shift)
	_build_grass(props["grass"], assets["grass_lods"], local_shift)


func overlaps_bush_canopy(world_pos: Vector3) -> bool:
	for c in _bush_canopies:
		var dx := world_pos.x - c.x
		var dz := world_pos.z - c.y
		if dx * dx + dz * dz < c.z * c.z:
			return true
	return false


func update_lod(focus_pos: Vector3, max_chunk_dist: int, focus_chunk: Vector2i) -> void:
	var d := Vector2(focus_pos.x - center_world.x, focus_pos.z - center_world.z).length()
	var cheb := maxi(absi(chunk_coord.x - focus_chunk.x), absi(chunk_coord.y - focus_chunk.y))

	# Enable collision bodies only within 2 chunks (96m) around the player.
	var want_phys := cheb <= mini(2, max_chunk_dist)
	if want_phys != _physics_enabled:
		_physics_enabled = want_phys
		var t_layer := LAYER_TERRAIN if want_phys else 0
		var o_layer := LAYER_OBSTACLES if want_phys else 0
		var tr_layer := LAYER_TREES if want_phys else 0
		var f_layer := LAYER_FOLIAGE if want_phys else 0
		_terrain_body.collision_layer = t_layer
		_obstacle_body.collision_layer = o_layer
		_tree_body.collision_layer = tr_layer
		_foliage_body.collision_layer = f_layer

	# Terrain LOD: 0 <= 44m, 1 <= 80m, 2 beyond.
	var t_lod := 0 if d < 44.0 else (1 if d < 80.0 else 2)
	if t_lod != _terrain_lod:
		_terrain_lod = t_lod
		_terrain_mi.mesh = _terrain_lods[t_lod]

	# Trees: LOD0 <= 24m, LOD1 <= 52m, LOD2 far; dynamic shadows on inner ring (<= 34m).
	var tree_lod := 0 if d < 24.0 else (1 if d < 52.0 else 2)
	var tree_shd := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if d < 34.0
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	for entry in _tree_mmis:
		var mmi: MultiMeshInstance3D = entry["mmi"]
		if int(entry["lod"]) != tree_lod:
			mmi.multimesh.mesh = (entry["lods"] as Array[ArrayMesh])[tree_lod]
			entry["lod"] = tree_lod
		mmi.cast_shadow = tree_shd

	# Rocks: LOD0 <= 36m, LOD1 <= 92m, shadows within 34m.
	var rock_vis := d < 92.0
	var rock_lod := 0 if d < 36.0 else 1
	var rock_shd := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if d < 34.0
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	for entry in _rock_mmis:
		var r_mmi: MultiMeshInstance3D = entry["mmi"]
		r_mmi.visible = rock_vis
		if rock_vis and int(entry["lod"]) != rock_lod:
			r_mmi.multimesh.mesh = (entry["lods"] as Array[ArrayMesh])[rock_lod]
			entry["lod"] = rock_lod
		r_mmi.cast_shadow = rock_shd

	# Bushes: visible within 58m, LOD1 past 24m.
	var bush_vis := d < 58.0
	var bush_lod := 0 if d < 24.0 else 1
	for entry in _bush_mmis:
		var mmi: MultiMeshInstance3D = entry["mmi"]
		mmi.visible = bush_vis
		if bush_vis and int(entry["lod"]) != bush_lod:
			mmi.multimesh.mesh = (entry["lods"] as Array[ArrayMesh])[bush_lod]
			entry["lod"] = bush_lod

	# Grass: crisp 3-LOD meadow near player, hidden smoothly past 40m where painted ground matches.
	var grass_vis := d < 40.0
	var grass_lod := 0 if d < 16.0 else (1 if d < 28.0 else 2)
	for entry in _grass_mmis:
		var mmi: MultiMeshInstance3D = entry["mmi"]
		mmi.visible = grass_vis
		if grass_vis and int(entry["lod"]) != grass_lod:
			mmi.multimesh.mesh = (entry["lods"] as Array[ArrayMesh])[grass_lod]
			entry["lod"] = grass_lod


func _build_trees(
	grouped: Dictionary, tree_lods: Dictionary, tree_shapes: Dictionary, shift: Vector3
) -> void:
	for sp in grouped.keys():
		var xforms: Array[Transform3D] = grouped[sp]
		if xforms.is_empty():
			continue
		tree_count += xforms.size()
		var lods: Array[ArrayMesh] = tree_lods[sp]
		var mmi := _make_mmi("Trees_" + String(sp), lods[0], xforms, shift, true)
		add_child(mmi)
		_tree_mmis.append({"mmi": mmi, "lods": lods, "lod": 0})

		var trunk_shape: Shape3D = tree_shapes.get(sp, null)
		if trunk_shape == null:
			continue
		for xf in xforms:
			var cs := CollisionShape3D.new()
			cs.shape = trunk_shape
			cs.transform = Transform3D(xf.basis, xf.origin + shift)
			_tree_body.add_child(cs)


func _build_rocks(
	grouped: Dictionary, rock_lods: Dictionary, rock_shapes: Dictionary, shift: Vector3
) -> void:
	for kind in grouped.keys():
		var xforms: Array[Transform3D] = grouped[kind]
		if xforms.is_empty():
			continue
		rock_count += xforms.size()
		var lods: Array[ArrayMesh] = rock_lods[kind]
		var mmi := _make_mmi("Rocks_" + String(kind), lods[0], xforms, shift, true)
		add_child(mmi)
		_rock_mmis.append({"mmi": mmi, "lods": lods, "lod": 0})

		var shape: Shape3D = rock_shapes[kind]
		for xf in xforms:
			var cs := CollisionShape3D.new()
			cs.shape = shape
			cs.transform = Transform3D(xf.basis, xf.origin + shift)
			_obstacle_body.add_child(cs)


func _build_bushes(
	grouped: Dictionary, bush_lods: Dictionary, bush_shapes: Dictionary, shift: Vector3
) -> void:
	for sp in grouped.keys():
		var xforms: Array[Transform3D] = grouped[sp]
		if xforms.is_empty():
			continue
		bush_count += xforms.size()
		var lods: Array[ArrayMesh] = bush_lods[sp]
		var mmi := _make_mmi("Bushes_" + String(sp), lods[0], xforms, shift, false)
		add_child(mmi)
		_bush_mmis.append({"mmi": mmi, "lods": lods, "lod": 0})

		var core_shape: CapsuleShape3D = bush_shapes.get(sp, null)
		for xf in xforms:
			var sc := xf.basis.get_scale().x
			_bush_canopies.append(Vector3(xf.origin.x, xf.origin.z, 1.05 * sc))
			if core_shape != null:
				var cs := CollisionShape3D.new()
				cs.shape = core_shape
				cs.position = xf.origin + shift + Vector3(0.0, 0.48 * sc, 0.0)
				cs.scale = Vector3.ONE * sc
				_foliage_body.add_child(cs)


func _build_grass(grouped: Dictionary, grass_lods: Dictionary, shift: Vector3) -> void:
	for kind in grouped.keys():
		var xforms: Array[Transform3D] = grouped[kind]
		if xforms.is_empty():
			continue
		grass_count += xforms.size()
		var lods: Array[ArrayMesh] = grass_lods[kind]
		var mmi := _make_mmi("Grass_" + String(kind), lods[0], xforms, shift, false)
		add_child(mmi)
		_grass_mmis.append({"mmi": mmi, "lods": lods, "lod": 0})


func _make_mmi(
	node_name: String, mesh: ArrayMesh, xforms: Array[Transform3D], shift: Vector3, cast_shd: bool
) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = xforms.size()
	for i in range(xforms.size()):
		var xf := xforms[i]
		mm.set_instance_transform(i, Transform3D(xf.basis, xf.origin + shift))
	var mmi := MultiMeshInstance3D.new()
	mmi.name = node_name
	mmi.multimesh = mm
	mmi.cast_shadow = (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if cast_shd
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	return mmi
