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
	_river_noise = _make_noise(seed_val + 19, 0.0042, 2)
	_river_warp = _make_noise(seed_val + 29, 0.0065, 2)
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
	if origin_d < 72.0:
		var boost := 1.0 - smoothstep(22.0, 72.0, origin_d)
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
	if d_bay < 72.0:
		cont -= (1.0 - smoothstep(22.0, 72.0, d_bay)) * 0.72
	return smoothstep(-0.02, -0.58, cont)


func _sample_river_fields(wx: float, wz: float) -> Vector2:
	# Returns Vector2(channel, wide_valley) with gentle domain warp so riverbanks stay gradual.
	var d_origin := Vector2(wx, wz).length()
	var origin_guard := smoothstep(14.0, 38.0, d_origin)
	var bw := sample_biome_weights(wx, wz)
	var chan_guard := 1.0 - smoothstep(0.26, 0.56, bw.z)
	var val_guard := 1.0 - smoothstep(0.36, 0.74, bw.z)
	var warp_x := _river_warp.get_noise_2d(wx, wz) * 12.0
	var warp_z := _river_warp.get_noise_2d(wx - 190.0, wz + 310.0) * 12.0
	var r_val := absf(_river_noise.get_noise_2d(wx + warp_x, wz + warp_z))

	var stream_d := absf((wx - 22.0) - sin(wz * 0.036) * 8.0)
	var stream_fade := smoothstep(98.0, 48.0, d_origin) * origin_guard
	var local_chan := (1.0 - smoothstep(3.2, 11.5, stream_d)) * stream_fade
	var local_val := (1.0 - smoothstep(8.0, 26.0, stream_d)) * stream_fade

	var main_chan := (1.0 - smoothstep(0.025, 0.115, r_val)) * origin_guard * chan_guard
	var main_val := (1.0 - smoothstep(0.075, 0.340, r_val)) * origin_guard * val_guard
	return Vector2(clampf(maxf(main_chan, local_chan), 0.0, 1.0), clampf(maxf(main_val, local_val), 0.0, 1.0))


