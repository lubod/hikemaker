class_name AtmosphereSystem
extends Node3D

signal thunder_triggered(intensity: float)

const WEATHER_ORDER := ["clear", "mist", "rain", "storm", "snow", "auto"]
const AUTO_SEQUENCE := ["clear", "mist", "rain", "storm", "clear", "snow"]
const QUALITY_ORDER := ["high", "laptop", "low", "ultra"]
const WEATHER_PRESETS := {
	"clear": {
		"cloud_cover": 0.34, "storm_darkness": 0.0, "haze_amount": 0.02,
		"fog_amount": 0.0, "rain_amount": 0.0, "snow_amount": 0.0,
		"wind_level": 1.0, "wetness": 0.0, "snow_cover": 0.0
	},
	"mist": {
		"cloud_cover": 0.68, "storm_darkness": 0.14, "haze_amount": 0.78,
		"fog_amount": 0.92, "rain_amount": 0.0, "snow_amount": 0.0,
		"wind_level": 0.65, "wetness": 0.22, "snow_cover": 0.0
	},
	"rain": {
		"cloud_cover": 0.86, "storm_darkness": 0.48, "haze_amount": 0.45,
		"fog_amount": 0.42, "rain_amount": 0.72, "snow_amount": 0.0,
		"wind_level": 1.65, "wetness": 0.82, "snow_cover": 0.0
	},
	"storm": {
		"cloud_cover": 0.96, "storm_darkness": 0.90, "haze_amount": 0.58,
		"fog_amount": 0.56, "rain_amount": 1.0, "snow_amount": 0.0,
		"wind_level": 2.75, "wetness": 1.0, "snow_cover": 0.0
	},
	"snow": {
		"cloud_cover": 0.84, "storm_darkness": 0.22, "haze_amount": 0.62,
		"fog_amount": 0.58, "rain_amount": 0.0, "snow_amount": 1.0,
		"wind_level": 1.35, "wetness": 0.08, "snow_cover": 0.90
	}
}

var world_env: WorldEnvironment
var env: Environment
var cam_attr: CameraAttributesPractical
var sky_mat: ShaderMaterial
var sun: DirectionalLight3D
var _filmic_lut_3d: ImageTexture3D = null

var time_of_day := 9.2
var in_gorges := false # a map of narrow gorges
var auto_cycle := false
var sky_time := 0.0

var weather_mode := "clear"
var active_weather := "clear"
var quality_preset := "high"
var real_tatry_mode := false
var auto_timer := 0.0
var auto_idx := 0

var cloud_cover := 0.34
var storm_darkness := 0.0
var haze_amount := 0.02
var fog_amount := 0.0
var _above_haze := 0.0
var rain_amount := 0.0
var snow_amount := 0.0
var wind_level := 1.0
var wetness := 0.0
var snow_cover := 0.0
var wind_time := 0.0
var lightning_flash := 0.0
var lightning_cd := 4.5

var rain_particles: GPUParticles3D
var rain_proc_mat: ParticleProcessMaterial
var rain_quad_mat: StandardMaterial3D
var snow_particles: GPUParticles3D
var snow_proc_mat: ParticleProcessMaterial
var snow_quad_mat: StandardMaterial3D
var mist_volumes: Array[FogVolume] = []

