extends SceneTree

const TEX_DIR := "res://assets/textures"
const SZ := 512

func _init() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(TEX_DIR))
	print("Generating Green Ash PBR & botanical textures into ", TEX_DIR)

	_gen_rock_maps()
	_gen_forest_maps()
	_gen_meadow_maps()
	_gen_cobble_maps()
	_gen_snow_maps()
	_gen_dirt_maps()
	_gen_asphalt_maps()
	_gen_spruce_bark_maps()
	_gen_birch_bark_maps()
	_gen_pine_bark_maps()

	_gen_spruce_bough()
	_gen_pine_cluster()
	_gen_ash_branch()
	_gen_fern_frond()
	_gen_grass_clump()
	_gen_reed()

	print("All PBR textures generated successfully.")
	quit(0)

func _save_png(img: Image, name: String) -> void:
	var path := ProjectSettings.globalize_path(TEX_DIR.path_join(name))
	img.save_png(path)

func _make_noise_bytes(seed_val: int, freq: float, ntype: FastNoiseLite.NoiseType, octaves: int = 4, fractal: FastNoiseLite.FractalType = FastNoiseLite.FRACTAL_FBM) -> PackedByteArray:
	var fn := FastNoiseLite.new()
	fn.seed = seed_val
	fn.frequency = freq
	fn.noise_type = ntype
	fn.fractal_type = fractal
	fn.fractal_octaves = octaves
	if ntype == FastNoiseLite.TYPE_CELLULAR:
		fn.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN
		fn.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	var img := fn.get_seamless_image(SZ, SZ, false, false, 0.12, false)
	return img.get_data()

func _save_pbr_pair(prefix: String, albedo: Image, height_bytes: PackedByteArray, normal_strength: float) -> void:
	_save_png(albedo, prefix + "_albedo.png")
	var h_img := Image.create_from_data(SZ, SZ, false, Image.FORMAT_L8, height_bytes)
	h_img.bump_map_to_normal_map(normal_strength)
	_save_png(h_img, prefix + "_normal.png")

