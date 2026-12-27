extends SceneTree

func _init() -> void:
	var diff_path := ProjectSettings.globalize_path("res://assets/models/hiker_character_Ch03_1001_Diffuse.png")
	var norm_path := ProjectSettings.globalize_path("res://assets/models/hiker_character_Ch03_1001_Normal.png")
	var out_diff := ProjectSettings.globalize_path("res://assets/models/hiker_alpine_diffuse.png")
	var out_norm := ProjectSettings.globalize_path("res://assets/models/hiker_alpine_normal.png")
	var out_rough := ProjectSettings.globalize_path("res://assets/models/hiker_alpine_rough.png")

	var img := Image.load_from_file(diff_path)
	var nimg := Image.load_from_file(norm_path)
	if img == null or nimg == null:
		push_error("Failed to load hiker base textures.")
		quit(1)
		return

	if img.is_compressed():
		img.decompress()
	if nimg.is_compressed():
		nimg.decompress()
	img.convert(Image.FORMAT_RGBA8)
	nimg.convert(Image.FORMAT_RGB8)

	var w := img.get_width()
	var h := img.get_height()
	if nimg.get_width() != w or nimg.get_height() != h:
		nimg.resize(w, h, Image.INTERPOLATE_BILINEAR)

	var rimg := Image.create(w, h, false, Image.FORMAT_L8)

	for y in range(h):
		var v := float(y) / float(maxi(1, h - 1))
		for x in range(w):
			var u := float(x) / float(maxi(1, w - 1))
			var c := img.get_pixel(x, y)
			var nc := nimg.get_pixel(x, y)
			var r := c.r
			var g := c.g
			var b := c.b
			var luma := r * 0.299 + g * 0.587 + b * 0.114
			var sat := maxf(r, maxf(g, b)) - minf(r, minf(g, b))
			var in_face := (u > 0.74 and v < 0.30)
			var weave := (sin(float(x) * 1.45) * cos(float(y) * 1.45)) * 0.03
			var weave_nx := cos(float(x) * 1.45) * 0.05
			var weave_ny := sin(float(y) * 1.45) * 0.05

			var new_c := c
			var rough := 0.58
			var apply_weave := false

			if in_face:
				new_c = c
				rough = 0.58
			elif r > 0.55 and g > 0.45 and (r + g) * 0.5 - b > 0.22 and g > b + 0.18:
				var shade := clampf(luma * 1.15, 0.45, 1.18) + weave
				new_c = Color(0.56 * shade, 0.22 * shade, 0.11 * shade, c.a)
				rough = 0.86
				apply_weave = true
			elif b > r + 0.10 and g > r + 0.08:
				var shade := clampf(luma * 1.20, 0.45, 1.15) + weave * 0.7
				new_c = Color(0.24 * shade, 0.27 * shade, 0.30 * shade, c.a)
				rough = 0.80
				apply_weave = true
			elif r > 0.55 and r - g > 0.28 and r - b > 0.28:
				var shade := clampf(luma * 1.50, 0.45, 1.15)
				new_c = Color(0.32 * shade, 0.18 * shade, 0.11 * shade, c.a)
				rough = 0.82
			elif absf(r - g) < 0.06 and absf(g - b) < 0.06 and luma > 0.32 and luma < 0.78:
				var shade := clampf(luma / 0.52, 0.55, 1.20) + weave
				new_c = Color(0.26 * shade, 0.30 * shade, 0.26 * shade, c.a)
				rough = 0.90
				apply_weave = true
			elif luma > 0.76 and sat < 0.12:
				new_c = Color(0.54 + weave * 0.5, 0.51 + weave * 0.5, 0.46 + weave * 0.5, c.a)
				rough = 0.92
			elif maxf(r, maxf(g, b)) < 0.26:
				var shade := 1.0 + weave * 0.8
				new_c = Color(r * shade, g * shade, b * shade, c.a)
				rough = 0.88
				if not (u > 0.48 and v < 0.42):
					apply_weave = true
			else:
				new_c = c
				rough = 0.58

			img.set_pixel(x, y, Color(clampf(new_c.r, 0.0, 1.0), clampf(new_c.g, 0.0, 1.0), clampf(new_c.b, 0.0, 1.0), new_c.a))
			rimg.set_pixel(x, y, Color(rough, rough, rough, 1.0))
			if apply_weave:
				nimg.set_pixel(x, y, Color(clampf(nc.r + weave_nx, 0.0, 1.0), clampf(nc.g + weave_ny, 0.0, 1.0), nc.b, 1.0))

	img.save_png(out_diff)
	nimg.save_png(out_norm)
	rimg.save_png(out_rough)
	print("Saved hiker_alpine textures (%dx%d)." % [w, h])
	quit(0)