func _ready() -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = load("res://shaders/sky_alpine.gdshader")

	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
	sky.radiance_size = Sky.RADIANCE_SIZE_128

	env = Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 0.90
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.10
	env.adjustment_saturation = 1.06
	_filmic_lut_3d = _load_filmic_lut_3d("res://assets/textures/lut_alpine_filmic.png")
	if _filmic_lut_3d != null:
		env.adjustment_color_correction = _filmic_lut_3d
	env.ssao_enabled = true
	env.ssao_radius = 1.6
	env.ssao_intensity = 1.65
	env.ssil_enabled = false
	env.ssil_radius = 6.5
	env.ssil_intensity = 0.85
	env.ssr_enabled = true
	env.ssr_max_steps = 28
	env.ssr_fade_in = 0.15
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.35
	env.sdfgi_enabled = true
	env.sdfgi_use_occlusion = true
	env.sdfgi_bounce_feedback = 0.55
	env.sdfgi_cascades = 3
	env.sdfgi_min_cell_size = 0.50
	env.sdfgi_energy = 0.42
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_bloom = 0.08
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = 0.000075
	env.fog_height = 15.0
	env.fog_height_density = 0.0
	env.fog_sky_affect = 0.06
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.00014
	env.volumetric_fog_albedo = Color(0.92, 0.95, 1.0)
	env.volumetric_fog_anisotropy = 0.72
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 0.65
	env.volumetric_fog_length = 260.0

	world_env = WorldEnvironment.new()
	world_env.environment = env
	cam_attr = CameraAttributesPractical.new()
	cam_attr.exposure_multiplier = 1.0
	cam_attr.auto_exposure_enabled = true
	cam_attr.auto_exposure_scale = 0.36
	cam_attr.auto_exposure_speed = 6.0
	cam_attr.auto_exposure_min_sensitivity = 76.0
	cam_attr.auto_exposure_max_sensitivity = 148.0
	cam_attr.dof_blur_far_enabled = true
	cam_attr.dof_blur_far_distance = 520.0
	cam_attr.dof_blur_far_transition = 300.0
	cam_attr.dof_blur_amount = 0.012
	world_env.camera_attributes = cam_attr
	add_child(world_env)

	sun = DirectionalLight3D.new()
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 220.0
	sun.directional_shadow_split_1 = 0.06
	sun.directional_shadow_split_2 = 0.18
	sun.directional_shadow_split_3 = 0.45
	sun.shadow_bias = 0.025
	sun.shadow_normal_bias = 1.5
	sun.shadow_blur = 1.15
	sun.directional_shadow_blend_splits = true
	if "shadow_contact_shadows_allow" in sun:
		sun.set("shadow_contact_shadows_allow", true)
	if "shadow_contact_shadows_blur" in sun:
		sun.set("shadow_contact_shadows_blur", 0.65)
	add_child(sun)

	_build_precipitation_particles()
	_build_mist_volumes()
	set_quality_preset(quality_preset, get_viewport())
	apply_lighting(0.0)

func _build_precipitation_particles() -> void:
	# 1. Camera-following GPU rain streaks
	rain_particles = GPUParticles3D.new()
	rain_particles.amount = 1400
	rain_particles.lifetime = 0.85
	rain_particles.preprocess = 1.0
	rain_particles.local_coords = false
	rain_particles.emitting = false
	rain_particles.visibility_aabb = AABB(Vector3(-50.0, -36.0, -50.0), Vector3(100.0, 76.0, 100.0))

	rain_proc_mat = ParticleProcessMaterial.new()
	rain_proc_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	rain_proc_mat.emission_box_extents = Vector3(28.0, 2.5, 28.0)
	rain_proc_mat.direction = Vector3(0.18, -1.0, 0.06)
	rain_proc_mat.spread = 4.0
	rain_proc_mat.initial_velocity_min = 24.0
	rain_proc_mat.initial_velocity_max = 31.0
	rain_proc_mat.gravity = Vector3(0.0, -14.0, 0.0)
	rain_particles.process_material = rain_proc_mat

	var rain_quad := QuadMesh.new()
	rain_quad.size = Vector2(0.036, 1.45)
	rain_quad_mat = StandardMaterial3D.new()
	rain_quad_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rain_quad_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rain_quad_mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	rain_quad_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	rain_quad_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	rain_quad_mat.albedo_texture = _make_rain_streak_texture()
	rain_quad_mat.albedo_color = Color(0.82, 0.90, 0.98, 0.48)
	rain_quad.material = rain_quad_mat
	rain_particles.draw_pass_1 = rain_quad
	add_child(rain_particles)

	# 2. Camera-following GPU alpine snowflakes
	snow_particles = GPUParticles3D.new()
	snow_particles.amount = 1100
	snow_particles.lifetime = 4.6
	snow_particles.preprocess = 3.5
	snow_particles.local_coords = false
	snow_particles.emitting = false
	snow_particles.visibility_aabb = AABB(Vector3(-50.0, -36.0, -50.0), Vector3(100.0, 76.0, 100.0))

	snow_proc_mat = ParticleProcessMaterial.new()
	snow_proc_mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	snow_proc_mat.emission_box_extents = Vector3(30.0, 4.0, 30.0)
	snow_proc_mat.direction = Vector3(0.22, -1.0, 0.12)
	snow_proc_mat.spread = 22.0
	snow_proc_mat.initial_velocity_min = 3.2
	snow_proc_mat.initial_velocity_max = 5.5
	snow_proc_mat.gravity = Vector3(0.0, -0.45, 0.0)
	snow_proc_mat.scale_min = 0.16
	snow_proc_mat.scale_max = 0.34
	snow_proc_mat.turbulence_enabled = true
	snow_proc_mat.turbulence_noise_strength = 1.5
	snow_proc_mat.turbulence_noise_scale = 2.6
	snow_particles.process_material = snow_proc_mat

	var snow_quad := QuadMesh.new()
	snow_quad.size = Vector2(1.0, 1.0)
	snow_quad_mat = StandardMaterial3D.new()
	snow_quad_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	snow_quad_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	snow_quad_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	snow_quad_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	snow_quad_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	snow_quad_mat.albedo_texture = _make_snowflake_texture()
	snow_quad_mat.albedo_color = Color(0.96, 0.98, 1.0, 0.86)
	snow_quad.material = snow_quad_mat
	snow_particles.draw_pass_1 = snow_quad
	add_child(snow_particles)