func _gen_rock_maps() -> void:
	var fbm_l := _make_noise_bytes(102, 0.014, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 5)
	var ridged := _make_noise_bytes(104, 0.028, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 5, FastNoiseLite.FRACTAL_RIDGED)
	var grit := _make_noise_bytes(103, 0.11, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var cell := _make_noise_bytes(105, 0.032, FastNoiseLite.TYPE_CELLULAR, 1, FastNoiseLite.FRACTAL_NONE)

	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var rough := Image.create(SZ, SZ, false, Image.FORMAT_L8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)

	for i in range(SZ * SZ):
		var x := i % SZ
		var y := i / SZ
		var f := float(fbm_l[i]) / 255.0
		var r := float(ridged[i]) / 255.0
		var g := float(grit[i]) / 255.0
		var cv := float(cell[i]) / 255.0
		var cell_edge := _sstep(0.02, 0.28, cv)
		var crack := _sstep(0.14, 0.56, r)
		# Warped inclined granite strata bands
		var diag := float(y) * 0.85 + float(x) * 0.22 + (f - 0.5) * 62.0
		var strata_val := sin((diag / float(SZ)) * TAU * 7.0) * 0.5 + 0.5
		var joint := minf(cell_edge, crack)
		var h := clampf(r * 0.34 + cell_edge * 0.28 + f * 0.16 + g * 0.10 + strata_val * 0.12, 0.0, 1.0)
		hbytes[i] = int(h * 255.0)

		var slate := Color(0.18, 0.20, 0.23)
		var granite := Color(0.47, 0.48, 0.50)
		var base := slate.lerp(granite, clampf(f * 0.45 + g * 0.30 + strata_val * 0.25, 0.0, 1.0))
		if strata_val > 0.72:
			base = base.lerp(Color(0.46, 0.38, 0.30), 0.32)
		base = base * lerpf(0.44, 1.12, joint)
		if g > 0.74 and joint > 0.45:
			base = base.lerp(Color(0.58, 0.56, 0.50), 0.36)
		elif f > 0.68 and joint > 0.58:
			base = base.lerp(Color(0.20, 0.27, 0.14), 0.32)
		albedo.set_pixel(x, y, base)
		var r_val := clampf(0.95 - joint * 0.16 + (0.5 - g) * 0.12, 0.52, 0.98)
		rough.set_pixel(x, y, Color(r_val, r_val, r_val))

	_save_pbr_pair("rock", albedo, hbytes, 8.2)
	_save_png(rough, "rock_rough.png")

func _gen_forest_maps() -> void:
	var f1 := _make_noise_bytes(201, 0.016, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 5)
	var f2 := _make_noise_bytes(202, 0.08, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)

	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var h_float := PackedFloat32Array()
	h_float.resize(SZ * SZ)

	for i in range(SZ * SZ):
		var a := float(f1[i]) / 255.0
		var b := float(f2[i]) / 255.0
		var x := i % SZ
		var y := i / SZ
		var col := Color(0.11, 0.08, 0.05).lerp(Color(0.22, 0.16, 0.09), a)
		if a > 0.58:
			col = col.lerp(Color(0.13, 0.22, 0.08), (a - 0.58) * 1.9)
		col = col * lerpf(0.82, 1.15, b)
		albedo.set_pixel(x, y, col)
		h_float[i] = a * 0.55 + b * 0.45

	# Scatter thousands of seamless fallen pine needles & twigs
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	for _n in range(5200):
		var cx := rng.randf_range(0.0, float(SZ))
		var cy := rng.randf_range(0.0, float(SZ))
		var ang := rng.randf_range(0.0, TAU)
		var length := rng.randf_range(6.0, 15.0)
		var tone := rng.randf()
		var ncol := Color(0.28, 0.17, 0.08).lerp(Color(0.42, 0.27, 0.13), tone)
		if tone > 0.84:
			ncol = Color(0.16, 0.26, 0.10)
		for s in range(int(length)):
			var px := int(round(cx + cos(ang) * float(s))) % SZ
			var py := int(round(cy + sin(ang) * float(s))) % SZ
			if px < 0: px += SZ
			if py < 0: py += SZ
			albedo.set_pixel(px, py, ncol)
			h_float[py * SZ + px] = clampf(h_float[py * SZ + px] + 0.22, 0.0, 1.0)

	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for i in range(SZ * SZ):
		hbytes[i] = int(clampf(h_float[i], 0.0, 1.0) * 255.0)
	_save_pbr_pair("forest", albedo, hbytes, 3.6)

func _gen_meadow_maps() -> void:
	var f1 := _make_noise_bytes(301, 0.018, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 5)
	var f2 := _make_noise_bytes(302, 0.095, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)

	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for i in range(SZ * SZ):
		var a := float(f1[i]) / 255.0
		var b := float(f2[i]) / 255.0
		var x := i % SZ
		var y := i / SZ
		var col := Color(0.13, 0.24, 0.08).lerp(Color(0.24, 0.36, 0.12), a)
		col = col.lerp(Color(0.29, 0.28, 0.13), _sstep(0.68, 0.95, b) * 0.45)
		col = col * lerpf(0.84, 1.12, b)
		albedo.set_pixel(x, y, col)
		hbytes[i] = int(clampf(a * 0.45 + b * 0.55, 0.0, 1.0) * 255.0)
	_save_pbr_pair("meadow", albedo, hbytes, 2.8)

func _gen_cobble_maps() -> void:
	var c1 := _make_noise_bytes(401, 0.036, FastNoiseLite.TYPE_CELLULAR, 1, FastNoiseLite.FRACTAL_NONE)
	var f1 := _make_noise_bytes(402, 0.06, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)

	for i in range(SZ * SZ):
		var stone := _sstep(0.01, 0.32, float(c1[i]) / 255.0)
		var tint := float(f1[i]) / 255.0
		var x := i % SZ
		var y := i / SZ
		var pebble := Color(0.26, 0.25, 0.23).lerp(Color(0.46, 0.43, 0.38), tint)
		var silt := Color(0.17, 0.15, 0.12)
		albedo.set_pixel(x, y, silt.lerp(pebble, stone))
		hbytes[i] = int(clampf(stone * 0.8 + tint * 0.2, 0.0, 1.0) * 255.0)
	_save_pbr_pair("cobble", albedo, hbytes, 4.8)

func _gen_snow_maps() -> void:
	var f1 := _make_noise_bytes(501, 0.015, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var f2 := _make_noise_bytes(502, 0.08, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 3)
	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for i in range(SZ * SZ):
		var a := float(f1[i]) / 255.0
		var b := float(f2[i]) / 255.0
		var x := i % SZ
		var y := i / SZ
		var col := Color(0.80, 0.85, 0.92).lerp(Color(0.95, 0.97, 1.0), clampf(a * 0.7 + b * 0.3, 0.0, 1.0))
		albedo.set_pixel(x, y, col)
		hbytes[i] = int(clampf(a * 0.65 + b * 0.35, 0.0, 1.0) * 255.0)
	_save_pbr_pair("snow", albedo, hbytes, 1.8)

func _gen_dirt_maps() -> void:
	var f1 := _make_noise_bytes(601, 0.025, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 5)
	var f2 := _make_noise_bytes(602, 0.14, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 3)
	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for i in range(SZ * SZ):
		var a := float(f1[i]) / 255.0
		var b := float(f2[i]) / 255.0
		var x := i % SZ
		var y := i / SZ
		var col := Color(0.24, 0.17, 0.10).lerp(Color(0.39, 0.29, 0.18), a)
		if b > 0.74:
			col = col.lerp(Color(0.46, 0.43, 0.38), 0.5)
		albedo.set_pixel(x, y, col)
		hbytes[i] = int(clampf(a * 0.5 + b * 0.5, 0.0, 1.0) * 255.0)
	_save_pbr_pair("dirt", albedo, hbytes, 3.2)

func _gen_asphalt_maps() -> void:
	var f1 := _make_noise_bytes(701, 0.18, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for i in range(SZ * SZ):
		var a := float(f1[i]) / 255.0
		var x := i % SZ
		var y := i / SZ
		var v := lerpf(0.11, 0.21, a)
		albedo.set_pixel(x, y, Color(v, v * 1.02, v * 1.06))
		hbytes[i] = f1[i]
	_save_pbr_pair("asphalt", albedo, hbytes, 2.2)

func _gen_spruce_bark_maps() -> void:
	var fn := FastNoiseLite.new()
	fn.seed = 801
	fn.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	fn.frequency = 0.035
	fn.fractal_octaves = 5
	var raw := fn.get_seamless_image(SZ, SZ, false, false, 0.15, false).get_data()

	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for y in range(SZ):
		for x in range(SZ):
			var ridge_sample := raw[y * SZ + ((x * 2) % SZ)]
			var vertical := sin(float(x) / float(SZ) * TAU * 14.0 + (float(raw[y * SZ + x]) / 255.0) * 4.5) * 0.5 + 0.5
			var plate := clampf(vertical * 0.65 + (float(ridge_sample) / 255.0) * 0.35, 0.0, 1.0)
			var col := Color(0.14, 0.10, 0.07).lerp(Color(0.32, 0.23, 0.17), plate)
			albedo.set_pixel(x, y, col)
			hbytes[y * SZ + x] = int(plate * 255.0)
	_save_pbr_pair("spruce_bark", albedo, hbytes, 4.2)

func _gen_birch_bark_maps() -> void:
	var f1 := _make_noise_bytes(901, 0.025, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for y in range(SZ):
		for x in range(SZ):
			var idx := y * SZ + x
			var n := float(f1[idx]) / 255.0
			var horiz := float(f1[((y * 5) % SZ) * SZ + (x / 4)]) / 255.0
			var lenticel := 1.0 - _sstep(0.62, 0.72, horiz)
			var col := Color(0.72, 0.70, 0.66).lerp(Color(0.88, 0.86, 0.82), n) * lerpf(0.28, 1.0, lenticel)
			albedo.set_pixel(x, y, col)
			hbytes[idx] = int(clampf(n * 0.5 + lenticel * 0.5, 0.0, 1.0) * 255.0)
	_save_pbr_pair("birch_bark", albedo, hbytes, 2.8)

func _gen_pine_bark_maps() -> void:
	var cell := _make_noise_bytes(951, 0.026, FastNoiseLite.TYPE_CELLULAR, 2, FastNoiseLite.FRACTAL_NONE)
	var f1 := _make_noise_bytes(952, 0.04, FastNoiseLite.TYPE_SIMPLEX_SMOOTH, 4)
	var albedo := Image.create(SZ, SZ, false, Image.FORMAT_RGB8)
	var hbytes := PackedByteArray()
	hbytes.resize(SZ * SZ)
	for y in range(SZ):
		for x in range(SZ):
			var idx := y * SZ + x
			var plate := _sstep(0.03, 0.28, float(cell[idx]) / 255.0)
			var grain := float(f1[idx]) / 255.0
			var fissure := 1.0 - plate
			var col := Color(0.16, 0.09, 0.06).lerp(Color(0.46, 0.28, 0.17), plate * (0.65 + grain * 0.35))
			col = col * lerpf(1.0, 0.48, fissure * 0.7)
			albedo.set_pixel(x, y, col)
			hbytes[idx] = int(clampf(plate * 0.72 + grain * 0.28, 0.0, 1.0) * 255.0)
	_save_pbr_pair("pine_bark", albedo, hbytes, 4.4)

# --- Botanical Alpha-Cutout Generators ---

func _draw_thick_line(img: Image, hbuf: PackedFloat32Array, p0: Vector2, p1: Vector2, r0: float, r1: float, c0: Color, c1: Color, h_val: float) -> void:
	var dist := p0.distance_to(p1)
	var steps := maxi(1, int(ceil(dist * 1.6)))
	for s in range(steps + 1):
		var t := float(s) / float(steps)
		var p := p0.lerp(p1, t)
		var r := lerpf(r0, r1, t)
		var col := c0.lerp(c1, t)
		var ri := int(ceil(r))
		for dy in range(-ri, ri + 1):
			for dx in range(-ri, ri + 1):
				var px := int(round(p.x)) + dx
				var py := int(round(p.y)) + dy
				if px < 0 or px >= SZ or py < 0 or py >= SZ:
					continue
				var d := Vector2(float(dx), float(dy)).length()
				if d <= r:
					var alpha := clampf((r - d + 0.8) / 1.2, 0.0, 1.0)
					var prev := img.get_pixel(px, py)
					if alpha >= prev.a * 0.9:
						var shade := col * lerpf(0.78, 1.08, 1.0 - d / maxf(0.1, r))
						img.set_pixel(px, py, Color(shade.r, shade.g, shade.b, maxf(prev.a, alpha)))
						hbuf[py * SZ + px] = maxf(hbuf[py * SZ + px], h_val * (1.0 - d / maxf(0.2, r * 1.4)))

func _bleed_alpha_rgb(img: Image) -> void:
	# Prevent dark mipmap borders on alpha-cutout foliage by bleeding opaque RGB into transparent neighbors
	var cur := img.duplicate() as Image
	for _pass in range(4):
		var nxt := cur.duplicate() as Image
		for y in range(1, SZ - 1):
			for x in range(1, SZ - 1):
				var c := cur.get_pixel(x, y)
				if c.a > 0.05:
					continue
				var sum := Color(0, 0, 0, 0)
				var cnt := 0.0
				for oy in [-1, 0, 1]:
					for ox in [-1, 0, 1]:
						var nb := cur.get_pixel(x + ox, y + oy)
						if nb.a > 0.15:
							sum += Color(nb.r, nb.g, nb.b, 0.0)
							cnt += 1.0
				if cnt > 0.0:
					sum /= cnt
					nxt.set_pixel(x, y, Color(sum.r, sum.g, sum.b, 0.0))
		cur = nxt
	img.copy_from(cur)

func _save_botanical(prefix: String, img: Image, hbuf: PackedFloat32Array, norm_str: float) -> void:
	_bleed_alpha_rgb(img)
	_save_png(img, prefix + "_albedo.png")
	var hb := PackedByteArray()
	hb.resize(SZ * SZ)
	for i in range(SZ * SZ):
		hb[i] = int(clampf(hbuf[i], 0.0, 1.0) * 255.0)
	var h_img := Image.create_from_data(SZ, SZ, false, Image.FORMAT_L8, hb)
	h_img.bump_map_to_normal_map(norm_str)
	_save_png(h_img, prefix + "_normal.png")

func _gen_spruce_bough() -> void:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.11, 0.21, 0.10, 0.0))
	var hbuf := PackedFloat32Array()
	hbuf.resize(SZ * SZ)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4107

	var bark := Color(0.26, 0.17, 0.10, 1.0)
	var needle_base := Color(0.07, 0.17, 0.07, 1.0)
	var needle_tip := Color(0.19, 0.35, 0.14, 1.0)

	# Asymmetric organic curving main bough + layered secondary & tertiary needle-packed shoots
	var twigs := [
		[Vector2(256, 496), Vector2(262, 32)],
		[Vector2(256, 425), Vector2(88, 305)],
		[Vector2(258, 405), Vector2(432, 278)],
		[Vector2(258, 330), Vector2(96, 205)],
		[Vector2(260, 310), Vector2(418, 178)],
		[Vector2(260, 235), Vector2(132, 118)],
		[Vector2(261, 212), Vector2(384, 102)],
		[Vector2(261, 140), Vector2(182, 54)],
		[Vector2(262, 128), Vector2(335, 48)]
	]
	# Sub-twigs for dense bushy natural conifer fullness
	var sub_twigs := []
	for t_idx in range(1, twigs.size()):
		var ta: Vector2 = twigs[t_idx][0]
		var tb: Vector2 = twigs[t_idx][1]
		var dir := (tb - ta).normalized()
		var n := Vector2(-dir.y, dir.x)
		for f in [0.42, 0.72]:
			var sp := ta.lerp(tb, f)
			var sgn := 1.0 if (t_idx % 2 == 1) else -1.0
			var sd: Vector2 = (dir * 0.65 + n * sgn * 0.75).normalized()
			sub_twigs.append([sp, sp + sd * rng.randf_range(52.0, 88.0)])
	twigs.append_array(sub_twigs)

	for tw in twigs:
		var a: Vector2 = tw[0]
		var b: Vector2 = tw[1]
		var dir := (b - a).normalized()
		var n := Vector2(-dir.y, dir.x)
		var len_t := a.distance_to(b)
		var n_count := int(len_t * 1.15)
		for k in range(n_count):
			var frac := float(k) / float(maxi(1, n_count))
			var pt := a.lerp(b, frac)
			for side in [-1.0, 1.0]:
				var n_len := rng.randf_range(18.0, 38.0) * (1.0 - frac * 0.25)
				var ndir: Vector2 = (dir * rng.randf_range(0.55, 0.85) + n * side * rng.randf_range(0.50, 0.90)).normalized()
				var c0 := needle_base * rng.randf_range(0.80, 1.12)
				var c1 := needle_tip * rng.randf_range(0.85, 1.18)
				_draw_thick_line(img, hbuf, pt, pt + ndir * n_len, 2.5, 1.0, c0, c1, 0.68)
		_draw_thick_line(img, hbuf, a, b, 5.2, 1.8, bark, bark * 1.1, 0.95)

	_save_botanical("spruce_bough", img, hbuf, 3.2)

func _gen_pine_cluster() -> void:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.10, 0.20, 0.08, 0.0))
	var hbuf := PackedFloat32Array()
	hbuf.resize(SZ * SZ)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4155

	var bark := Color(0.36, 0.20, 0.12, 1.0)
	var n_dark := Color(0.08, 0.18, 0.07, 1.0)
	var n_bright := Color(0.22, 0.36, 0.14, 1.0)

	# Gnarled pine twig clusters with long radiating needle tufts
	var hubs := [
		Vector2(256, 360), Vector2(150, 260), Vector2(368, 250),
		Vector2(195, 145), Vector2(325, 138), Vector2(258, 95)
	]
	for hub in hubs:
		_draw_thick_line(img, hbuf, Vector2(256, 495), hub, 6.0, 3.0, bark, bark * 1.15, 0.95)
	for hub in hubs:
		for _i in range(68):
			var ang := rng.randf_range(-PI * 0.95, 0.15) - PI * 0.05
			var dir := Vector2(cos(ang), sin(ang))
			var len_n := rng.randf_range(58.0, 118.0)
			var c0 := n_dark * rng.randf_range(0.82, 1.12)
			var c1 := n_bright * rng.randf_range(0.86, 1.18)
			var base: Vector2 = hub + Vector2(rng.randf_range(-18.0, 18.0), rng.randf_range(-16.0, 16.0))
			_draw_thick_line(img, hbuf, base, base + dir * len_n, 2.4, 0.9, c0, c1, 0.72)

	_save_botanical("pine_cluster", img, hbuf, 3.0)

