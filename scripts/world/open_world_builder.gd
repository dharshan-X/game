class_name OpenWorldBuilder
extends Node3D

## Infinite deterministic chunk-streaming open world manager with time-budgeted LOD streaming.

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

@export var world_seed: int = 42069
@export var view_radius_chunks: int = 2
@export var max_stream_ms_per_frame: float = 2.5

var materials: HandpaintedMaterials
var generator: WorldGenerator

var _chunks_root: Node3D
var _chunks: Dictionary = {}
var _pending: Array[Vector2i] = []
var _pending_set: Dictionary = {}
var _assets: Dictionary = {}
var _terrain_mat: Material
var _water_mat: Material
var _terrain_phys: PhysicsMaterial
var _obstacle_phys: PhysicsMaterial
var _focus_node: Node3D
var _last_chunk: Vector2i = Vector2i(999999, 999999)
var _last_lod_pos: Vector3 = Vector3(1e9, 1e9, 1e9)
var _is_built: bool = false


func build_world() -> void:
	if _is_built:
		return
	materials = HandpaintedMaterials.new()
	generator = WorldGenerator.new(world_seed)
	_terrain_mat = materials.get_terrain_material()
	_water_mat = materials.get_water_material()
	_terrain_phys = PhysicsMaterial.new()
	_terrain_phys.friction = 0.92
	_terrain_phys.bounce = 0.0
	_obstacle_phys = PhysicsMaterial.new()
	_obstacle_phys.friction = 0.82
	_obstacle_phys.bounce = 0.0

	_preload_shared_assets()

	_chunks_root = Node3D.new()
	_chunks_root.name = "Chunks"
	add_child(_chunks_root)

	# Build immediate 3x3 ring synchronously so spawn is grounded instantly, queue outer horizon.
	var spawn := get_spawn_position()
	_refresh_chunk_window(spawn, true)
	_is_built = true


func set_focus_node(node: Node3D) -> void:
	_focus_node = node


func get_spawn_position() -> Vector3:
	# Find exact center of the sunlit dirt trail near origin (0, 0).
	var best_x := 0.0
	var best_road := -1.0
	for ix in range(-24, 25):
		var tx := float(ix) * 0.5
		var r := generator.sample_road_mask(tx, 0.0)
		if r > best_road:
			best_road = r
			best_x = tx
	return Vector3(best_x, sample_height(best_x, 0.0) + 0.08, 0.0)


func flush_pending_chunks() -> void:
	while not _pending.is_empty():
		var coord: Vector2i = _pending.pop_front()
		_pending_set.erase(coord)
		if not _chunks.has(coord):
			_spawn_chunk(coord)
	_update_all_lods(_get_focus_position())


func stream_around_sync(world_pos: Vector3, sync_radius: int = 1) -> void:
	var center := world_to_chunk(world_pos)
	for dz in range(-sync_radius, sync_radius + 1):
		for dx in range(-sync_radius, sync_radius + 1):
			var c := Vector2i(center.x + dx, center.y + dz)
			if not _chunks.has(c):
				_spawn_chunk(c)
	_refresh_chunk_window(world_pos, false)
	_update_all_lods(world_pos)


func world_to_chunk(pos: Vector3) -> Vector2i:
	return Vector2i(
		int(floor(pos.x / WorldGenerator.CHUNK_SIZE)),
		int(floor(pos.z / WorldGenerator.CHUNK_SIZE))
	)


func sample_height(wx: float, wz: float) -> float:
	return generator.sample_height(wx, wz) if generator != null else 0.0


func sample_normal(wx: float, wz: float) -> Vector3:
	return generator.sample_normal(wx, wz) if generator != null else Vector3.UP


func sample_splat(wx: float, wz: float) -> Color:
	return generator.sample_splat(wx, wz) if generator != null else Color(1, 0, 0, 0)


func sample_water_depth(wx: float, wz: float) -> float:
	return generator.sample_water_depth(wx, wz) if generator != null else 0.0


func get_sea_level() -> float:
	return WorldGenerator.SEA_LEVEL


func get_biome_name(wx: float, wz: float) -> String:
	return generator.get_biome_name(wx, wz) if generator != null else "Sunlit Meadow"


func is_in_dense_foliage(world_pos: Vector3) -> bool:
	var coord := world_to_chunk(world_pos)
	if not _chunks.has(coord):
		return false
	return (_chunks[coord] as WorldChunk).overlaps_bush_canopy(world_pos)


func get_active_chunk_count() -> int:
	return _chunks.size()


func get_world_stats() -> Dictionary:
	var trees := 0
	var bushes := 0
	var rocks := 0
	var grass := 0
	var water_chunks := 0
	for ch in _chunks.values():
		var wc := ch as WorldChunk
		trees += wc.tree_count
		bushes += wc.bush_count
		rocks += wc.rock_count
		grass += wc.grass_count
		if wc.has_water:
			water_chunks += 1
	return {
		"chunks": _chunks.size(),
		"water_chunks": water_chunks,
		"pending": _pending.size(),
		"trees": trees,
		"bushes": bushes,
		"rocks": rocks,
		"grass": grass,
	}