func _make_rain_streak_texture() -> ImageTexture:
	var img := Image.create(8, 32, false, Image.FORMAT_RGBA8)
	for y in range(32):
		var vy := sin(float(y) / 31.0 * PI)
		for x in range(8):
			var vx := 1.0 - absf(float(x) - 3.5) / 3.5
			var a := clampf(pow(maxf(0.0, vx), 1.4) * vy, 0.0, 1.0)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

func _make_snowflake_texture() -> ImageTexture:
	var img := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	for y in range(32):
		for x in range(32):
			var d := Vector2((float(x) - 15.5) / 15.5, (float(y) - 15.5) / 15.5).length()
			var a := clampf(1.0 - d, 0.0, 1.0)
			a = pow(a, 1.65)
			img.set_pixel(x, y, Color(1.0, 1.0, 1.0, a))
	return ImageTexture.create_from_image(img)

func _build_mist_volumes() -> void:
	var specs := [
		{"pos": Vector3(0.0, 11.5, -24.0), "size": Vector3(24.0, 11.0, 20.0), "density": 0.024},
		{"pos": Vector3(0.0, 9.5, 4.0), "size": Vector3(75.0, 6.5, 55.0), "density": 0.0015},
		{"pos": Vector3(6.0, 9.2, 64.0), "size": Vector3(38.0, 5.0, 88.0), "density": 0.0010},
		{"pos": Vector3(-155.0, 13.5, 275.0), "size": Vector3(44.0, 7.0, 44.0), "density": 0.022}
	]
	for sp_var in specs:
		var sp: Dictionary = sp_var
		var fv := FogVolume.new()
		fv.shape = RenderingServer.FOG_VOLUME_SHAPE_ELLIPSOID
		fv.position = sp["pos"]
		fv.size = sp["size"]
		var fm := FogMaterial.new()
		fm.density = float(sp["density"])
		fm.albedo = Color(0.88, 0.94, 0.99)
		fm.height_falloff = 0.35
		fm.edge_fade = 0.45
		fv.material = fm
		add_child(fv)
		mist_volumes.append(fv)

