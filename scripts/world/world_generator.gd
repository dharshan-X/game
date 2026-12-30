class_name WorldGenerator
extends RefCounted

## Deterministic infinite multi-biome terrain, oceans, lakes, winding rivers, trails, and POIs.

const CHUNK_SIZE := 48.0
const ROAD_HALF_WIDTH := 2.6
const SEA_LEVEL := 5.4

var world_seed: int = 42069

var _biome_noise: FastNoiseLite
var _ocean_noise: FastNoiseLite
var _river_noise: FastNoiseLite
var _river_warp: FastNoiseLite
var _hill_noise: FastNoiseLite
var _ridge_noise: FastNoiseLite
var _detail_noise: FastNoiseLite
var _road_noise: FastNoiseLite
var _road_warp: FastNoiseLite
var _grass_clump: FastNoiseLite
var _flower_noise: FastNoiseLite


func _init(seed_val: int = 42069) -> void:
	world_seed = seed_val
	_biome_noise = _make_noise(seed_val + 11, 0.0042, 2)
	_ocean_noise = _make_noise(seed_val + 17, 0.0026, 3)
	_river_noise = _make_noise(seed_val + 19, 0.0048, 2)
	_river_warp = _make_noise(seed_val + 29, 0.0105, 2)
	_hill_noise = _make_noise(seed_val + 23, 0.0115, 4)
	_ridge_noise = _make_noise(seed_val + 37, 0.0085, 3)
	_ridge_noise.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	_detail_noise = _make_noise(seed_val + 53, 0.048, 2)
	_road_noise = _make_noise(seed_val + 71, 0.0068, 2)
	_road_warp = _make_noise(seed_val + 89, 0.012, 2)
	_grass_clump = _make_noise(seed_val + 101, 0.045, 2)
	_flower_noise = _make_noise(seed_val + 131, 0.068, 2)


func sample_biome_weights(wx: float, wz: float) -> Vector3:
	# Returns normalized (meadow, grove, highland) weights; origin starts in sunlit meadow.
	var origin_d := Vector2(wx, wz).length()
	var b := _biome_noise.get_noise_2d(wx, wz)
	var m := clampf(1.0 - absf(b) * 2.1, 0.0, 1.0)
	var g := clampf((-b - 0.08) * 2.4, 0.0, 1.0)
	var h := clampf((b - 0.14) * 2.6, 0.0, 1.0)
	if origin_d < 52.0:
		var boost := 1.0 - smoothstep(20.0, 52.0, origin_d)
		m += boost * 1.4
		h *= (1.0 - boost * 0.8)
	var s := maxf(m + g + h, 1e-4)
	return Vector3(m / s, g / s, h / s)


func sample_ocean_mask(wx: float, wz: float) -> float:
	# Returns 0 across lush continents and rises smoothly to 1 across open oceans & coastal bays.
	var cont := _ocean_noise.get_noise_2d(wx, wz)
	var d_origin := Vector2(wx, wz).length()
	if d_origin < 58.0:
		cont += (1.0 - smoothstep(22.0, 58.0, d_origin)) * 0.42
	# Sculpt a scenic sunlit coastal bay ~65m northeast of spawn so beaches & ocean are right nearby.
	var d_bay := Vector2(wx - 68.0, wz + 52.0).length()
	if d_bay < 62.0:
		cont -= (1.0 - smoothstep(20.0, 62.0, d_bay)) * 0.72
	return smoothstep(-0.14, -0.52, cont)


func sample_river_mask(wx: float, wz: float) -> float:
	# Continuous infinite winding rivers that weave through meadows & groves toward the sea.
	var d_origin := Vector2(wx, wz).length()
	var origin_guard := smoothstep(14.0, 34.0, d_origin)
	var bw := sample_biome_weights(wx, wz)
	var peak_guard := 1.0 - smoothstep(0.52, 0.85, bw.z)
	var warp_x := _river_warp.get_noise_2d(wx, wz) * 24.0
	var warp_z := _river_warp.get_noise_2d(wx - 190.0, wz + 310.0) * 24.0
	var r_val := absf(_river_noise.get_noise_2d(wx + warp_x, wz + warp_z))
	# Add a gentle scenic stream winding past the spawn meadow into the northeast bay.
	var stream_d := absf((wx - 22.0) - sin(wz * 0.038) * 9.0)
	var local_stream := (1.0 - smoothstep(3.2, 8.8, stream_d)) * smoothstep(95.0, 48.0, d_origin)
	var main_river := (1.0 - smoothstep(0.022, 0.072, r_val)) * origin_guard * peak_guard
	return clampf(maxf(main_river, local_stream * origin_guard), 0.0, 1.0)