func sample_river_mask(wx: float, wz: float) -> float:
	return _sample_river_fields(wx, wz).x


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
	var detail := _detail_noise.get_noise_2d(wx, wz) * 0.55

	var h_meadow := 6.0 + hills * 6.6 + detail * 0.40
	var h_grove := 6.4 + hills * 8.0 + detail * 0.48
	var h_highland := 8.4 + hills * 10.4 + pow(ridges, 1.55) * 11.5 + detail * 0.72
	var h := h_meadow * bw.x + h_grove * bw.y + h_highland * bw.z

	# Gently smooth trails along natural hillsides (C1 continuous, never cuts trenches or cliffs).
	var road := sample_road_mask(wx, wz)
	if road > 0.005:
		var dry_road := smoothstep(SEA_LEVEL + 0.45, SEA_LEVEL + 2.2, h)
		var h_smooth := (
			(6.0 + hills * 6.6) * bw.x
			+ (6.4 + hills * 8.0) * bw.y
			+ (8.4 + hills * 9.8 + pow(ridges, 1.55) * 10.2) * bw.z
		)
		h = lerpf(h, h_smooth, road * dry_road * 0.55)

	# Carve wide grassy river valleys first, then gentle submerged riverbeds (no vertical walls).
	var rf := _sample_river_fields(wx, wz)
	if rf.y > 0.005:
		var bank_h := SEA_LEVEL + 1.45 + detail * 0.25
		h = lerpf(h, minf(h, bank_h), smoothstep(0.0, 0.95, rf.y) * 0.88)
	if rf.x > 0.005:
		var bed_h := SEA_LEVEL - 1.55 + detail * 0.22
		h = lerpf(h, bed_h, smoothstep(0.0, 0.92, rf.x))

	# Carve continental oceans & sloping golden sandy beaches down to 4.2m water depth.
	var ocean := sample_ocean_mask(wx, wz)
	if ocean > 0.005:
		var seabed := 1.25 + hills * 1.85 + detail * 0.30
		h = lerpf(h, seabed, smoothstep(0.0, 0.94, ocean))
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
	var occupied: Array[Vector3] = []

	# 1. Landmark POI setpiece if present on dry, road-clear land.
	var poi := get_chunk_poi(cx, cz)
	if not poi.is_empty():
		_place_poi(poi, rng, trees, rocks, bushes, occupied)

	# 2. Biome-driven trees (embedded to lowest downhill root edge, zero floating or road overlap).
	for _i in range(9):
		var wx := ox + rng.randf_range(3.5, CHUNK_SIZE - 3.5)
		var wz := oz + rng.randf_range(3.5, CHUNK_SIZE - 3.5)
		if _too_close(occupied, wx, wz, 5.2):
			continue
		var sc := rng.randf_range(0.90, 1.26)
		var fp := _footprint_stats(wx, wz, 0.85 * sc)
		if float(fp["min_h"]) < SEA_LEVEL + 0.85 or float(fp["max_road"]) > 0.08:
			continue
		if float(fp["drop"]) > 0.68 or float(fp["min_ny"]) < 0.80:
			continue
		var splat := sample_splat(wx, wz)
		if splat.g > 0.22 or splat.b > 0.40:
			continue
		var bw := sample_biome_weights(wx, wz)
		var sp := "oak"
		var r := rng.randf()
		if r < bw.z:
			sp = "pine"
		elif r < bw.z + bw.y:
			sp = "birch"
		var xf := _prop_xform(wx, float(fp["min_h"]) - 0.14, wz, rng.randf_range(0.0, TAU), sc)
		(trees[sp] as Array[Transform3D]).append(xf)
		occupied.append(Vector3(wx, wz, 3.8))

	# 3. Rocks & coastal sea-boulders (embedded cleanly at downhill footprint edge, road-clear).
	for _i in range(8):
		var wx := ox + rng.randf_range(3.5, CHUNK_SIZE - 3.5)
		var wz := oz + rng.randf_range(3.5, CHUNK_SIZE - 3.5)
		if _too_close(occupied, wx, wz, 3.4):
			continue
		var wy := sample_height(wx, wz)
		if wy < SEA_LEVEL - 0.25:
			continue
		var splat := sample_splat(wx, wz)
		var nrm := sample_normal(wx, wz)
		var kind := "mossy_boulder"
		if splat.b > 0.30 or nrm.y < 0.86 or (wy > SEA_LEVEL + 2.2 and rng.randf() < 0.28):
			kind = "cliff_outcrop"
		elif wy < SEA_LEVEL + 0.85 or sample_road_mask(wx, wz) > 0.02:
			kind = "trail_stones"
		var sc := rng.randf_range(0.78, 1.24)
		var rad := (2.2 if kind == "cliff_outcrop" else (1.35 if kind == "mossy_boulder" else 0.85)) * sc
		var max_drop := 1.45 if kind == "cliff_outcrop" else (0.95 if kind == "mossy_boulder" else 0.55)
		var fp := _footprint_stats(wx, wz, rad)
		if float(fp["min_h"]) < SEA_LEVEL - 0.35 or float(fp["max_road"]) > 0.08:
			continue
		if float(fp["drop"]) > max_drop:
			continue
		(rocks[kind] as Array[Transform3D]).append(
			_prop_xform(wx, float(fp["min_h"]) - 0.20, wz, rng.randf_range(0.0, TAU), sc)
		)
		occupied.append(Vector3(wx, wz, rad + 0.65))

	# 4. Bushes & wildrose thickets (grounded to downhill edge, never inside rocks or on roads).
	for _i in range(11):
		var wx := ox + rng.randf_range(2.0, CHUNK_SIZE - 2.0)
		var wz := oz + rng.randf_range(2.0, CHUNK_SIZE - 2.0)
		var sc := rng.randf_range(0.86, 1.26)
		if _too_close(occupied, wx, wz, 0.95 * sc):
			continue
		var fp := _footprint_stats(wx, wz, 0.80 * sc)
		if float(fp["min_h"]) < SEA_LEVEL + 0.55 or float(fp["max_road"]) > 0.08:
			continue
		if float(fp["drop"]) > 0.42 or float(fp["min_ny"]) < 0.80:
			continue
		var splat := sample_splat(wx, wz)
		if splat.g > 0.26 or splat.b > 0.36:
			continue
		var bw := sample_biome_weights(wx, wz)
		var sp := "lush_shrub"
		var roll := rng.randf()
		if roll < 0.38 + bw.y * 0.25:
			sp = "wildrose"
		elif roll < 0.68:
			sp = "fern_thicket"
		(bushes[sp] as Array[Transform3D]).append(
			_prop_xform(wx, float(fp["min_h"]) - 0.08, wz, rng.randf_range(0.0, TAU), sc)
		)

	# 5. Painterly grass & wildflower tufts (never underwater, on roads, or inside boulders).
	for _i in range(300):
		var wx := ox + rng.randf_range(0.2, CHUNK_SIZE - 0.2)
		var wz := oz + rng.randf_range(0.2, CHUNK_SIZE - 0.2)
		var wy := sample_height(wx, wz)
		if wy < SEA_LEVEL + 0.55 or sample_road_mask(wx, wz) > 0.12:
			continue
		if _too_close(occupied, wx, wz, 0.10):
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
		var xf := Transform3D(basis, Vector3(wx, wy - 0.03, wz))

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
	occupied: Array[Vector3]
) -> void:
	var c: Vector2 = poi["pos"]
	var kind := String(poi["kind"])
	var c_fp := _footprint_stats(c.x, c.y, 1.4)
	if float(c_fp["min_h"]) < SEA_LEVEL + 0.85 or float(c_fp["max_road"]) > 0.08:
		return
	if float(c_fp["drop"]) > 1.15:
		return
	occupied.append(Vector3(c.x, c.y, 3.6))
	if kind == "oak_sanctuary":
		(trees["oak"] as Array[Transform3D]).append(
			_prop_xform(c.x, float(c_fp["min_h"]) - 0.16, c.y, rng.randf() * TAU, 1.38)
		)
		for k in range(3):
			var a := float(k) * (TAU / 3.0) + 0.4
			var sx := c.x + cos(a) * 4.8
			var sz := c.y + sin(a) * 4.8
			var s_fp := _footprint_stats(sx, sz, 0.9)
			if float(s_fp["min_h"]) < SEA_LEVEL + 0.4 or float(s_fp["max_road"]) > 0.08 or float(s_fp["drop"]) > 0.60:
				continue
			(rocks["trail_stones"] as Array[Transform3D]).append(
				_prop_xform(sx, float(s_fp["min_h"]) - 0.18, sz, a, 0.95)
			)
			occupied.append(Vector3(sx, sz, 1.4))
	elif kind == "boulder_overlook":
		var r_fp := _footprint_stats(c.x, c.y, 2.8)
		if float(r_fp["drop"]) <= 1.45 and float(r_fp["max_road"]) <= 0.08:
			(rocks["cliff_outcrop"] as Array[Transform3D]).append(
				_prop_xform(c.x, float(r_fp["min_h"]) - 0.25, c.y, rng.randf() * TAU, 1.25)
			)
			occupied.append(Vector3(c.x, c.y, 3.2))
		var px := c.x + 4.8
		var pz := c.y - 3.4
		var p_fp := _footprint_stats(px, pz, 0.85)
		if float(p_fp["min_h"]) >= SEA_LEVEL + 0.85 and float(p_fp["max_road"]) <= 0.08 and float(p_fp["drop"]) <= 0.72:
			(trees["pine"] as Array[Transform3D]).append(
				_prop_xform(px, float(p_fp["min_h"]) - 0.14, pz, 1.1, 1.20)
			)
			occupied.append(Vector3(px, pz, 3.5))
	else:
		for k in range(3):
			var a := float(k) * (TAU / 3.0)
			var bx := c.x + cos(a) * 3.6
			var bz := c.y + sin(a) * 3.6
			var b_fp := _footprint_stats(bx, bz, 0.9)
			if float(b_fp["min_h"]) < SEA_LEVEL + 0.55 or float(b_fp["max_road"]) > 0.08 or float(b_fp["drop"]) > 0.45:
				continue
			(bushes["wildrose"] as Array[Transform3D]).append(
				_prop_xform(bx, float(b_fp["min_h"]) - 0.08, bz, a, 1.22)
			)


