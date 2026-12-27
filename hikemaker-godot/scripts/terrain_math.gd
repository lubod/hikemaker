class_name TerrainMath
extends RefCounted

const WORLD_SIZE := 1500.0
const HALF_WORLD := WORLD_SIZE * 0.5
const PLAY_LIMIT := 720.0
const WATER_Y := 7.5
const UPPER_TARN_Y := 33.0
const AZURE_TARN_Y := 28.0
const FROST_POND_Y := 25.0
const HOTSPRING_Y := 11.7

const WATERFALL_POS := Vector3(0.0, 20.0, -34.0)
const LAKE_CENTER := Vector2(4.0, 10.0)

const ROT_COS := 0.79863551
const ROT_SIN := 0.60181502

const CAVE_DEFS := [
	{
		"id": "crystal_grotto",
		"name": "Crystal Grotto Cave",
		"is_ice": false,
		"is_through": false,
		"accent_color": Color(0.28, 0.90, 0.96),
		"secondary_color": Color(0.72, 0.42, 0.98),
		"pool_center": Vector3(144.0, 13.35, 26.0),
		"pool_radius": 6.2,
		"points": [
			{"pos": Vector3(92.0, 14.5, 48.0), "rx": 4.2, "ry": 5.6},
			{"pos": Vector3(106.0, 14.2, 42.0), "rx": 4.0, "ry": 5.5},
			{"pos": Vector3(122.0, 13.8, 36.0), "rx": 5.5, "ry": 7.0},
			{"pos": Vector3(140.0, 13.5, 30.0), "rx": 11.5, "ry": 12.5},
			{"pos": Vector3(154.0, 14.2, 42.0), "rx": 7.0, "ry": 8.2}
		],
		"portals": [
			{"pos": Vector3(92.0, 14.5, 48.0), "in_dir": Vector2(0.920358, -0.391076), "rx": 4.2, "ry": 5.6}
		]
	},
	{
		"id": "echo_tunnel",
		"name": "Silverveil Echo Cavern",
		"is_ice": false,
		"is_through": true,
		"accent_color": Color(1.0, 0.72, 0.32),
		"secondary_color": Color(0.45, 0.92, 0.75),
		"points": [
			{"pos": Vector3(62.0, 20.0, -34.0), "rx": 4.4, "ry": 5.8},
			{"pos": Vector3(78.0, 20.8, -46.0), "rx": 4.4, "ry": 6.0},
			{"pos": Vector3(96.0, 21.6, -59.0), "rx": 9.5, "ry": 11.0},
			{"pos": Vector3(116.0, 22.5, -74.0), "rx": 4.6, "ry": 6.2},
			{"pos": Vector3(136.0, 23.3, -90.0), "rx": 4.4, "ry": 5.8},
			{"pos": Vector3(152.0, 24.0, -104.0), "rx": 4.4, "ry": 5.8}
		],
		"portals": [
			{"pos": Vector3(62.0, 20.0, -34.0), "in_dir": Vector2(0.80, -0.60), "rx": 4.4, "ry": 5.8},
			{"pos": Vector3(152.0, 24.0, -104.0), "in_dir": Vector2(-0.752577, 0.658505), "rx": 4.4, "ry": 5.8}
		]
	},
	{
		"id": "frostfang_ice",
		"name": "Frostfang Ice Cavern",
		"is_ice": true,
		"is_through": false,
		"accent_color": Color(0.32, 0.86, 1.0),
		"secondary_color": Color(0.70, 0.94, 1.0),
		"points": [
			{"pos": Vector3(-222.0, 27.0, -218.0), "rx": 4.6, "ry": 6.0},
			{"pos": Vector3(-230.0, 26.8, -236.0), "rx": 4.5, "ry": 6.2},
			{"pos": Vector3(-240.0, 26.5, -256.0), "rx": 6.8, "ry": 8.5},
			{"pos": Vector3(-252.0, 26.2, -278.0), "rx": 12.0, "ry": 13.5}
		],
		"portals": [
			{"pos": Vector3(-222.0, 27.0, -218.0), "in_dir": Vector2(-0.398726, -0.91707), "rx": 4.6, "ry": 6.0}
		]
	}
]