func sample_water_depth(wx: float, wz: float) -> float:
	return maxf(0.0, SEA_LEVEL - sample_height(wx, wz))


func get_biome_name(wx: float, wz: float) -> String:
	var h := sample_height(wx, wz)
	var depth := SEA_LEVEL - h
	if depth > 1.8:
		return "Open Ocean"
	if depth > 0.05:
		return "River" if sample_river_mask(wx, wz) > 0.45 else "Coastal Bay"
	if h < SEA_LEVEL + 1.25 and sample_ocean_mask(wx, wz) > 0.18:
		return "Sandy Coast"
	var w := sample_biome_weights(wx, wz)
	if w.z >= w.x and w.z >= w.y:
		return "Highland Ridge"
	if w.y >= w.x:
		return "Birch Grove"
	return "Sunlit Meadow"


func sample_road_mask(wx: float, wz: float) -> float:
	# Continuous infinite trail network passing cleanly near origin (0, 0) along Z.
	var warp_x := _road_warp.get_noise_2d(wx, wz) * 14.0
	var warp_z := _road_warp.get_noise_2d(wx + 240.0, wz - 170.0) * 14.0
	var primary := absf(wx - sin(wz * 0.022) * 16.0 - warp_x * 0.35)
	var branch := absf(_road_noise.get_noise_2d(wx + warp_x, wz + warp_z)) * 46.0
	var dist := minf(primary, branch)
	var raw := 1.0 - smoothstep(ROAD_HALF_WIDTH * 0.45, ROAD_HALF_WIDTH * 1.45, dist)
	# Fade trails out gently before deep ocean water so beaches stay natural.
	var ocean := sample_ocean_mask(wx, wz)
	return raw * (1.0 - smoothstep(0.32, 0.62, ocean))


func sample_height(wx: float, wz: float) -> float:
	var bw := sample_biome_weights(wx, wz)
	var hills := (_hill_noise.get_noise_2d(wx, wz) * 0.5 + 0.5)
	var ridges := clampf(_ridge_noise.get_noise_2d(wx, wz) * 0.5 + 0.5, 0.0, 1.0)
	var detail := _detail_noise.get_noise_2d(wx, wz) * 0.65

	var h_meadow := 6.0 + hills * 7.2 + detail * 0.45
	var h_grove := 6.5 + hills * 9.0 + detail * 0.55
	var h_highland := 10.0 + hills * 13.5 + pow(ridges, 1.35) * 16.0 + detail * 0.90
	var h := h_meadow * bw.x + h_grove * bw.y + h_highland * bw.z

	# Carve natural winding river channels & shallow reflective valley pools.
	var river := sample_river_mask(wx, wz)
	if river > 0.005:
		var bed_h := SEA_LEVEL - 1.55 + detail * 0.25
		h = lerpf(h, bed_h, smoothstep(0.0, 0.88, river))

	# Carve continental oceans & sloping golden sandy beaches down to 4.2m water depth.
	var ocean := sample_ocean_mask(wx, wz)
	if ocean > 0.005:
		var seabed := 1.25 + hills * 1.85 + detail * 0.35
		h = lerpf(h, seabed, smoothstep(0.0, 0.92, ocean))

	# Gently level dry dirt trails so roads feel naturally carved into hills.
	var road := sample_road_mask(wx, wz)
	if road > 0.01 and h > SEA_LEVEL + 0.25:
		var flat_h := maxf(SEA_LEVEL + 0.65, 6.2 + hills * 6.8 + bw.z * 6.5)
		h = lerpf(h, flat_h, road * 0.48)
	return maxf(1.0, h)