func configure_for_map(map_mode: String, gorges: bool, waterfall_pos: Vector3 = Vector3.ZERO, tarn_pos: Vector3 = Vector3.ZERO) -> void:
	real_tatry_mode = (map_mode != "wilderness")
	in_gorges = gorges
	if not real_tatry_mode:
		return
	env.sdfgi_energy = 0.95 # whole slopes lie in the shade of the mountains; with less they turn black
	if in_gorges:
		env.sdfgi_energy = 2.4 # little of the sky is seen from the bottom of a gorge
	if cam_attr != null:
		cam_attr.dof_blur_far_distance = 1800.0
		cam_attr.dof_blur_far_transition = 700.0
	if mist_volumes.size() >= 4:
		mist_volumes[0].position = waterfall_pos + Vector3(0.0, 4.0, 0.0)
		mist_volumes[0].size = Vector3(26.0, 14.0, 26.0)
		mist_volumes[1].position = tarn_pos + Vector3(0.0, 3.0, 0.0)
		mist_volumes[1].size = Vector3(130.0, 9.0, 130.0)
		mist_volumes[2].visible = false
		mist_volumes[3].visible = false
	apply_lighting(0.0)

func is_night() -> bool:
	return time_of_day < 5.85 or time_of_day > 18.25

func set_weather(mode: String, instant: bool = false) -> void:
	var norm := mode if mode in WEATHER_ORDER else "clear"
	weather_mode = norm
	if norm == "auto":
		auto_timer = 0.0
		active_weather = AUTO_SEQUENCE[auto_idx]
	else:
		active_weather = norm
	if instant:
		var p: Dictionary = WEATHER_PRESETS[active_weather]
		cloud_cover = float(p["cloud_cover"])
		storm_darkness = float(p["storm_darkness"])
		haze_amount = float(p["haze_amount"])
		fog_amount = float(p["fog_amount"])
		rain_amount = float(p["rain_amount"])
		snow_amount = float(p["snow_amount"])
		wind_level = float(p["wind_level"])
		wetness = float(p["wetness"])
		snow_cover = float(p["snow_cover"])
		lightning_flash = 0.0
		_sync_precipitation()
		restart_precipitation()
		apply_lighting(0.0)

func cycle_weather() -> String:
	var idx := WEATHER_ORDER.find(weather_mode)
	var next := String(WEATHER_ORDER[(idx + 1) % WEATHER_ORDER.size()])
	set_weather(next, false)
	return weather_mode

func get_weather_label() -> String:
	if weather_mode == "auto":
		return "Auto: %s" % active_weather.capitalize()
	return active_weather.capitalize()

func get_quality_label() -> String:
	return quality_preset.capitalize()

func get_next_quality_preset() -> String:
	var idx := QUALITY_ORDER.find(quality_preset)
	return String(QUALITY_ORDER[(idx + 1) % QUALITY_ORDER.size()])

func cycle_quality_preset(vp: Viewport = null) -> String:
	return set_quality_preset(get_next_quality_preset(), vp)

func _supports_metalfx_temporal() -> bool:
	return false