const LANDMARKS := [
	{
		"id": "lake",
		"name": "Emerald Alpine Lake",
		"subtitle": "Multi-cove glacial basin with pine peninsula & boulder islet",
		"pos": Vector3(6.0, WATER_Y + 1.0, 38.0),
		"radius": 44.0,
		"reward": 250
	},
	{
		"id": "waterfall",
		"name": "Silverveil Waterfall",
		"subtitle": "26-meter cascade plunging down granite canyon ledges",
		"pos": Vector3(0.0, 16.0, -28.0),
		"radius": 36.0,
		"reward": 250
	},
	{
		"id": "crag",
		"name": "Ironwall Granite Buttress",
		"subtitle": "Fluted granite climbing wall descending from the NW massif",
		"pos": Vector3(-62.0, 32.0, -20.0),
		"radius": 36.0,
		"reward": 250
	},
	{
		"id": "cedars",
		"name": "Whispering Cedar Grove",
		"subtitle": "Old-growth sanctuary & primary deer bedding corridor",
		"pos": Vector3(-84.0, 17.0, 62.0),
		"radius": 34.0,
		"reward": 250
	},
	{
		"id": "summit",
		"name": "Eaglecrest Summit",
		"subtitle": "108-meter snow-crowned alpine horn peak",
		"pos": Vector3(-40.0, 94.0, -285.0),
		"radius": 36.0,
		"reward": 350
	},
	{
		"id": "sunridge",
		"name": "Sunridge Traverse",
		"subtitle": "Serrated eastern alpine spine built for ultra-runners",
		"pos": Vector3(84.0, 56.0, -56.0),
		"radius": 34.0,
		"reward": 300
	},
	{
		"id": "crystal_grotto",
		"name": "Crystal Grotto Cave",
		"subtitle": "Luminous quartz cavern & subterranean emerald pool",
		"pos": Vector3(122.0, 14.0, 36.0),
		"radius": 28.0,
		"reward": 300
	},
	{
		"id": "echo_tunnel",
		"name": "Silverveil Echo Cavern",
		"subtitle": "Natural limestone through-tunnel linking central & NE highlands",
		"pos": Vector3(96.0, 22.0, -59.0),
		"radius": 32.0,
		"reward": 320
	},
	{
		"id": "frostfang_ice",
		"name": "Frostfang Ice Cavern",
		"subtitle": "Deep glacial blue-ice cathedral beneath Frostfang Massif",
		"pos": Vector3(-238.0, 27.0, -252.0),
		"radius": 36.0,
		"reward": 400
	},
	{
		"id": "azure_tarn",
		"name": "Azure Mirror Tarn",
		"subtitle": "High NE glacial lake beneath Eastcrest Cascade",
		"pos": Vector3(235.0, 29.0, -225.0),
		"radius": 54.0,
		"reward": 350
	},
	{
		"id": "skybridge_arch",
		"name": "Skybridge Stone Arch",
		"subtitle": "Natural 22m granite arch over the Golden Larch Highlands",
		"pos": Vector3(295.0, 25.0, 72.0),
		"radius": 38.0,
		"reward": 350
	},
	{
		"id": "elderstone_ruins",
		"name": "Elderstone Watchtower Ruins",
		"subtitle": "Weathered stone watchtower above the Western Wilds",
		"pos": Vector3(-285.0, 34.0, 115.0),
		"radius": 38.0,
		"reward": 350
	},
	{
		"id": "hotsprings",
		"name": "Solstice Alpine Hot Springs",
		"subtitle": "Steaming mineral-turquoise travertine pools in the SW valley",
		"pos": Vector3(-155.0, 12.5, 275.0),
		"radius": 36.0,
		"reward": 300
	},
	{
		"id": "highland_pass",
		"name": "Highland Meadow Pass",
		"subtitle": "Broad rolling subalpine pass overlooking the eastern ranges",
		"pos": Vector3(510.0, 44.0, -35.0),
		"radius": 44.0,
		"reward": 350
	},
	{
		"id": "south_valley",
		"name": "Southern Pine Valley",
		"subtitle": "Sunlit lowland river valley & wildflower pastures",
		"pos": Vector3(165.0, 14.0, 565.0),
		"radius": 46.0,
		"reward": 300
	}
]

static func is_cave_portal_hole(x: float, z: float) -> bool:
	for cave_var in CAVE_DEFS:
		var cave: Dictionary = cave_var
		var portals: Array = cave["portals"]
		for p_var in portals:
			var pt: Dictionary = p_var
			var ppos: Vector3 = pt["pos"]
			var in_dir: Vector2 = pt["in_dir"]
			var side_dir := Vector2(-in_dir.y, in_dir.x)
			var rel := Vector2(x - ppos.x, z - ppos.z)
			var along := rel.dot(in_dir)
			var across := absf(rel.dot(side_dir))
			if along >= -0.4 and along <= 5.4 and across <= float(pt["rx"]) * 0.92:
				return true
	return false