func sample_normal(wx: float, wz: float) -> Vector3:
	const EPS := 0.75
	var hl := sample_height(wx - EPS, wz)
	var hr := sample_height(wx + EPS, wz)
	var hd := sample_height(wx, wz - EPS)
	var hu := sample_height(wx, wz + EPS)
	return Vector3(hl - hr, 2.0 * EPS, hd - hu).normalized()


func sample_splat(wx: float, wz: float) -> Color:
	var h := sample_height(wx, wz)
	var nrm := sample_normal(wx, wz)
	var bw := sample_biome_weights(wx, wz)
	var road := sample_road_mask(wx, wz)
	var slope := 1.0 - clampf(nrm.y, 0.0, 1.0)

	var shore := 1.0 - smoothstep(SEA_LEVEL + 0.20, SEA_LEVEL + 1.45, h)
	var rock_w := smoothstep(0.11, 0.28, slope) + bw.z * smoothstep(0.06, 0.19, slope) * 0.65
	var dirt_w := clampf(maxf(road, shore * 0.92), 0.0, 1.0) * (1.0 - rock_w * 0.72)
	var moss_w := (bw.y * 0.62 + bw.z * 0.35) * (1.0 - rock_w) * (1.0 - dirt_w)
	var grass_w := maxf(0.0, 1.0 - rock_w - dirt_w - moss_w)

	var total := maxf(grass_w + dirt_w + rock_w + moss_w, 1e-4)
	return Color(grass_w / total, dirt_w / total, rock_w / total, moss_w / total)


func get_chunk_poi(cx: int, cz: int) -> Dictionary:
	# Sparse deterministic landmark setpieces (~1 in 6 chunks) on dry ground.
	var h := _hash_chunk(cx, cz, 7919)
	if cx == 0 and cz == -1:
		var sx := cx * CHUNK_SIZE + 14.0
		var sz := cz * CHUNK_SIZE + 26.0
		if sample_height(sx, sz) > SEA_LEVEL + 0.8:
			return {"kind": "oak_sanctuary", "pos": Vector2(sx, sz)}
	if (h % 6) != 0 or (cx == 0 and cz == 0):
		return {}
	var rng := RandomNumberGenerator.new()
	rng.seed = h
	var px := float(cx) * CHUNK_SIZE + rng.randf_range(12.0, CHUNK_SIZE - 12.0)
	var pz := float(cz) * CHUNK_SIZE + rng.randf_range(12.0, CHUNK_SIZE - 12.0)
	if sample_road_mask(px, pz) > 0.25 or sample_height(px, pz) < SEA_LEVEL + 0.9:
		return {}
	var bw := sample_biome_weights(px, pz)
	var kind := "oak_sanctuary"
	if bw.z > 0.45:
		kind = "boulder_overlook"
	elif bw.y > 0.45:
		kind = "wildrose_glade"
	return {"kind": kind, "pos": Vector2(px, pz)}


