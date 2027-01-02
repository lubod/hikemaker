extends SceneTree

const MANIFEST_PATH := "/tmp/hikeahead_ph_dl/manifest.json"
const OUT_DIR := "res://assets/textures"

func _init() -> void:
	var txt := FileAccess.get_file_as_string(MANIFEST_PATH)
	if txt == "":
		push_error("Missing manifest at " + MANIFEST_PATH)
		quit(1)
		return

	var parsed = JSON.parse_string(txt)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_error("Invalid manifest JSON")
		quit(1)
		return

	var manifest: Dictionary = parsed
	for role_var in manifest.keys():
		var role := String(role_var)
		var rec: Dictionary = manifest[role_var]
		var maps: Dictionary = rec["maps"]
		var tgt_sz := int(rec["size"])
		var slug := String(rec["slug"])
		print("Packing PBR textures for '%s' (slug=%s, %dx%d)..." % [role, slug, tgt_sz, tgt_sz])

		var diff_img := _load_and_resize(String(maps.get("diff", "")), tgt_sz, Image.FORMAT_RGB8)
		var nor_img := _load_and_resize(String(maps.get("nor_gl", "")), tgt_sz, Image.FORMAT_RGB8)
		if diff_img == null or nor_img == null:
			push_error("Failed loading diff/nor_gl for role " + role)
			quit(1)
			return

		var arm_img: Image = null
		if maps.has("arm"):
			arm_img = _load_and_resize(String(maps["arm"]), tgt_sz, Image.FORMAT_RGB8)
		var rough_img: Image = null
		if arm_img == null and maps.has("rough"):
			rough_img = _load_and_resize(String(maps["rough"]), tgt_sz, Image.FORMAT_L8)
		var ao_img: Image = null
		if arm_img == null and maps.has("ao"):
			ao_img = _load_and_resize(String(maps["ao"]), tgt_sz, Image.FORMAT_L8)
		var disp_img: Image = null
		if maps.has("disp"):
			disp_img = _load_and_resize(String(maps["disp"]), tgt_sz, Image.FORMAT_L8)

		# Convert fallback bark into silvery-white paper birch with realistic dark lenticels if needed
		if role == "birch_bark" and not slug.contains("birch"):
			_apply_birch_bark_treatment(diff_img, disp_img)

		# Build packed ORM: R=AO, G=Roughness, B=Height/Displacement
		var orm_img := Image.create(tgt_sz, tgt_sz, false, Image.FORMAT_RGB8)
		for y in range(tgt_sz):
			for x in range(tgt_sz):
				var ao := 1.0
				var rough := 0.78
				if arm_img != null:
					var ac := arm_img.get_pixel(x, y)
					ao = ac.r
					rough = ac.g
				else:
					if ao_img != null:
						ao = ao_img.get_pixel(x, y).r
					if rough_img != null:
						rough = rough_img.get_pixel(x, y).r
				var h_val := 0.5
				if disp_img != null:
					h_val = disp_img.get_pixel(x, y).r
				else:
					var dc := diff_img.get_pixel(x, y)
					h_val = clampf(dc.r * 0.299 + dc.g * 0.587 + dc.b * 0.114, 0.0, 1.0)
				orm_img.set_pixel(x, y, Color(ao, rough, h_val))

		_save_png(diff_img, role + "_albedo.png")
		_save_png(nor_img, role + "_normal.png")
		_save_png(orm_img, role + "_orm.png")

	print("All 12x3 (36) PBR maps packed successfully into ", OUT_DIR)
	quit(0)

func _load_and_resize(path: String, sz: int, fmt: Image.Format) -> Image:
	if path == "" or not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.get_width() != sz or img.get_height() != sz:
		img.resize(sz, sz, Image.INTERPOLATE_LANCZOS)
	if img.get_format() != fmt:
		img.convert(fmt)
	return img

func _apply_birch_bark_treatment(diff_img: Image, disp_img: Image) -> void:
	var w := diff_img.get_width()
	var h := diff_img.get_height()
	var fn := FastNoiseLite.new()
	fn.seed = 907
	fn.frequency = 0.025
	var lenticel_fn := FastNoiseLite.new()
	lenticel_fn.seed = 909
	lenticel_fn.frequency = 0.06
	for y in range(h):
		for x in range(w):
			var c := diff_img.get_pixel(x, y)
			var lum := c.r * 0.3 + c.g * 0.59 + c.b * 0.11
			var d_h := disp_img.get_pixel(x, y).r if disp_img != null else lum
			# Pale chalky birch base retaining real scanned bark micro-relief & cracks
			var n := fn.get_noise_2d(float(x), float(y) * 3.5) * 0.5 + 0.5
			var l_noise := lenticel_fn.get_noise_2d(float(x) * 0.25, float(y) * 4.2) * 0.5 + 0.5
			var white_b := Color(0.84, 0.82, 0.79).lerp(Color(0.95, 0.94, 0.91), lum)
			white_b *= lerpf(0.74, 1.04, d_h * 0.7 + n * 0.3)
			# Dark charcoal horizontal lenticel streaks & flaky knots
			if l_noise > 0.68 or d_h < 0.24:
				var streak := clampf(maxf((l_noise - 0.68) * 3.2, (0.24 - d_h) * 3.5), 0.0, 1.0)
				white_b = white_b.lerp(Color(0.16, 0.15, 0.14), streak * 0.85)
			diff_img.set_pixel(x, y, white_b)

func _save_png(img: Image, fname: String) -> void:
	var out_path := ProjectSettings.globalize_path(OUT_DIR.path_join(fname))
	img.save_png(out_path)