func _gen_ash_branch() -> void:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.20, 0.32, 0.12, 0.0))
	var hbuf := PackedFloat32Array()
	hbuf.resize(SZ * SZ)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4207

	var twig_col := Color(0.32, 0.25, 0.17, 1.0)
	var twigs := [
		[Vector2(256, 498), Vector2(248, 65)],
		[Vector2(254, 420), Vector2(92, 268)],
		[Vector2(255, 385), Vector2(422, 232)],
		[Vector2(252, 305), Vector2(88, 145)],
		[Vector2(253, 275), Vector2(414, 128)],
		[Vector2(250, 195), Vector2(146, 58)],
		[Vector2(250, 178), Vector2(362, 52)]
	]

	for tw in twigs:
		var a: Vector2 = tw[0]
		var b: Vector2 = tw[1]
		_draw_thick_line(img, hbuf, a, b, 3.8, 1.4, twig_col, twig_col * 1.15, 0.9)
		var dir := (b - a).normalized()
		var n := Vector2(-dir.y, dir.x)
		for k in range(1, 9):
			var frac := float(k) / 9.0
			var pt := a.lerp(b, frac)
			for side in [-1.0, 1.0]:
				var l_ang: Vector2 = (dir * rng.randf_range(0.35, 0.72) + n * side * rng.randf_range(0.55, 0.95)).normalized()
				var l_len := rng.randf_range(34.0, 62.0) * (1.0 - frac * 0.22)
				var leaf_c0 := Color(0.16, 0.31, 0.10, 1.0) * rng.randf_range(0.80, 1.15)
				var leaf_c1 := Color(0.32, 0.46, 0.16, 1.0) * rng.randf_range(0.84, 1.18)
				_draw_leaf_shape(img, hbuf, pt + Vector2(rng.randf_range(-6.0, 6.0), rng.randf_range(-6.0, 6.0)), l_ang, l_len, l_len * 0.42, leaf_c0, leaf_c1)

	_save_botanical("ash_branch", img, hbuf, 2.8)