func generate_chunk_props(cx: int, cz: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = _hash_chunk(cx, cz, 31337)
	var ox := float(cx) * CHUNK_SIZE
	var oz := float(cz) * CHUNK_SIZE

	var trees := {
		"oak": [] as Array[Transform3D],
		"birch": [] as Array[Transform3D],
		"pine": [] as Array[Transform3D],
	}
	var rocks := {
		"cliff_outcrop": [] as Array[Transform3D],
		"mossy_boulder": [] as Array[Transform3D],
		"trail_stones": [] as Array[Transform3D],
	}
	var bushes := {
		"lush_shrub": [] as Array[Transform3D],
		"wildrose": [] as Array[Transform3D],
		"fern_thicket": [] as Array[Transform3D],
	}
	var grass := {
		"lush": [] as Array[Transform3D],
		"tall": [] as Array[Transform3D],
		"wildflower": [] as Array[Transform3D],
	}
	var occupied: Array[Vector2] = []

	# 1. Landmark POI setpiece if present on dry land.
	var poi := get_chunk_poi(cx, cz)
	if not poi.is_empty():
		_place_poi(poi, rng, trees, rocks, bushes, occupied)

	# 2. Biome-driven trees (stay above sandy beaches and riverbanks).
	for _i in range(7):
		var wx := ox + rng.randf_range(3.0, CHUNK_SIZE - 3.0)
		var wz := oz + rng.randf_range(3.0, CHUNK_SIZE - 3.0)
		if _too_close(occupied, wx, wz, 9.2):
			continue
		var wy := sample_height(wx, wz)
		if wy < SEA_LEVEL + 0.95:
			continue
		var splat := sample_splat(wx, wz)
		var nrm := sample_normal(wx, wz)
		if splat.g > 0.22 or splat.b > 0.42 or nrm.y < 0.78:
			continue
		var bw := sample_biome_weights(wx, wz)
		var sp := "oak"
		var r := rng.randf()
		if r < bw.z:
			sp = "pine"
		elif r < bw.z + bw.y:
			sp = "birch"
		var sc := rng.randf_range(0.90, 1.26)
		var xf := _prop_xform(wx, wy - 0.12, wz, rng.randf_range(0.0, TAU), sc)
		(trees[sp] as Array[Transform3D]).append(xf)
		occupied.append(Vector2(wx, wz))

	# 3. Rocks & coastal sea-boulders (allowed right down to shallow tide edge!).
	for _i in range(4):
		var wx := ox + rng.randf_range(2.5, CHUNK_SIZE - 2.5)
		var wz := oz + rng.randf_range(2.5, CHUNK_SIZE - 2.5)
		if _too_close(occupied, wx, wz, 6.2):
			continue
		var wy := sample_height(wx, wz)
		if wy < SEA_LEVEL - 0.35:
			continue
		if sample_road_mask(wx, wz) > 0.30:
			continue
		var splat := sample_splat(wx, wz)
		var nrm := sample_normal(wx, wz)
		var kind := "mossy_boulder"
		if splat.b > 0.35 or nrm.y < 0.84:
			kind = "cliff_outcrop"
		elif wy < SEA_LEVEL + 0.85 or sample_road_mask(wx, wz) > 0.02:
			kind = "trail_stones"
		var sc := rng.randf_range(0.78, 1.28)
		(rocks[kind] as Array[Transform3D]).append(
			_prop_xform(wx, wy - 0.18, wz, rng.randf_range(0.0, TAU), sc)
		)
		occupied.append(Vector2(wx, wz))

	# 4. Bushes & wildrose thickets (dry meadow & riverbank edges).
	for _i in range(9):
		var wx := ox + rng.randf_range(1.5, CHUNK_SIZE - 1.5)
		var wz := oz + rng.randf_range(1.5, CHUNK_SIZE - 1.5)
		var wy := sample_height(wx, wz)
		if wy < SEA_LEVEL + 0.65:
			continue
		var splat := sample_splat(wx, wz)
		var nrm := sample_normal(wx, wz)
		if splat.g > 0.28 or splat.b > 0.38 or nrm.y < 0.78:
			continue
		var bw := sample_biome_weights(wx, wz)
		var sp := "lush_shrub"
		var roll := rng.randf()
		if roll < 0.38 + bw.y * 0.25:
			sp = "wildrose"
		elif roll < 0.68:
			sp = "fern_thicket"
		var sc := rng.randf_range(0.86, 1.30)
		(bushes[sp] as Array[Transform3D]).append(
			_prop_xform(wx, wy - 0.06, wz, rng.randf_range(0.0, TAU), sc)
		)

	# 5. Painterly grass & wildflower tufts (never underwater or on bare sand beaches).
	for _i in range(300):
		var wx := ox + rng.randf_range(0.2, CHUNK_SIZE - 0.2)
		var wz := oz + rng.randf_range(0.2, CHUNK_SIZE - 0.2)
		var wy := sample_height(wx, wz)
		if wy < SEA_LEVEL + 0.55:
			continue
		var splat := sample_splat(wx, wz)
		if splat.g > 0.28 or splat.b > 0.30 or (splat.r + splat.a) < 0.44:
			continue
		var clump := _grass_clump.get_noise_2d(wx, wz) * 0.5 + 0.5
		if rng.randf() > (0.36 + 0.78 * clump) * (splat.r + splat.a * 0.75):
			continue
		var nrm := sample_normal(wx, wz)
		if nrm.y < 0.78:
			continue
		var up_dir := Vector3.UP.lerp(nrm, 0.42).normalized()
		var yaw := rng.randf_range(0.0, TAU)
		var sc := rng.randf_range(0.95, 1.46) * (0.84 + 0.32 * clump)
		var basis := _aligned_basis(up_dir, yaw).scaled(Vector3.ONE * sc)
		var xf := Transform3D(basis, Vector3(wx, wy - 0.02, wz))

		var f_patch := _flower_noise.get_noise_2d(wx, wz)
		if f_patch > 0.16 and rng.randf() < 0.40:
			(grass["wildflower"] as Array[Transform3D]).append(xf)
		elif clump > 0.56 and rng.randf() < 0.34:
			(grass["tall"] as Array[Transform3D]).append(xf)
		else:
			(grass["lush"] as Array[Transform3D]).append(xf)

	return {"trees": trees, "rocks": rocks, "bushes": bushes, "grass": grass, "poi": poi}


func _place_poi(
	poi: Dictionary,
	rng: RandomNumberGenerator,
	trees: Dictionary,
	rocks: Dictionary,
	bushes: Dictionary,
	occupied: Array[Vector2]
) -> void:
	var c: Vector2 = poi["pos"]
	var kind := String(poi["kind"])
	var cy := sample_height(c.x, c.y)
	occupied.append(c)
	if kind == "oak_sanctuary":
		(trees["oak"] as Array[Transform3D]).append(
			_prop_xform(c.x, cy - 0.15, c.y, rng.randf() * TAU, 1.38)
		)
		for k in range(3):
			var a := float(k) * (TAU / 3.0) + 0.4
			var sx := c.x + cos(a) * 4.8
			var sz := c.y + sin(a) * 4.8
			(rocks["trail_stones"] as Array[Transform3D]).append(
				_prop_xform(sx, sample_height(sx, sz) - 0.12, sz, a, 0.95)
			)
	elif kind == "boulder_overlook":
		(rocks["cliff_outcrop"] as Array[Transform3D]).append(
			_prop_xform(c.x, cy - 0.25, c.y, rng.randf() * TAU, 1.35)
		)
		var px := c.x + 4.5
		var pz := c.y - 3.2
		(trees["pine"] as Array[Transform3D]).append(
			_prop_xform(px, sample_height(px, pz) - 0.12, pz, 1.1, 1.22)
		)
	else:
		for k in range(3):
			var a := float(k) * (TAU / 3.0)
			var bx := c.x + cos(a) * 3.6
			var bz := c.y + sin(a) * 3.6
			(bushes["wildrose"] as Array[Transform3D]).append(
				_prop_xform(bx, sample_height(bx, bz) - 0.05, bz, a, 1.25)
			)


func _hash_chunk(cx: int, cz: int, salt: int) -> int:
	var h := (cx * 73856093) ^ (cz * 19349663) ^ (world_seed * 83492791) ^ salt
	return absi(h)


func _too_close(pts: Array[Vector2], x: float, z: float, min_d: float) -> bool:
	var d2 := min_d * min_d
	for p in pts:
		var dx := p.x - x
		var dz := p.y - z
		if dx * dx + dz * dz < d2:
			return true
	return false


func _prop_xform(x: float, y: float, z: float, yaw: float, sc: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw).scaled(Vector3.ONE * sc), Vector3(x, y, z))


func _aligned_basis(up_vec: Vector3, yaw: float) -> Basis:
	var fwd := Vector3(sin(yaw), 0.0, cos(yaw))
	var right := fwd.cross(up_vec).normalized()
	if right.length_squared() < 1e-5:
		right = Vector3.RIGHT
	return Basis(right, up_vec, up_vec.cross(right).normalized())


func _make_noise(seed_val: int, freq: float, octaves: int) -> FastNoiseLite:
	var n := FastNoiseLite.new()
	n.seed = seed_val
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	n.frequency = freq
	return n