static func _smoothstep(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

static func _hash2(ix: float, iz: float) -> float:
	var s := sin(ix * 127.1 + iz * 311.7) * 43758.5453123
	return s - floor(s)

static func value_noise(x: float, z: float) -> float:
	var ix := floorf(x)
	var iz := floorf(z)
	var fx := x - ix
	var fz := z - iz
	var ux := fx * fx * (3.0 - 2.0 * fx)
	var uz := fz * fz * (3.0 - 2.0 * fz)
	var a := _hash2(ix, iz)
	var b := _hash2(ix + 1.0, iz)
	var c := _hash2(ix, iz + 1.0)
	var d := _hash2(ix + 1.0, iz + 1.0)
	return (a * (1.0 - ux) + b * ux) * (1.0 - uz) + (c * (1.0 - ux) + d * ux) * uz

static func fbm(x: float, z: float, octaves: int = 4) -> float:
	var sum := 0.0
	var amp := 0.5
	var norm := 0.0
	var px := x
	var pz := z
	for _i in range(octaves):
		sum += amp * value_noise(px, pz)
		norm += amp
		var rx := px * ROT_COS - pz * ROT_SIN
		var rz := px * ROT_SIN + pz * ROT_COS
		px = rx * 2.04 + 11.3
		pz = rz * 2.04 + 7.9
		amp *= 0.5
	return sum / norm

static func ridged_fbm(x: float, z: float, octaves: int = 5) -> float:
	var sum := 0.0
	var amp := 0.5
	var weight := 1.0
	var norm := 0.0
	var px := x
	var pz := z
	for _i in range(octaves):
		var n := 1.0 - absf(2.0 * value_noise(px, pz) - 1.0)
		n = n * n * weight
		weight = clampf(n * 1.85, 0.12, 1.0)
		sum += n * amp
		norm += amp
		var rx := px * ROT_COS - pz * ROT_SIN
		var rz := px * ROT_SIN + pz * ROT_COS
		px = rx * 2.1 + 17.7
		pz = rz * 2.1 + 23.4
		amp *= 0.48
	return sum / norm

static func voronoi_crag(x: float, z: float) -> float:
	var ix := floorf(x)
	var iz := floorf(z)
	var fx := x - ix
	var fz := z - iz
	var f1 := 8.0
	var f2 := 8.0
	for oz in range(-1, 2):
		for ox in range(-1, 2):
			var cx := ix + float(ox)
			var cz := iz + float(oz)
			var jx := float(ox) + _hash2(cx, cz) * 0.84 + 0.08 - fx
			var jz := float(oz) + _hash2(cx + 37.0, cz + 73.0) * 0.84 + 0.08 - fz
			var d := sqrt(jx * jx + jz * jz)
			if d < f1:
				f2 = f1
				f1 = d
			elif d < f2:
				f2 = d
	return clampf(f2 - f1, 0.0, 1.0)

static func _dist_to_seg(px: float, pz: float, ax: float, az: float, bx: float, bz: float) -> Vector2:
	var vx := bx - ax
	var vz := bz - az
	var wx := px - ax
	var wz := pz - az
	var len_sq := vx * vx + vz * vz
	var t := clampf((wx * vx + wz * vz) / len_sq, 0.0, 1.0) if len_sq > 0.0 else 0.0
	var cx := ax + vx * t
	var cz := az + vz * t
	return Vector2(Vector2(px - cx, pz - cz).length(), t)

static func river_center_x(z: float) -> float:
	return 4.0 + sin((z - 32.0) * 0.036) * 20.0 + sin((z - 14.0) * 0.075) * 7.5

static func river_half_width(z: float) -> float:
	var delta_expand := _smoothstep(275.0, 395.0, z) * 26.0
	return 7.6 + sin(z * 0.052) * 3.1 + sin(z * 0.13) * 1.4 + delta_expand

static func _lake_distance(x: float, z: float) -> float:
	# Multi-scale domain warping for rugged glacial fjord bays (never circular blobs)
	var lx := x + (fbm(x * 0.026 + 1.3, z * 0.026 + 4.7, 3) - 0.5) * 18.0
	var lz := z + (fbm(x * 0.026 + 9.1, z * 0.026 + 2.2, 3) - 0.5) * 16.0
	var s1 := _dist_to_seg(lx, lz, -12.0, -14.0, 8.0, 26.0)
	var w1 := lerpf(21.0, 14.0, s1.y)
	var d_channel := s1.x / w1
	var d_west := _dist_to_seg(lx, lz, -8.0, 8.0, -34.0, 18.0).x / 12.5
	var d_ne := _dist_to_seg(lx, lz, 4.0, -4.0, 26.0, -6.0).x / 11.5
	var shore_serration := (fbm(x * 0.085 + 3.4, z * 0.085 + 7.2, 3) - 0.5) * 0.34
	var d := minf(d_channel, minf(d_west, d_ne)) + shore_serration
	# Rocky pine-crowned western peninsula
	var d_pen := Vector2((x + 21.0) / 11.5, (z - 1.5) / 7.2).length() + (fbm(x * 0.09, z * 0.09, 2) - 0.5) * 0.25
	if d_pen < 1.0:
		d = maxf(d, 1.06 + (1.0 - d_pen) * 0.42)
	return d

static func get_base_height(x: float, z: float) -> float:
	var warp_x := (fbm(x * 0.011 + 3.1, z * 0.011 + 8.7, 3) - 0.5) * 28.0
	var warp_z := (fbm(x * 0.011 + 15.2, z * 0.011 + 2.4, 3) - 0.5) * 28.0
	var wx := x + warp_x
	var wz := z + warp_z

	# Rolling glacial valley floor
	var floor_broad := (fbm(x * 0.0075 + 4.1, z * 0.0075 + 9.7, 4) - 0.5) * 5.2
	var floor_fine := (fbm(x * 0.055 + 17.3, z * 0.055 + 3.2, 3) - 0.5) * 1.3
	var h := 10.6 + floor_broad + floor_fine

	var ridge_tex := ridged_fbm(wx * 0.017 + 5.4, wz * 0.017 + 9.1, 5)
	var rock_detail := ridged_fbm(x * 0.065 + 21.1, z * 0.065 + 14.3, 3)
	var crag_cell := voronoi_crag(x * 0.045 + 6.2, z * 0.045 + 11.4) if (absf(x) > 36.0 or z < -10.0) else 0.35

	# 1. Northern Alpine Massif Spine (starts north of z=-105, zero spill onto Ironwall/Echo/Lake)
	var foothill_n := _smoothstep(-105.0, -320.0, wz) * (1.0 - _smoothstep(460.0, 720.0, absf(wx)))
	h += foothill_n * (18.0 + ridge_tex * 10.0)
	var seg_nw := _dist_to_seg(wx, wz, -580.0, -370.0, -40.0, -285.0)
	var seg_ne := _dist_to_seg(wx, wz, -40.0, -285.0, 580.0, -345.0)
	var north_dist := minf(seg_nw.x, seg_ne.x)
	var north_lin := maxf(0.0, 1.0 - north_dist / 200.0)
	var north_ridge := pow(north_lin, 1.90)
	h += north_ridge * (34.0 + ridge_tex * 22.0 + crag_cell * 6.0)

	# 2. Multi-Peak Alpine Skyline: Broad pyramidal massifs pushed cleanly behind the valley
	var d_peak := Vector2((wx + 40.0) * 0.96, (wz + 285.0) * 1.05).length()
	var horn := maxf(0.0, 1.0 - d_peak / 185.0)
	var ang := atan2(wz + 285.0, wx + 40.0)
	var aretes := pow(absf(cos(ang * 2.5 + 0.4)), 1.35) * 0.44 + 0.56
	h += pow(horn, 1.85) * (38.0 + ridge_tex * 18.0 + crag_cell * 5.5) * aretes

	var d_nw_horn := Vector2((wx + 355.0) * 0.92, (wz + 345.0) * 1.04).length()
	var nw_horn := maxf(0.0, 1.0 - d_nw_horn / 190.0)
	var nw_ang := atan2(wz + 345.0, wx + 355.0)
	var nw_aretes := pow(absf(cos(nw_ang * 2.0 - 0.3)), 1.45) * 0.42 + 0.58
	h += pow(nw_horn, 1.85) * (42.0 + ridge_tex * 20.0 + crag_cell * 6.0) * nw_aretes

	var d_ne_spire := Vector2((wx - 215.0) * 1.04, (wz + 325.0) * 0.94).length()
	var ne_spire := maxf(0.0, 1.0 - d_ne_spire / 180.0)
	var ne_ang := atan2(wz + 325.0, wx - 215.0)
	var ne_aretes := pow(absf(cos(ne_ang * 3.0 + 0.7)), 1.40) * 0.45 + 0.55
	h += pow(ne_spire, 1.85) * (38.0 + ridge_tex * 18.0 + crag_cell * 6.0) * ne_aretes

	# 3. Fluted Craggy Ironwall Granite Buttress (-72, -24) with twin-tooth summit crest
	var spur := _dist_to_seg(x + warp_x * 0.45, z + warp_z * 0.45, -175.0, -108.0, -72.0, -24.0)
	var spur_w := 40.0 - spur.y * 12.0
	var spur_lin := maxf(0.0, 1.0 - spur.x / (spur_w * 1.45))
	var spur_base := pow(spur_lin, 1.32)
	var cliff_plane := (x + 56.0) * 0.85 + (z + 20.0) * 0.52
	var cliff_shear := 1.0 - _smoothstep(-10.0, 8.0, cliff_plane)
	var buttress_ribs := (ridged_fbm(x * 0.08 + 2.2, z * 0.08 + 6.8, 3) * 0.65 + voronoi_crag(x * 0.075, z * 0.075) * 0.55 - 0.42) * 12.5
	var step_ledges := sin((x * 0.16 - z * 0.12) + rock_detail * 3.2) * 1.8
	var twin_crest := exp(-pow((Vector2(x + 76.0, z + 26.0).length()) / 15.0, 2.0)) * 7.5 + exp(-pow((Vector2(x + 92.0, z + 42.0).length()) / 14.0, 2.0)) * 6.5
	var spur_elev := 33.0 + (1.0 - spur.y * 0.25) * 20.0 + ridge_tex * 15.0 + buttress_ribs + step_ledges
	h = maxf(h, 12.0 + spur_base * cliff_shear * (spur_elev + twin_crest))

	# Talus scree apron at Ironwall base (keeps east walkability intact while roughening scree)
	var d_talus := Vector2((x + 48.0) * 1.05, (z + 14.0) * 0.9).length()
	h += exp(-(d_talus * d_talus) / (20.0 * 20.0)) * (3.6 + rock_detail * 3.2)

	# 4. Sunridge Traverse (+102, -56) & Eastern Foothills (keeps central shore & portals clean while covering caves)
	var e1 := _dist_to_seg(wx, wz, 64.0, -126.0, 102.0, -56.0)
	var e2 := _dist_to_seg(wx, wz, 102.0, -56.0, 142.0, 28.0)
	var e3 := _dist_to_seg(wx, wz, 142.0, 28.0, 205.0, 148.0)
	var e_dist := minf(e1.x, minf(e2.x, e3.x))
	var e_env := pow(maxf(0.0, 1.0 - e_dist / 86.0), 1.75)
	var e_bias := _smoothstep(180.0, -95.0, z)
	h += e_env * (13.0 + e_bias * 16.0 + ridge_tex * 15.0 + crag_cell * 4.5)

	# 5. Western Glacial Moraine & Cedar Foothills (shifted west away from Ironwall & shores)
	var w1 := _dist_to_seg(wx, wz, -205.0, -68.0, -155.0, 24.0)
	var w2 := _dist_to_seg(wx, wz, -155.0, 24.0, -170.0, 145.0)
	var w_dist := minf(w1.x, w2.x)
	var w_env := pow(maxf(0.0, 1.0 - w_dist / 96.0), 1.75)
	h += w_env * (13.0 + ridge_tex * 15.0 + crag_cell * 4.5)

	# Whispering Cedar Grove terrace (-84, +62)
	var d_cedar := Vector2(x + 84.0, z - 62.0).length()
	h += exp(-(d_cedar * d_cedar) / (34.0 * 34.0)) * 5.2

	# 6. Silverveil Waterfall Cirque Shoulders (broad natural amphitheater)
	for side in [-1.0, 1.0]:
		var sh := _dist_to_seg(x + warp_x * 0.3, z + warp_z * 0.3, side * 30.0, -68.0, side * 24.0, -24.0)
		h += exp(-(sh.x * sh.x) / (22.0 * 22.0)) * (10.5 + rock_detail * 4.8)

	# Upper Tarn & Waterfall headwaters plateau (0, -68)
	var d_plat := Vector2(x * 1.1, (z + 68.0) * 0.95).length()
	var plat_blend := 1.0 - _smoothstep(16.0, 34.0, d_plat)
	h = lerpf(h, 34.2 + rock_detail * 0.9, plat_blend)

	var d_tarn := Vector2(x * 0.95, (z + 68.0) * 1.25).length()
	var tarn_carve := 1.0 - _smoothstep(10.0, 19.0, d_tarn)
	h -= tarn_carve * 3.2

	# Spillway from Upper Tarn to waterfall lip
	if z > -58.0 and z < -38.0:
		var spill := 1.0 - _smoothstep(4.2, 10.5, absf(x))
		h = lerpf(h, 32.2, spill * 0.85)

	# Waterfall cliff drop from z = -44 to -22
	if z >= -45.0 and z <= -15.0 and absf(x) < 34.0:
		var cw := 1.0 - _smoothstep(10.0, 28.0, absf(x))
		var td := _smoothstep(-44.0, -22.0, z)
		var ledge := sin(td * PI * 3.0) * 0.7 + (rock_detail - 0.5) * 2.2
		var wall := 32.6 * (1.0 - td) + 2.8 * td + ledge * sin(td * PI)
		h = lerpf(h, wall, cw)

	# Gentle lakeside meadow shelf around south/east/west shores (no sharp tub drop)
	var d_lake := _lake_distance(x, z)
	if z > -18.0 and d_lake < 1.75:
		var shore_shelf := 1.0 - _smoothstep(1.02, 1.75, d_lake)
		var shelf_y := 8.55 + (fbm(x * 0.04, z * 0.04, 2) - 0.5) * 0.9
		h = lerpf(h, minf(h, shelf_y), shore_shelf * 0.88)

	# Gentle Alluvial River Floodplain (eliminates steep canal banks!)
	if z > 20.0 and z <= 760.0:
		var cx := river_center_x(z)
		var signed_d := x - cx
		var dist_river := absf(signed_d)
		var flood_span := 42.0 + _smoothstep(275.0, 395.0, z) * 34.0
		if dist_river < flood_span:
			var flood_blend := 1.0 - _smoothstep(14.0, flood_span, dist_river)
			# Asymmetric meander bar: inner bend gently slopes as cobble bar
			var bar_bias := sin(z * 0.045) * 0.45 * clampf(signed_d / 18.0, -1.0, 1.0)
			var bank_rise := clampf((dist_river - 7.5) / maxf(24.0, flood_span - 7.5), 0.0, 1.0) * (1.8 + bar_bias)
			var flood_y := 8.15 + bank_rise + (fbm(x * 0.04, z * 0.04, 3) - 0.5) * 0.85
			h = lerpf(h, minf(h, flood_y), flood_blend * 0.94)

	# Trailhead Meadow (+28, +108) gentle grassy terrace overlooking river & peaks
	var d_meadow := Vector2((x - 28.0) * 0.85, z - 108.0).length()
	var meadow_blend := 1.0 - _smoothstep(16.0, 34.0, d_meadow)
	h = lerpf(h, 9.5, meadow_blend * 0.8)

	# Carve Multi-Cove Lake Basin
	if d_lake < 1.32:
		var lake_carve := 1.0 - _smoothstep(0.62, 1.18, d_lake)
		h = minf(h, lerpf(h, 2.4, lake_carve))

	# Small Boulder & Pine Islet inside eastern lake basin (18, -2)
	var d_islet := Vector2((x - 18.0) / 8.5, (z + 2.0) / 6.5).length()
	if d_islet < 1.2:
		var islet_h := 9.6 * (1.0 - _smoothstep(0.35, 1.15, d_islet)) + 3.0
		h = maxf(h, islet_h)

	# Carve Gentle Variable-Width Riverbed with gradual sloping cobble banks
	if z > 22.0 and z <= 760.0:
		var cx := river_center_x(z)
		var rw := river_half_width(z)
		var dist_river := absf(x - cx)
		if dist_river < rw * 1.7:
			var r_carve := 1.0 - _smoothstep(rw * 0.35, rw * 1.65, dist_river)
			var gravel_bar := maxf(0.0, fbm(x * 0.075, z * 0.075, 2) - 0.68) * 3.5
			var bed_y := 5.8 + gravel_bar - _smoothstep(275.0, 395.0, z) * 0.9
			h = minf(h, lerpf(h, bed_y, r_carve))

	# Pine & Boulder River Delta Island around z = 355
	var d_delta_isl := Vector2(x - (river_center_x(355.0) + 5.0), z - 355.0).length()
	if d_delta_isl < 20.0:
		var dis_t := 1.0 - _smoothstep(6.0, 18.0, d_delta_isl)
		h = maxf(h, lerpf(h, 10.8 + rock_detail * 0.9, dis_t))

	# --- 5 OUTER-COUNTRY BIOME REGIONS & 1500m EXPANDED ALPINE RING ---
	var outer_mask := _smoothstep(178.0, 232.0, maxf(absf(x), absf(z)))
	if outer_mask > 0.001:
		# A. NW Frostfang Glacier Massif (-320, -375) + Glacial Pond Bench (-195, -205)
		var d_ff := Vector2((wx + 320.0) * 0.88, (wz + 375.0) * 0.94).length()
		if d_ff < 225.0:
			var ff_h := maxf(0.0, 1.0 - d_ff / 215.0)
			var ff_ang := atan2(wz + 375.0, wx + 320.0)
			var ff_aretes := pow(absf(cos(ff_ang * 2.5 - 0.5)), 1.35) * 0.42 + 0.58
			h += pow(ff_h, 1.80) * (66.0 + ridge_tex * 24.0 + crag_cell * 8.0) * ff_aretes * outer_mask
		var d_ff_bench := Vector2((x + 205.0) / 56.0, (z + 208.0) / 48.0).length()
		if d_ff_bench < 1.2:
			var ff_bt := 1.0 - _smoothstep(0.45, 1.15, d_ff_bench)
			h = lerpf(h, 26.8 + rock_detail * 1.1, ff_bt * 0.95 * outer_mask)
		var d_ff_pond := Vector2(x + 195.0, z + 205.0).length()
		if d_ff_pond < 25.0:
			var ff_pt := 1.0 - _smoothstep(11.0, 24.0, d_ff_pond)
			h = minf(h, lerpf(h, 21.2, ff_pt * outer_mask))

		# B. NE Azure Mirror Tarn Basin (235, -225) + Twin Sentinel Peaks + Eastcrest Spillway
		var d_ne_pk1 := Vector2((wx - 340.0) * 0.94, (wz + 370.0) * 0.96).length()
		if d_ne_pk1 < 215.0:
			var pk1 := pow(maxf(0.0, 1.0 - d_ne_pk1 / 205.0), 1.78)
			h += pk1 * (58.0 + ridge_tex * 24.0 + crag_cell * 8.0) * outer_mask
		var d_ne_pk2 := Vector2((wx - 425.0) * 0.92, (wz + 205.0) * 1.02).length()
		if d_ne_pk2 < 195.0:
			var pk2 := pow(maxf(0.0, 1.0 - d_ne_pk2 / 190.0), 1.78)
			h += pk2 * (46.0 + ridge_tex * 20.0 + crag_cell * 7.0) * outer_mask
		var d_az_rim := Vector2((x - 235.0) / 76.0, (z + 225.0) / 72.0).length()
		if d_az_rim < 1.2:
			var az_rt := 1.0 - _smoothstep(0.55, 1.18, d_az_rim)
			h = lerpf(h, 29.4 + (fbm(x * 0.03, z * 0.03, 2) - 0.5) * 1.6, az_rt * 0.88 * outer_mask)
		var d_az_lake := Vector2((x - 235.0) / 48.0, (z + 225.0) / 44.0).length() + (fbm(x * 0.05, z * 0.05, 2) - 0.5) * 0.14
		if d_az_lake < 1.1:
			var az_ct := 1.0 - _smoothstep(0.45, 1.08, d_az_lake)
			h = minf(h, lerpf(h, 22.5, az_ct * outer_mask))
		# Eastcrest Cascade chute & lower plunge basin
		var d_ec := _dist_to_seg(x, z, 198.0, -192.0, 178.0, -168.0)
		if d_ec.x < 14.0:
			var ec_w := 1.0 - _smoothstep(4.0, 14.0, d_ec.x)
			var ec_y := lerpf(27.8, 14.8, _smoothstep(0.15, 0.85, d_ec.y))
			h = lerpf(h, ec_y, ec_w * 0.85 * outer_mask)

		# C. East Golden Larch Highlands (290, 65) + Skybridge Arch Ravine (295, 72)
		var d_east_hi := Vector2((x - 290.0) / 105.0, (z - 65.0) / 98.0).length()
		if d_east_hi < 1.2:
			var eh_t := 1.0 - _smoothstep(0.35, 1.18, d_east_hi)
			var undul := 24.5 + (fbm(x * 0.018 + 2.2, z * 0.018 - 1.4, 3) - 0.5) * 7.5
			h = lerpf(h, undul, eh_t * 0.82 * outer_mask)
		var d_arch_rav := _dist_to_seg(x, z, 278.0, 56.0, 312.0, 88.0)
		if d_arch_rav.x < 11.0:
			var rav_t := 1.0 - _smoothstep(2.0, 11.0, d_arch_rav.x)
			h -= rav_t * 4.5 * outer_mask
		var d_e_sent := Vector2((wx - 495.0) * 0.95, (wz - 195.0) * 0.95).length()
		if d_e_sent < 195.0:
			h += pow(maxf(0.0, 1.0 - d_e_sent / 190.0), 1.78) * (46.0 + ridge_tex * 18.0) * outer_mask

		# D. West Ancient Wilds & Elderstone Promontory (-285, 115)
		var d_west_wild := Vector2((x + 285.0) / 110.0, (z - 115.0) / 105.0).length()
		if d_west_wild < 1.2:
			var ww_t := 1.0 - _smoothstep(0.40, 1.18, d_west_wild)
			var hills := 20.5 + (fbm(x * 0.02 + 5.1, z * 0.02 + 8.3, 3) - 0.5) * 9.0
			h = lerpf(h, hills, ww_t * 0.78 * outer_mask)
		var d_elder := Vector2(x + 285.0, z - 115.0).length()
		if d_elder < 34.0:
			var el_t := 1.0 - _smoothstep(14.0, 34.0, d_elder)
			h = lerpf(h, 33.5, el_t * 0.92 * outer_mask)
		var d_w_sent := Vector2((wx + 495.0) * 0.95, (wz - 255.0) * 0.95).length()
		if d_w_sent < 195.0:
			h += pow(maxf(0.0, 1.0 - d_w_sent / 190.0), 1.78) * (46.0 + ridge_tex * 18.0) * outer_mask

		# E. SW Solstice Geothermal Hot Springs (-155, 275)
		var d_hs_bench := Vector2((x + 155.0) / 48.0, (z - 275.0) / 44.0).length()
		if d_hs_bench < 1.2:
			var hsb := 1.0 - _smoothstep(0.45, 1.16, d_hs_bench)
			h = lerpf(h, 12.6 + (fbm(x * 0.04, z * 0.04, 2) - 0.5) * 0.8, hsb * 0.88 * outer_mask)
		var d_hs_pool := Vector2(x + 155.0, z - 275.0).length()
		if d_hs_pool < 22.0:
			var hsp := 1.0 - _smoothstep(9.0, 21.0, d_hs_pool)
			h = minf(h, lerpf(h, 10.4, hsp * outer_mask))

		# F. Expanded 450..750m Progressive Outer Alpine Ring
		var far_mask := _smoothstep(380.0, 520.0, maxf(absf(x), absf(z)))
		if far_mask > 0.001:
			var south_valley_keep := 1.0
			if z > 340.0:
				var r_cx := river_center_x(z)
				south_valley_keep = _smoothstep(75.0, 200.0, absf(x - r_cx))
			var far_hills := (fbm(x * 0.0055 + 2.7, z * 0.0055 - 4.1, 4) - 0.35) * 34.0
			h += maxf(0.0, far_hills) * far_mask * lerpf(0.25, 1.0, south_valley_keep)
			var far_n := _smoothstep(-390.0, -690.0, wz)
			h += pow(far_n, 1.65) * (56.0 + ridge_tex * 34.0 + crag_cell * 9.0) * far_mask
			var far_ew := _smoothstep(450.0, 720.0, absf(wx)) * (1.0 - _smoothstep(380.0, 620.0, z) * 0.55)
			h += pow(far_ew, 1.70) * (28.0 + ridge_tex * 20.0) * far_mask

	# Erosion couloirs, angular rock edges & stepped granite cliff strata at higher altitude
	if h > 27.0:
		var alpine_t := _smoothstep(27.0, 50.0, h)
		var crag_relief := (crag_cell - 0.34) * 5.8 + (rock_detail - 0.44) * 5.0
		h += crag_relief * alpine_t
	if h > 34.0:
		var strata_phase := h * 0.42 + fbm(x * 0.025 + 1.9, z * 0.025 + 4.3, 2) * 4.5
		h -= sin(strata_phase) * 1.05 * _smoothstep(34.0, 58.0, h)

	# Keep non-lake/river ground comfortably above WATER_Y
	var near_lake := d_lake < 1.24
	var near_river := z > 22.0 and absf(x - river_center_x(z)) < river_half_width(z) * 1.45
	if not near_lake and not near_river and h < WATER_Y + 0.95:
		h = WATER_Y + 0.95 + (h - WATER_Y) * 0.15

	# Guarantee smooth Cave Approach Aprons & Mountain Overburden above cave ceilings
	for cave_var in CAVE_DEFS:
		var cave: Dictionary = cave_var
		var pts: Array = cave["points"]
		var portals: Array = cave["portals"]
		# Compute distance from interior cave spine and raise overburden well above ceiling
		for i in range(pts.size() - 1):
			var pa: Dictionary = pts[i]
			var pb: Dictionary = pts[i + 1]
			var ap: Vector3 = pa["pos"]
			var bp: Vector3 = pb["pos"]
			var seg := _dist_to_seg(x, z, ap.x, ap.z, bp.x, bp.z)
			var rx := lerpf(float(pa["rx"]), float(pb["rx"]), seg.y)
			var ceil_y := lerpf(ap.y + float(pa["ry"]), bp.y + float(pb["ry"]), seg.y)
			if seg.x < rx + 20.0:
				var end_clear := 1.0
				for pt_var in portals:
					var pt: Dictionary = pt_var
					var ppos: Vector3 = pt["pos"]
					var in_dir: Vector2 = pt["in_dir"]
					var along := Vector2(x - ppos.x, z - ppos.z).dot(in_dir)
					if along < 5.5:
						end_clear = minf(end_clear, _smoothstep(0.3, 4.8, along))
				var bur_w := (1.0 - _smoothstep(rx + 2.0, rx + 20.0, seg.x)) * end_clear
				if bur_w > 0.001:
					var ridge_top := ceil_y + 11.5 + rock_detail * 3.5
					h = maxf(h, lerpf(h, ridge_top, bur_w))
		# Approach apron flush with portal floor right in front of each cave mouth
		for pt_var in portals:
			var pt: Dictionary = pt_var
			var ppos: Vector3 = pt["pos"]
			var in_dir: Vector2 = pt["in_dir"]
			var side_dir := Vector2(-in_dir.y, in_dir.x)
			var rel := Vector2(x - ppos.x, z - ppos.z)
			var along := rel.dot(in_dir)
			var across := absf(rel.dot(side_dir))
			var prx := float(pt["rx"])
			if along >= -18.0 and along <= 1.2 and across <= prx + 8.5:
				var w_along := _smoothstep(-18.0, -3.5, along) * (1.0 - _smoothstep(-0.2, 1.4, along))
				var w_side := 1.0 - _smoothstep(prx * 0.9, prx + 8.5, across)
				var w := w_along * w_side
				if w > 0.001:
					h = lerpf(h, ppos.y, w * 0.92)

	return h