func _draw_leaf_shape(img: Image, hbuf: PackedFloat32Array, origin: Vector2, dir: Vector2, length: float, half_w: float, c0: Color, c1: Color) -> void:
	var perp := Vector2(-dir.y, dir.x)
	var steps := int(ceil(length * 1.5))
	for s in range(steps + 1):
		var t := float(s) / float(maxi(1, steps))
		var width := sin(pow(t, 0.72) * PI) * half_w
		var center := origin + dir * (t * length)
		var iw := int(ceil(width))
		for w in range(-iw, iw + 1):
			var p := center + perp * float(w)
			var px := int(round(p.x))
			var py := int(round(p.y))
			if px < 0 or px >= SZ or py < 0 or py >= SZ:
				continue
			var edge_f := absf(float(w)) / maxf(0.1, width)
			var col := c0.lerp(c1, t * 0.8 + edge_f * 0.2)
			# Central midrib vein slightly brighter/raised
			var vein := 1.0 if absf(float(w)) < 1.2 else 0.0
			col = col.lerp(c1 * 1.18, vein * 0.45)
			img.set_pixel(px, py, Color(col.r, col.g, col.b, 1.0))
			hbuf[py * SZ + px] = maxf(hbuf[py * SZ + px], 0.55 + (1.0 - edge_f) * 0.2 + vein * 0.2)