func set_quality_preset(preset: String, vp: Viewport = null) -> String:
	var norm := preset if preset in QUALITY_ORDER else "high"
	quality_preset = norm
	if env == null or cam_attr == null or sun == null:
		return quality_preset
	var use_mfx := _supports_metalfx_temporal()

	if norm == "ultra":
		env.sdfgi_enabled = true
		env.sdfgi_cascades = 4
		env.sdfgi_min_cell_size = 0.35
		env.ssil_enabled = true
		env.ssao_enabled = true
		env.ssr_enabled = true
		env.ssr_max_steps = 48
		env.volumetric_fog_enabled = true
		env.volumetric_fog_length = 340.0
		env.volumetric_fog_detail_spread = 1.6
		cam_attr.dof_blur_far_enabled = true
		cam_attr.dof_blur_far_distance = 520.0
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun.directional_shadow_max_distance = 260.0
		sun.directional_shadow_blend_splits = true
		RenderingServer.directional_shadow_atlas_set_size(4096, true)
		if "shadow_contact_shadows_allow" in sun:
			sun.set("shadow_contact_shadows_allow", true)
		if sky_mat != null:
			sky_mat.set_shader_parameter("cloud_steps", 12)
		if vp != null:
			vp.mesh_lod_threshold = 0.75
			if use_mfx:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL
				vp.scaling_3d_scale = 1.0
				vp.use_taa = false
			else:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
				vp.scaling_3d_scale = 1.0
				vp.use_taa = true
	elif norm == "laptop":
		env.sdfgi_enabled = false
		env.ssil_enabled = false
		env.ssao_enabled = true
		env.ssr_enabled = true
		env.ssr_max_steps = 16
		env.volumetric_fog_enabled = true
		env.volumetric_fog_length = 160.0
		env.volumetric_fog_detail_spread = 2.4
		cam_attr.dof_blur_far_enabled = false
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 150.0
		sun.directional_shadow_blend_splits = false
		RenderingServer.directional_shadow_atlas_set_size(2048, true)
		if "shadow_contact_shadows_allow" in sun:
			sun.set("shadow_contact_shadows_allow", true)
		if sky_mat != null:
			sky_mat.set_shader_parameter("cloud_steps", 5)
		if vp != null:
			vp.mesh_lod_threshold = 2.2
			if use_mfx:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL
				vp.scaling_3d_scale = 0.72
				vp.use_taa = false
			else:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
				vp.scaling_3d_scale = 0.85
				vp.use_taa = false
	elif norm == "low":
		env.sdfgi_enabled = false
		env.ssil_enabled = false
		env.ssao_enabled = false
		env.ssr_enabled = false
		env.volumetric_fog_enabled = false
		cam_attr.dof_blur_far_enabled = false
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		sun.directional_shadow_max_distance = 120.0
		sun.directional_shadow_blend_splits = false
		RenderingServer.directional_shadow_atlas_set_size(1024, true)
		if "shadow_contact_shadows_allow" in sun:
			sun.set("shadow_contact_shadows_allow", false)
		if sky_mat != null:
			sky_mat.set_shader_parameter("cloud_steps", 4)
		if vp != null:
			vp.mesh_lod_threshold = 3.5
			if use_mfx:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_SPATIAL
				vp.scaling_3d_scale = 0.67
				vp.use_taa = false
			else:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR2
				vp.scaling_3d_scale = 0.67
				vp.use_taa = false
	else:
		# "high" default: native balance with SDFGI + SSR + TAA
		env.sdfgi_enabled = true
		env.sdfgi_cascades = 3
		env.sdfgi_min_cell_size = 0.50
		env.ssil_enabled = false
		env.ssao_enabled = true
		env.ssr_enabled = true
		env.ssr_max_steps = 28
		env.volumetric_fog_enabled = true
		env.volumetric_fog_length = 260.0
		env.volumetric_fog_detail_spread = 2.0
		cam_attr.dof_blur_far_enabled = true
		cam_attr.dof_blur_far_distance = 520.0
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
		sun.directional_shadow_max_distance = 220.0
		sun.directional_shadow_blend_splits = true
		RenderingServer.directional_shadow_atlas_set_size(4096, true)
		if "shadow_contact_shadows_allow" in sun:
			sun.set("shadow_contact_shadows_allow", true)
		if sky_mat != null:
			sky_mat.set_shader_parameter("cloud_steps", 10)
		if vp != null:
			vp.mesh_lod_threshold = 1.0
			if use_mfx:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_TEMPORAL
				vp.scaling_3d_scale = 0.80
				vp.use_taa = false
			else:
				vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR
				vp.scaling_3d_scale = 1.0
				vp.use_taa = true

	return quality_preset

func get_weather_state() -> Dictionary:
	return {
		"mode": weather_mode,
		"active": active_weather,
		"cloud_cover": cloud_cover,
		"storm_darkness": storm_darkness,
		"haze_amount": haze_amount,
		"fog_amount": fog_amount,
		"rain_amount": rain_amount,
		"snow_amount": snow_amount,
		"wind_level": wind_level,
		"wetness": wetness,
		"snow_cover": snow_cover,
		"wind_time": wind_time,
		"lightning_flash": lightning_flash
	}