func _footprint_stats(wx: float, wz: float, radius: float) -> Dictionary:
	var min_h := sample_height(wx, wz)
	var max_h := min_h
	var max_road := sample_road_mask(wx, wz)
	var min_ny := sample_normal(wx, wz).y
	for k in range(6):
		var a := float(k) * (TAU / 6.0)
		var sx := wx + cos(a) * radius
		var sz := wz + sin(a) * radius
		var sh := sample_height(sx, sz)
		min_h = minf(min_h, sh)
		max_h = maxf(max_h, sh)
		max_road = maxf(max_road, sample_road_mask(sx, sz))
		min_ny = minf(min_ny, sample_normal(sx, sz).y)
	return {
		"min_h": min_h,
		"max_h": max_h,
		"drop": max_h - min_h,
		"max_road": max_road,
		"min_ny": min_ny,
	}


func _hash_chunk(cx: int, cz: int, salt: int) -> int:
	var h := (cx * 73856093) ^ (cz * 19349663) ^ (world_seed * 83492791) ^ salt
	return absi(h)


func _too_close(pts: Array[Vector3], x: float, z: float, extra_r: float) -> bool:
	for p in pts:
		var lim := p.z + extra_r
		var dx := p.x - x
		var dz := p.y - z
		if dx * dx + dz * dz < lim * lim:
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