func _gen_fern_frond() -> void:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.16, 0.30, 0.11, 0.0))
	var hbuf := PackedFloat32Array()
	hbuf.resize(SZ * SZ)

	var stem_col := Color(0.24, 0.32, 0.12, 1.0)
	_draw_thick_line(img, hbuf, Vector2(256, 502), Vector2(256, 28), 4.5, 1.2, stem_col, stem_col * 1.15, 0.9)

	for i in range(26):
		var t := float(i) / 25.0
		var y := lerpf(465.0, 44.0, t)
		var span := sin(pow(t, 0.65) * PI * 0.92) * 185.0 + 18.0
		for side in [-1.0, 1.0]:
			var dir := Vector2(side * 0.94, -0.34).normalized()
			var c0 := Color(0.13, 0.27, 0.09, 1.0)
			var c1 := Color(0.26, 0.44, 0.14, 1.0)
			_draw_leaf_shape(img, hbuf, Vector2(256, y), dir, span, 14.0 * (1.0 - t * 0.55), c0, c1)

	_save_botanical("fern_frond", img, hbuf, 2.8)

func _gen_grass_clump() -> void:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.20, 0.34, 0.12, 0.0))
	var hbuf := PackedFloat32Array()
	hbuf.resize(SZ * SZ)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4400

	for i in range(28):
		var bx := lerpf(135.0, 375.0, float(i) / 27.0) + rng.randf_range(-12.0, 12.0)
		var lean := (bx - 256.0) * rng.randf_range(0.45, 1.15) + rng.randf_range(-35.0, 35.0)
		var top_y := rng.randf_range(38.0, 210.0)
		var c0 := Color(0.12, 0.23, 0.07, 1.0) * rng.randf_range(0.85, 1.15)
		var c1 := Color(0.32, 0.46, 0.16, 1.0) if rng.randf() > 0.18 else Color(0.48, 0.44, 0.20, 1.0)
		var p0 := Vector2(bx, 508.0)
		var p1 := Vector2(bx + lean * 0.42, lerpf(508.0, top_y, 0.52))
		var p2 := Vector2(bx + lean, top_y)
		_draw_thick_line(img, hbuf, p0, p1, 6.2, 4.0, c0, c0.lerp(c1, 0.5), 0.7)
		_draw_thick_line(img, hbuf, p1, p2, 4.0, 0.9, c0.lerp(c1, 0.5), c1, 0.7)

	_save_botanical("grass_clump", img, hbuf, 2.2)