# A drone high above the ground looks down through less haze than a hiker looks along it
func rise_above_haze(dt: float, height: float) -> void:
	_above_haze = lerpf(_above_haze, smoothstep(40.0, 450.0, height), minf(1.0, dt * 1.5))

func sync_camera(cam: Camera3D, in_cave: bool = false, underwater: bool = false) -> void:
	if cam == null:
		return
	var sheltered := in_cave or underwater
	rain_particles.visible = not sheltered
	snow_particles.visible = not sheltered
	if sheltered:
		rain_particles.emitting = false
		snow_particles.emitting = false
		return
	rain_particles.emitting = rain_amount > 0.06
	snow_particles.emitting = snow_amount > 0.06
	var fwd := -cam.global_transform.basis.z
	var flat_fwd := Vector3(fwd.x, 0.0, fwd.z)
	if flat_fwd.length_squared() > 0.001:
		flat_fwd = flat_fwd.normalized()
	else:
		flat_fwd = Vector3.FORWARD
	var anchor := cam.global_position + flat_fwd * 10.0 + Vector3(0.0, 15.0, 0.0)
	rain_particles.global_position = anchor
	snow_particles.global_position = anchor

func restart_precipitation() -> void:
	if rain_particles != null:
		if rain_amount > 0.06:
			rain_particles.emitting = true
			rain_particles.restart()
		else:
			rain_particles.emitting = false
			rain_particles.restart()
	if snow_particles != null:
		if snow_amount > 0.06:
			snow_particles.emitting = true
			snow_particles.restart()
		else:
			snow_particles.emitting = false
			snow_particles.restart()

func _sync_precipitation() -> void:
	if rain_particles == null or snow_particles == null:
		return
	rain_particles.emitting = rain_amount > 0.06
	rain_particles.amount_ratio = clampf(rain_amount, 0.0, 1.0)
	rain_proc_mat.direction = Vector3(0.14 + wind_level * 0.14, -1.0, 0.06).normalized()
	rain_quad_mat.albedo_color = Color(0.82, 0.90, 0.98, clampf(0.16 + rain_amount * 0.38, 0.0, 0.56))

	snow_particles.emitting = snow_amount > 0.06
	snow_particles.amount_ratio = clampf(snow_amount, 0.0, 1.0)
	snow_proc_mat.direction = Vector3(0.16 + wind_level * 0.12, -1.0, 0.10).normalized()
	snow_quad_mat.albedo_color = Color(0.96, 0.98, 1.0, clampf(0.20 + snow_amount * 0.70, 0.0, 0.90))

func update_atmosphere(dt: float, vegas_index: float) -> void:
	if auto_cycle:
		time_of_day = fmod(time_of_day + dt * 0.25, 24.0)
	sky_time += dt

	if weather_mode == "auto":
		auto_timer += dt
		if auto_timer >= 95.0:
			auto_timer = 0.0
			auto_idx = (auto_idx + 1) % AUTO_SEQUENCE.size()
			active_weather = AUTO_SEQUENCE[auto_idx]

	var p: Dictionary = WEATHER_PRESETS.get(active_weather, WEATHER_PRESETS["clear"])
	var blend_k := 1.0 - exp(-dt * 0.55)
	cloud_cover = lerpf(cloud_cover, float(p["cloud_cover"]), blend_k)
	storm_darkness = lerpf(storm_darkness, float(p["storm_darkness"]), blend_k)
	haze_amount = lerpf(haze_amount, float(p["haze_amount"]), blend_k)
	fog_amount = lerpf(fog_amount, float(p["fog_amount"]), blend_k)
	rain_amount = lerpf(rain_amount, float(p["rain_amount"]), 1.0 - exp(-dt * 0.85))
	snow_amount = lerpf(snow_amount, float(p["snow_amount"]), 1.0 - exp(-dt * 0.85))
	wind_level = lerpf(wind_level, float(p["wind_level"]), blend_k)
	wetness = lerpf(wetness, float(p["wetness"]), 1.0 - exp(-dt * 0.35))
	snow_cover = lerpf(snow_cover, float(p["snow_cover"]), 1.0 - exp(-dt * 0.32))

	wind_time += dt * clampf(0.65 + wind_level * 0.60, 0.6, 2.4)

	if storm_darkness > 0.55:
		lightning_cd -= dt
		if lightning_cd <= 0.0:
			lightning_cd = randf_range(6.0, 15.0)
			lightning_flash = 1.0
			thunder_triggered.emit(randf_range(0.65, 1.0))
	lightning_flash = maxf(0.0, lightning_flash - dt * 3.8)

	_sync_precipitation()
	apply_lighting(vegas_index)

