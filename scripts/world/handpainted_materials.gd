class_name HandpaintedMaterials
extends RefCounted

const SKY_SHADER_PATH := "res://shaders/handpainted_sky.gdshader"
const TERRAIN_SHADER_PATH := "res://shaders/handpainted_terrain.gdshader"
const ROCK_SHADER_PATH := "res://shaders/handpainted_rock.gdshader"
const BARK_SHADER_PATH := "res://shaders/handpainted_bark.gdshader"
const FOLIAGE_SHADER_PATH := "res://shaders/handpainted_foliage.gdshader"
const GRASS_SHADER_PATH := "res://shaders/handpainted_grass.gdshader"
const MACRO_TEX_PATH := "res://assets/textures/terrain/terrain_macro.png"

var _cache: Dictionary = {}


func get_sky_material() -> ShaderMaterial:
	if _cache.has("sky"):
		return _cache["sky"]
	var mat := ShaderMaterial.new()
	mat.shader = load(SKY_SHADER_PATH)
	_cache["sky"] = mat
	return mat


func get_terrain_material() -> ShaderMaterial:
	if _cache.has("terrain"):
		return _cache["terrain"]
	var mat := ShaderMaterial.new()
	mat.shader = load(TERRAIN_SHADER_PATH)
	mat.set_shader_parameter(
		"splatmap_tex", load("res://assets/textures/terrain/terrain_splatmap.png")
	)
	mat.set_shader_parameter("macro_tex", load(MACRO_TEX_PATH))

	_bind_terrain_layer(mat, "grass", "res://assets/textures/terrain/grass_meadow")
	_bind_terrain_layer(mat, "dirt", "res://assets/textures/terrain/dirt_trail")
	_bind_terrain_layer(mat, "rock", "res://assets/textures/terrain/cliff_rock")
	_bind_terrain_layer(mat, "moss", "res://assets/textures/terrain/forest_moss")

	_cache["terrain"] = mat
	return mat


func get_rock_material() -> ShaderMaterial:
	if _cache.has("rock"):
		return _cache["rock"]
	var mat := ShaderMaterial.new()
	mat.shader = load(ROCK_SHADER_PATH)
	_bind_terrain_layer(mat, "rock", "res://assets/textures/terrain/cliff_rock")
	_bind_terrain_layer(mat, "moss", "res://assets/textures/terrain/forest_moss")
	_cache["rock"] = mat
	return mat


func get_bark_material(kind: String) -> ShaderMaterial:
	var key := "bark_" + kind
	if _cache.has(key):
		return _cache[key]
	var folder := "res://assets/textures/foliage/bark_" + kind
	var mat := ShaderMaterial.new()
	mat.shader = load(BARK_SHADER_PATH)
	mat.set_shader_parameter("bark_albedo", load(folder + "/albedo.png"))
	mat.set_shader_parameter("bark_normal", load(folder + "/normal.png"))
	mat.set_shader_parameter("bark_roughness", load(folder + "/roughness.png"))
	mat.set_shader_parameter(
		"moss_albedo", load("res://assets/textures/terrain/forest_moss/albedo.png")
	)
	if kind == "birch":
		mat.set_shader_parameter("root_moss_strength", 0.35)
	_cache[key] = mat
	return mat


func get_tree_leaves_material() -> ShaderMaterial:
	if _cache.has("tree_leaves"):
		return _cache["tree_leaves"]
	var mat := ShaderMaterial.new()
	mat.shader = load(FOLIAGE_SHADER_PATH)
	mat.set_shader_parameter(
		"foliage_albedo", load("res://assets/textures/foliage/tree_leaves_atlas/albedo.png")
	)
	_cache["tree_leaves"] = mat
	return mat


func get_flowers_fronds_material() -> ShaderMaterial:
	if _cache.has("flowers_fronds"):
		return _cache["flowers_fronds"]
	var mat := ShaderMaterial.new()
	mat.shader = load(FOLIAGE_SHADER_PATH)
	mat.set_shader_parameter(
		"foliage_albedo", load("res://assets/textures/foliage/flowers_and_fronds_atlas/albedo.png")
	)
	mat.set_shader_parameter("hue_variation", 0.05)
	mat.set_shader_parameter("subsurface_strength", 0.28)
	_cache["flowers_fronds"] = mat
	return mat


func get_grass_material() -> ShaderMaterial:
	if _cache.has("grass"):
		return _cache["grass"]
	var mat := ShaderMaterial.new()
	mat.shader = load(GRASS_SHADER_PATH)
	mat.set_shader_parameter(
		"blade_albedo", load("res://assets/textures/foliage/grass_blade/albedo.png")
	)
	mat.set_shader_parameter(
		"terrain_grass_albedo", load("res://assets/textures/terrain/grass_meadow/albedo.png")
	)
	mat.set_shader_parameter("terrain_macro_tex", load(MACRO_TEX_PATH))
	_cache["grass"] = mat
	return mat


func load_styled_mesh(glb_path: String, fallback_kind: String = "") -> ArrayMesh:
	var cache_key := "mesh::" + glb_path
	if _cache.has(cache_key):
		return _cache[cache_key]

	var packed := load(glb_path) as PackedScene
	if packed == null:
		push_error("Failed to load GLB PackedScene: " + glb_path)
		return null

	var inst := packed.instantiate()
	var mi := _find_mesh_instance(inst)
	if mi == null or mi.mesh == null:
		inst.free()
		push_error("No MeshInstance3D found inside GLB: " + glb_path)
		return null

	var mesh := mi.mesh.duplicate() as ArrayMesh
	for s_idx in range(mesh.get_surface_count()):
		var orig := mesh.surface_get_material(s_idx)
		var mname := orig.resource_name if orig != null else ""
		var styled := _resolve_surface_material(mname, fallback_kind, s_idx)
		mesh.surface_set_material(s_idx, styled)

	inst.free()
	_cache[cache_key] = mesh
	return mesh


func _bind_terrain_layer(mat: ShaderMaterial, prefix: String, folder: String) -> void:
	mat.set_shader_parameter(prefix + "_albedo", load(folder + "/albedo.png"))
	mat.set_shader_parameter(prefix + "_normal", load(folder + "/normal.png"))
	mat.set_shader_parameter(prefix + "_roughness", load(folder + "/roughness.png"))
	mat.set_shader_parameter(prefix + "_height", load(folder + "/height.png"))


func _resolve_surface_material(
	mat_name: String, fallback_kind: String, surface_idx: int
) -> ShaderMaterial:
	var resolved: ShaderMaterial = get_tree_leaves_material()
	if mat_name.begins_with("HandpaintedTerrainMat") or fallback_kind == "terrain":
		resolved = get_terrain_material()
	elif (
		fallback_kind == "rock"
		or mat_name.ends_with("OutcropMat")
		or mat_name.ends_with("BoulderMat")
		or mat_name.ends_with("StonesMat")
	):
		resolved = get_rock_material()
	elif mat_name.begins_with("OakBarkMat"):
		resolved = get_bark_material("oak")
	elif mat_name.begins_with("BirchBarkMat"):
		resolved = get_bark_material("birch")
	elif mat_name.begins_with("PineBarkMat"):
		resolved = get_bark_material("pine")
	elif mat_name.begins_with("FlowersFrondsMat"):
		resolved = get_flowers_fronds_material()
	elif mat_name.begins_with("GrassBladeMat") or (surface_idx == 0 and fallback_kind == "grass"):
		resolved = get_grass_material()
	return resolved


func _find_mesh_instance(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for child in node.get_children():
		var found := _find_mesh_instance(child)
		if found != null:
			return found
	return null