func get_cameras() -> Array:
	var sp := get_spawn_position()
	return [
		{
			"name": "01_spawn_trail_overview",
			"pos": [sp.x + 8.0, sp.y + 9.5, sp.z + 24.0],
			"target": [sp.x, sp.y + 2.0, sp.z - 28.0],
			"fov": 54.0,
		},
		{
			"name": "02_oak_sanctuary_north",
			"pos": [sp.x + 12.0, sample_height(sp.x + 12.0, -14.0) + 7.5, -14.0],
			"target": [20.0, sample_height(20.0, -22.0) + 4.0, -22.0],
			"fov": 52.0,
		},
		{
			"name": "03_highland_vista",
			"pos": [-42.0, sample_height(-42.0, -48.0) + 12.0, -48.0],
			"target": [10.0, sample_height(10.0, -90.0) + 6.0, -90.0],
			"fov": 54.0,
		},
	]


func _process(_delta: float) -> void:
	if not _is_built:
		return
	var focus := _get_focus_position()
	var c_coord := world_to_chunk(focus)
	if c_coord != _last_chunk:
		_refresh_chunk_window(focus, false)

	# Time-budgeted streaming builds 1..2 outer chunks/frame without breaking 60 FPS.
	if not _pending.is_empty():
		var t_start := Time.get_ticks_usec()
		var budget_us := int(max_stream_ms_per_frame * 1000.0)
		var built := 0
		while not _pending.is_empty() and built < 2:
			var coord: Vector2i = _pending.pop_front()
			_pending_set.erase(coord)
			if not _chunks.has(coord):
				var ch := _spawn_chunk(coord)
				ch.update_lod(focus, view_radius_chunks, c_coord)
				built += 1
			if Time.get_ticks_usec() - t_start >= budget_us:
				break

	if focus.distance_squared_to(_last_lod_pos) >= 9.0:
		_last_lod_pos = focus
		_update_all_lods(focus)


func _refresh_chunk_window(focus_pos: Vector3, build_inner_sync: bool) -> void:
	var center := world_to_chunk(focus_pos)
	_last_chunk = center
	var unload_r := view_radius_chunks + 1

	# Unload distant chunks beyond unload_r so memory stays bounded forever.
	var to_remove: Array[Vector2i] = []
	for key in _chunks.keys():
		var c: Vector2i = key
		if maxi(absi(c.x - center.x), absi(c.y - center.y)) > unload_r:
			to_remove.append(c)
	for c in to_remove:
		var ch: WorldChunk = _chunks[c]
		_chunks.erase(c)
		ch.queue_free()

	# Rebuild pending queue nearest-first for missing chunks in view_radius_chunks.
	_pending.clear()
	_pending_set.clear()
	var needed: Array[Vector2i] = []
	for dz in range(-view_radius_chunks, view_radius_chunks + 1):
		for dx in range(-view_radius_chunks, view_radius_chunks + 1):
			var c := Vector2i(center.x + dx, center.y + dz)
			if _chunks.has(c):
				continue
			if build_inner_sync and maxi(absi(dx), absi(dz)) <= 1:
				var ch := _spawn_chunk(c)
				ch.update_lod(focus_pos, view_radius_chunks, center)
			else:
				needed.append(c)

	needed.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		return a.distance_squared_to(center) < b.distance_squared_to(center)
	)
	for c in needed:
		_pending.append(c)
		_pending_set[c] = true


func _spawn_chunk(coord: Vector2i) -> WorldChunk:
	var ch := WorldChunk.new()
	_chunks_root.add_child(ch)
	ch.build(coord, generator, _assets, _terrain_mat, _water_mat, _terrain_phys, _obstacle_phys)
	_chunks[coord] = ch
	return ch


func _update_all_lods(focus_pos: Vector3) -> void:
	var center := world_to_chunk(focus_pos)
	for ch in _chunks.values():
		(ch as WorldChunk).update_lod(focus_pos, view_radius_chunks, center)


func _get_focus_position() -> Vector3:
	if _focus_node != null and is_instance_valid(_focus_node):
		return _focus_node.global_position
	var vp := get_viewport()
	if vp != null:
		var cam := vp.get_camera_3d()
		if cam != null:
			return cam.global_position
	return Vector3.ZERO


func _preload_shared_assets() -> void:
	var tree_lods := {}
	var tree_shapes := {}
	for sp in TREE_GLBS.keys():
		var m := materials.load_styled_mesh(TREE_GLBS[sp], "tree")
		tree_lods[sp] = PropLodBuilder.build_tree_lods(m)
		tree_shapes[sp] = PropColliderBuilder.build_tree_collider(m, String(sp))

	var bush_lods := {}
	var bush_shapes := {}
	for sp in BUSH_GLBS.keys():
		var m := materials.load_styled_mesh(BUSH_GLBS[sp], "bush")
		bush_lods[sp] = PropLodBuilder.build_bush_lods(m)
		bush_shapes[sp] = PropColliderBuilder.build_bush_core_collider(String(sp))

	var rock_lods := {}
	var rock_shapes := {}
	for kind in ROCK_GLBS.keys():
		var m := materials.load_styled_mesh(ROCK_GLBS[kind], "rock")
		var lods := PropLodBuilder.build_rock_lods(m)
		rock_lods[kind] = lods
		rock_shapes[kind] = PropColliderBuilder.build_rock_collider(lods[0])

	var grass_lods := {}
	for kind in GRASS_GLBS.keys():
		var m := materials.load_styled_mesh(GRASS_GLBS[kind], "grass")
		grass_lods[kind] = GrassLodBuilder.build_lod_triplet(m)

	_assets = {
		"tree_lods": tree_lods,
		"tree_shapes": tree_shapes,
		"bush_lods": bush_lods,
		"bush_shapes": bush_shapes,
		"rock_lods": rock_lods,
		"rock_shapes": rock_shapes,
		"grass_lods": grass_lods,
	}