func _gen_reed() -> void:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.24, 0.33, 0.14, 0.0))
	var hbuf := PackedFloat32Array()
	hbuf.resize(SZ * SZ)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4500

	for i in range(18):
		var bx := lerpf(175.0, 335.0, float(i) / 17.0) + rng.randf_range(-10.0, 10.0)
		var lean := (bx - 256.0) * rng.randf_range(0.35, 0.95) + rng.randf_range(-24.0, 24.0)
		var top_y := rng.randf_range(26.0, 165.0)
		var c0 := Color(0.14, 0.24, 0.09, 1.0)
		var c1 := Color(0.36, 0.44, 0.18, 1.0) if rng.randf() > 0.25 else Color(0.55, 0.48, 0.22, 1.0)
		var p0 := Vector2(bx, 508.0)
		var p1 := Vector2(bx + lean * 0.45, lerpf(508.0, top_y, 0.5))
		var p2 := Vector2(bx + lean, top_y)
		_draw_thick_line(img, hbuf, p0, p1, 4.8, 3.2, c0, c0.lerp(c1, 0.5), 0.7)
		_draw_thick_line(img, hbuf, p1, p2, 3.2, 1.0, c0.lerp(c1, 0.5), c1, 0.7)
		if i % 5 == 0:
			var cat_a := p1.lerp(p2, 0.52)
			var cat_b := p1.lerp(p2, 0.78)
			_draw_thick_line(img, hbuf, cat_a, cat_b, 8.5, 8.0, Color(0.28, 0.16, 0.09, 1.0), Color(0.34, 0.20, 0.11, 1.0), 0.95)

	_save_botanical("reed", img, hbuf, 2.4)

func _sstep(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