func apply_lighting(vegas_index: float) -> void:
	var sun_angle := ((time_of_day - 6.0) / 24.0) * TAU
	var sun_y := sin(sun_angle) * 230.0
	var sun_x := cos(sun_angle) * 185.0
	var sun_z := -95.0

	var daylight := clampf((sun_y + 22.0) / 72.0, 0.0, 1.0)
	var golden := maxf(0.0, 1.0 - absf(sun_y - 32.0) / 48.0) * (1.0 if sun_y > -15.0 else 0.0)
	var vegas_f := clampf(vegas_index / 100.0, 0.0, 1.0)

	var sun_dir := Vector3(sun_x, sun_y, sun_z).normalized()
	sky_mat.set_shader_parameter("sun_dir", sun_dir)
	sky_mat.set_shader_parameter("daylight", daylight)
	sky_mat.set_shader_parameter("golden", golden)
	sky_mat.set_shader_parameter("vegas_factor", vegas_f)
	sky_mat.set_shader_parameter("u_time", sky_time)
	sky_mat.set_shader_parameter("cloud_cover", cloud_cover)
	sky_mat.set_shader_parameter("storm_darkness", storm_darkness)
	sky_mat.set_shader_parameter("haze_amount", haze_amount)
	sky_mat.set_shader_parameter("lightning_flash", lightning_flash)

	var overcast_dim := lerpf(1.0, 0.26, clampf(cloud_cover * 0.85 + storm_darkness * 0.15, 0.0, 1.0))
	var cool_mix := clampf(storm_darkness * 0.55 + snow_amount * 0.45 + rain_amount * 0.30, 0.0, 0.72)

	if sun_y > -10.0:
		var sun_pos := Vector3(sun_x, maxf(46.0, sun_y), sun_z)
		sun.look_at_from_position(sun_pos, Vector3.ZERO, Vector3.UP)
		var sun_fade := smoothstep(-10.0, 4.0, sun_y)
		sun.light_energy = (0.70 + daylight * 1.56) * overcast_dim * sun_fade + lightning_flash * 1.9
		var base_sun_col := Color(1.0, 0.92, 0.78).lerp(Color(1.0, 0.56, 0.26), golden * 0.8 * (1.0 - cool_mix * 0.7))
		sun.light_color = base_sun_col.lerp(Color(0.76, 0.84, 0.95), cool_mix).lerp(Color(0.86, 0.92, 1.0), lightning_flash * 0.75)
	else:
		sun.look_at_from_position(Vector3(-60.0, 130.0, 80.0), Vector3.ZERO, Vector3.UP)
		var moon_fade := smoothstep(-10.0, -22.0, sun_y)
		sun.light_energy = (0.20 + vegas_f * 0.12) * lerpf(1.0, 0.5, storm_darkness) * moon_fade + lightning_flash * 1.65
		sun.light_color = Color(0.56, 0.72, 0.96).lerp(Color(0.88, 0.45, 0.94), vegas_f * 0.45).lerp(Color(0.86, 0.92, 1.0), lightning_flash * 0.75)

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.84
	env.ambient_light_energy = ((0.52 if real_tatry_mode else 0.32) + (1.0 - daylight) * vegas_f * 0.35) * lerpf(1.0, 0.72, storm_darkness * 0.6) + lightning_flash * 0.55
	env.adjustment_saturation = lerpf(1.06, 0.80, clampf(storm_darkness * 0.7 + haze_amount * 0.3 + snow_amount * 0.35, 0.0, 1.0))

	var day_fog := Color(0.66, 0.83, 0.98).lerp(Color(0.95, 0.66, 0.42), golden * 0.65 * (1.0 - haze_amount * 0.7))
	day_fog = day_fog.lerp(Color(0.72, 0.78, 0.84), haze_amount * 0.75)
	day_fog = day_fog.lerp(Color(0.28, 0.33, 0.40), storm_darkness * 0.82)
	day_fog = day_fog.lerp(Color(0.84, 0.88, 0.94), snow_amount * 0.65)
	var night_fog := Color(0.06, 0.09, 0.16).lerp(Color(0.48, 0.12, 0.38), vegas_f * 0.85)
	env.fog_light_color = night_fog.lerp(day_fog, daylight).lerp(Color(0.82, 0.90, 1.0), lightning_flash * 0.45)

	var base_fog := 0.000042 if real_tatry_mode else 0.000075
	var w_fog_density := base_fog + fog_amount * 0.0028 + snow_amount * 0.00050 + rain_amount * 0.00038
	env.fog_density = (w_fog_density + vegas_f * 0.00040) * lerpf(1.0, 0.4, _above_haze)
	env.fog_height_density = 0.0 if real_tatry_mode else lerpf(0.0, 0.036, clampf(fog_amount * 0.90 + rain_amount * 0.25, 0.0, 1.0))
	env.fog_sky_affect = clampf(0.06 + fog_amount * 0.52 + haze_amount * 0.26, 0.06, 0.86)

	env.volumetric_fog_albedo = env.fog_light_color.lerp(Color.WHITE, 0.35)
	env.volumetric_fog_density = 0.00014 + golden * 0.00026 * (1.0 - storm_darkness * 0.7) + vegas_f * 0.0016 + fog_amount * 0.012 + rain_amount * 0.0014 + snow_amount * 0.0020

	if mist_volumes.size() >= 3:
		var wf_mat := mist_volumes[0].material as FogMaterial
		var lake_mat := mist_volumes[1].material as FogMaterial
		var river_mat := mist_volumes[2].material as FogMaterial
		var mist_albedo := env.volumetric_fog_albedo
		wf_mat.albedo = mist_albedo
		wf_mat.density = 0.022 + rain_amount * 0.018 + fog_amount * 0.028
		var valley_mist := clampf(fog_amount * 1.15 + rain_amount * 0.45, 0.05, 1.6)
		lake_mat.albedo = mist_albedo
		lake_mat.density = 0.008 * valley_mist
		river_mat.albedo = mist_albedo
		river_mat.density = 0.005 * valley_mist
		if mist_volumes.size() >= 4:
			var hs_mat := mist_volumes[3].material as FogMaterial
			hs_mat.albedo = mist_albedo
			hs_mat.density = clampf(0.014 + fog_amount * 0.016 + rain_amount * 0.008, 0.010, 0.040)


func _load_filmic_lut_3d(path: String) -> ImageTexture3D:
	var strip: Image = null
	var tex2d := load(path) as Texture2D
	if tex2d != null:
		strip = tex2d.get_image()
	if strip == null:
		strip = Image.load_from_file(ProjectSettings.globalize_path(path))
	if strip == null:
		return null
	if strip.is_compressed():
		strip.decompress()
	if strip.get_format() != Image.FORMAT_RGB8:
		strip.convert(Image.FORMAT_RGB8)
	var n: int = strip.get_height()
	if n <= 0 or strip.get_width() != n * n:
		return null
	var slices: Array[Image] = []
	for b in range(n):
		var slice := Image.create_empty(n, n, false, Image.FORMAT_RGB8)
		slice.blit_rect(strip, Rect2i(b * n, 0, n, n), Vector2i.ZERO)
		slices.append(slice)
	var lut3d := ImageTexture3D.new()
	var err: Error = lut3d.create(Image.FORMAT_RGB8, n, n, n, false, slices)
	if err != OK:
		return null
	return lut3d
