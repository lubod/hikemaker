class_name AudioSystem
extends Node3D

const MIX_RATE := 22050
const SFX_VOICES := 8

var muted := false
var wind_player: AudioStreamPlayer
var rain_player: AudioStreamPlayer
var cave_player: AudioStreamPlayer
var wf_player: AudioStreamPlayer3D
var river_player: AudioStreamPlayer3D
var water_pos := Vector3.INF # the nearest stream of a real map
var sfx_player: AudioStreamPlayer

var _sfx_pool: Array[AudioStreamPlayer] = []
var _sfx_next := 0
var _bus_lp: AudioEffectLowPassFilter = null

var _rng := RandomNumberGenerator.new()

# Pre-baked organic WAV banks
var _step_clips: Dictionary = {}
var _bird_clips: Array[AudioStreamWAV] = []
var _night_clips: Array[AudioStreamWAV] = []
var _drip_clips: Array[AudioStreamWAV] = []
var _thunder_clips: Array[AudioStreamWAV] = []
var _swim_surface_clips: Array[AudioStreamWAV] = []
var _swim_under_clip: AudioStreamWAV
var _splash_in_clip: AudioStreamWAV
var _splash_out_clip: AudioStreamWAV
var _grip_clip: AudioStreamWAV
var _mantle_clip: AudioStreamWAV
var _jump_clips: Dictionary = {}
var _discovery_clip: AudioStreamWAV
var _build_eco_clip: AudioStreamWAV
var _build_vegas_clip: AudioStreamWAV
var _demolish_clip: AudioStreamWAV
var _breath_clip: AudioStreamWAV

var _wind_gain := 0.20
var _rain_gain := 0.0001
var _cave_gain := 0.0001
var _river_gain := 0.34
var _wf_gain := 0.42
var _lp_cutoff := 20500.0

var _bird_cd := 4.5
var _night_cd := 5.5
var _breath_cd := 1.15
var _drip_cd := 2.2
var _last_step_idx := -1

func _ready() -> void:
	_rng.seed = 918273645
	_setup_bus_filter()
	_bake_all_clips()

	# 1. Stereo alpine spruce breeze (native C++ hardware-mixed seamless loop)
	wind_player = AudioStreamPlayer.new()
	wind_player.stream = _bake_wind_loop(4.0)
	wind_player.volume_db = -14.0
	add_child(wind_player)
	wind_player.play()

	# 2. Stereo gentle mountain rain shower (silent when dry)
	rain_player = AudioStreamPlayer.new()
	rain_player.stream = _bake_rain_loop(3.0)
	rain_player.volume_db = -80.0
	add_child(rain_player)
	rain_player.play()

	# 3. Stereo subterranean cavern air resonance
	cave_player = AudioStreamPlayer.new()
	cave_player.stream = _bake_cave_loop(3.5)
	cave_player.volume_db = -80.0
	add_child(cave_player)
	cave_player.play()

	# 4. 3D mono waterfall roar
	wf_player = AudioStreamPlayer3D.new()
	wf_player.stream = _bake_waterfall_loop(3.5)
	wf_player.position = TerrainMath.WATERFALL_POS
	wf_player.max_distance = 130.0
	wf_player.unit_size = 14.0
	wf_player.volume_db = -7.5
	add_child(wf_player)
	wf_player.play()

	# 5. 3D mono alpine mountain stream (required non-null by VERIFY_REALISM_UPGRADE)
	river_player = AudioStreamPlayer3D.new()
	river_player.stream = _bake_river_loop(3.5)
	river_player.position = Vector3(TerrainMath.river_center_x(64.0), TerrainMath.WATER_Y + 0.5, 64.0)
	river_player.max_distance = 72.0
	river_player.unit_size = 9.0
	river_player.volume_db = -9.5
	add_child(river_player)
	river_player.play()

	# 6. Polyphonic 8-voice native one-shot SFX pool
	for _i in range(SFX_VOICES):
		var p := AudioStreamPlayer.new()
		p.volume_db = -6.0
		add_child(p)
		_sfx_pool.append(p)
	sfx_player = _sfx_pool[0]

func _setup_bus_filter() -> void:
	if AudioServer.get_bus_count() <= 0:
		return
	for i in range(AudioServer.get_bus_effect_count(0)):
		var fx := AudioServer.get_bus_effect(0, i)
		if fx is AudioEffectLowPassFilter:
			_bus_lp = fx as AudioEffectLowPassFilter
			_bus_lp.cutoff_hz = 20500.0
			_bus_lp.resonance = 0.5
			return
	_bus_lp = AudioEffectLowPassFilter.new()
	_bus_lp.cutoff_hz = 20500.0
	_bus_lp.resonance = 0.5
	AudioServer.add_bus_effect(0, _bus_lp)

func _exit_tree() -> void:
	if _bus_lp != null and AudioServer.get_bus_count() > 0:
		for i in range(AudioServer.get_bus_effect_count(0) - 1, -1, -1):
			if AudioServer.get_bus_effect(0, i) == _bus_lp:
				AudioServer.remove_bus_effect(0, i)
		_bus_lp = null

func toggle_mute() -> bool:
	muted = not muted
	AudioServer.set_bus_mute(0, muted)
	return muted

func _play_clip(clip: AudioStreamWAV, vol_db: float = -6.0, pitch: float = 1.0) -> void:
	if muted or clip == null or _sfx_pool.is_empty():
		return
	var chosen: AudioStreamPlayer = null
	for i in range(_sfx_pool.size()):
		var cand: AudioStreamPlayer = _sfx_pool[(_sfx_next + i) % _sfx_pool.size()]
		if not cand.playing:
			chosen = cand
			_sfx_next = (_sfx_next + i + 1) % _sfx_pool.size()
			break
	if chosen == null:
		chosen = _sfx_pool[_sfx_next]
		_sfx_next = (_sfx_next + 1) % _sfx_pool.size()
	chosen.stream = clip
	chosen.volume_db = vol_db
	chosen.pitch_scale = clampf(pitch, 0.45, 2.2)
	chosen.play()

func update_audio(dt: float, cam_y: float, weather: Dictionary = {}, underwater: bool = false, cam_pos: Vector3 = Vector3.ZERO, time_of_day: float = 10.0, exertion: float = 0.0, cave_darkness: float = 0.0) -> void:
	if muted:
		return
	var k := 1.0 - exp(-maxf(dt, 0.001) * 4.5)
	var cave_atten := clampf(1.0 - cave_darkness * 0.84, 0.12, 1.0)
	var w_lvl := float(weather.get("wind_level", 1.0))
	var r_amt := 0.0 if (underwater or cave_darkness > 0.35) else clampf(float(weather.get("rain_amount", 0.0)), 0.0, 1.0)
	var s_amt := 0.0 if (underwater or cave_darkness > 0.35) else clampf(float(weather.get("snow_amount", 0.0)), 0.0, 1.0)
	var wind_t := clampf((w_lvl - 0.65) / 2.1, 0.0, 1.0)

	# Smoothly adjust Master low-pass filter for underwater / cave immersion
	if _bus_lp != null:
		var target_cut := 20500.0
		if underwater:
			target_cut = 520.0
		elif cave_darkness > 0.35:
			target_cut = lerpf(16000.0, 3800.0, clampf((cave_darkness - 0.35) / 0.65, 0.0, 1.0))
		_lp_cutoff = lerpf(_lp_cutoff, target_cut, k)
		_bus_lp.cutoff_hz = _lp_cutoff

	# Ambient loop gains & subtle pitch shifts (zero GDScript sample generation!)
	var alt_f := clampf((cam_y - 8.0) / 55.0, 0.0, 1.0)
	var target_wind := (0.12 if underwater else (0.11 + alt_f * 0.15 + wind_t * 0.24 + s_amt * 0.06)) * cave_atten
	_wind_gain = lerpf(_wind_gain, target_wind, k)
	wind_player.volume_db = linear_to_db(maxf(0.0001, _wind_gain))
	wind_player.pitch_scale = lerpf(0.84, 1.18, clampf(wind_t * 0.75 + alt_f * 0.25, 0.0, 1.0))

	var target_rain := 0.0001 if underwater else maxf(0.0001, (r_amt * 0.34 + s_amt * 0.045) * cave_atten)
	_rain_gain = lerpf(_rain_gain, target_rain, k)
	rain_player.volume_db = linear_to_db(maxf(0.0001, _rain_gain))
	rain_player.pitch_scale = lerpf(0.92, 1.08, r_amt)

	var target_cave := 0.0001 if underwater else maxf(0.0001, smoothstep(0.18, 0.85, cave_darkness) * 0.28)
	_cave_gain = lerpf(_cave_gain, target_cave, k)
	cave_player.volume_db = linear_to_db(maxf(0.0001, _cave_gain))

	var target_wf := 0.18 if underwater else (0.44 * cave_atten)
	_wf_gain = lerpf(_wf_gain, target_wf, k)
	wf_player.volume_db = linear_to_db(maxf(0.0001, _wf_gain))

	if river_player != null:
		var rz := clampf(cam_pos.z, 18.0, 740.0)
		river_player.position = water_pos if water_pos != Vector3.INF else Vector3(TerrainMath.river_center_x(rz), TerrainMath.WATER_Y + 0.5, rz)
		var target_river := 0.12 if underwater else (0.36 * cave_atten)
		_river_gain = lerpf(_river_gain, target_river, k)
		river_player.volume_db = linear_to_db(maxf(0.0001, _river_gain))

	# Ambient organic one-shot events (birds, cave drips, night life, quiet breath)
	if cave_darkness > 0.35 and not underwater:
		_drip_cd -= dt
		if _drip_cd <= 0.0:
			_drip_cd = _rng.randf_range(1.8, 4.8)
			if not _drip_clips.is_empty():
				var dclip := _drip_clips[_rng.randi() % _drip_clips.size()]
				_play_clip(dclip, linear_to_db(clampf(0.18 * cave_darkness, 0.04, 0.26)), _rng.randf_range(0.88, 1.15))
	elif not underwater and time_of_day >= 6.0 and time_of_day <= 18.2 and cam_y < 42.0 and r_amt < 0.35 and s_amt < 0.35:
		_bird_cd -= dt
		if _bird_cd <= 0.0:
			_bird_cd = _rng.randf_range(5.5, 12.0)
			if not _bird_clips.is_empty():
				var bclip := _bird_clips[_rng.randi() % _bird_clips.size()]
				_play_clip(bclip, _rng.randf_range(-19.5, -14.0), _rng.randf_range(0.92, 1.08))
	elif not underwater and (time_of_day < 5.85 or time_of_day > 18.25) and r_amt < 0.45:
		_night_cd -= dt
		if _night_cd <= 0.0:
			_night_cd = _rng.randf_range(4.5, 9.5)
			if not _night_clips.is_empty():
				var nclip := _night_clips[_rng.randi() % _night_clips.size()]
				_play_clip(nclip, _rng.randf_range(-21.0, -16.5), _rng.randf_range(0.94, 1.06))

	if exertion > 0.72 and not underwater:
		_breath_cd -= dt
		if _breath_cd <= 0.0:
			_breath_cd = lerpf(1.35, 0.92, clampf((exertion - 0.72) / 0.28, 0.0, 1.0))
			_play_clip(_breath_clip, linear_to_db(clampf(0.06 + (exertion - 0.72) * 0.16, 0.04, 0.14)), _rng.randf_range(0.92, 1.06))

func play_thunder(intensity: float = 0.85) -> void:
	if _thunder_clips.is_empty():
		return
	var clip := _thunder_clips[_rng.randi() % _thunder_clips.size()]
	var db := linear_to_db(clampf(0.45 * intensity, 0.18, 0.85))
	_play_clip(clip, db, _rng.randf_range(0.88, 1.06))

func play_footstep(surface: String = "grass", running: bool = false) -> void:
	var key := surface
	if key == "forest":
		key = "grass"
	elif key == "road":
		key = "rock"
	if not _step_clips.has(key):
		key = "grass"
	var bank: Array = _step_clips[key]
	if bank.is_empty():
		return
	var idx := _rng.randi() % bank.size()
	if bank.size() > 1 and idx == _last_step_idx:
		idx = (idx + 1) % bank.size()
	_last_step_idx = idx
	var base_db := -11.5 if key == "grass" else (-10.0 if key == "snow" else -8.5)
	if running:
		base_db += 2.8
	var pitch := _rng.randf_range(0.90, 1.12) * (1.06 if running else 1.0)
	_play_clip(bank[idx] as AudioStreamWAV, base_db, pitch)

func play_swim_stroke(underwater: bool = false) -> void:
	if underwater:
		_play_clip(_swim_under_clip, -9.5, _rng.randf_range(0.92, 1.08))
	elif not _swim_surface_clips.is_empty():
		var clip := _swim_surface_clips[_rng.randi() % _swim_surface_clips.size()]
		_play_clip(clip, -8.5, _rng.randf_range(0.92, 1.10))

func play_water_splash(entering: bool = true) -> void:
	_play_clip(_splash_in_clip if entering else _splash_out_clip, -6.5 if entering else -8.5, _rng.randf_range(0.93, 1.08))

func play_climb_grip(mantle: bool = false) -> void:
	_play_clip(_mantle_clip if mantle else _grip_clip, -9.0 if mantle else -11.0, _rng.randf_range(0.92, 1.10))

func play_jump(kind: String = "takeoff") -> void:
	var clip: AudioStreamWAV = _jump_clips.get(kind, _jump_clips.get("takeoff"))
	_play_clip(clip, -9.5 if kind != "land" else -7.5, _rng.randf_range(0.93, 1.08))

func play_discovery() -> void:
	_play_clip(_discovery_clip, -8.0, 1.0)

func play_build_eco() -> void:
	_play_clip(_build_eco_clip, -9.0, 1.0)

func play_build_vegas() -> void:
	_play_clip(_build_vegas_clip, -10.5, 1.0)

func play_demolish() -> void:
	_play_clip(_demolish_clip, -9.0, 1.0)

# --- PCM 16-bit WAV Synthesis Helpers (Run Once at Startup) ---

func _bake_seamless_loop_wav(samples_l: PackedFloat32Array, samples_r: PackedFloat32Array, stereo: bool, rate: int = MIX_RATE, fade_sec: float = 0.45) -> AudioStreamWAV:
	var fade := mini(int(fade_sec * float(rate)), samples_l.size() / 4)
	var n := samples_l.size() - fade
	var data := PackedByteArray()
	data.resize(n * (4 if stereo else 2))
	var out_i := 0
	for i in range(n):
		var sl := samples_l[i]
		var sr := samples_r[i] if stereo else sl
		if i < fade:
			var w := float(i) / float(maxi(1, fade))
			var s_in := sin(w * PI * 0.5)
			var s_out := cos(w * PI * 0.5)
			sl = sl * s_in + samples_l[n + i] * s_out
			if stereo:
				sr = sr * s_in + samples_r[n + i] * s_out
		data.encode_s16(out_i, int(clampf(sl, -0.98, 0.98) * 32767.0))
		out_i += 2
		if stereo:
			data.encode_s16(out_i, int(clampf(sr, -0.98, 0.98) * 32767.0))
			out_i += 2
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = stereo
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = n
	wav.data = data
	return wav

func _bake_oneshot_wav(samples: PackedFloat32Array, rate: int = MIX_RATE) -> AudioStreamWAV:
	var n := samples.size()
	var data := PackedByteArray()
	data.resize(n * 2)
	for i in range(n):
		data.encode_s16(i * 2, int(clampf(samples[i], -0.98, 0.98) * 32767.0))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = rate
	wav.stereo = false
	wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
	wav.data = data
	return wav

func _pink_step(state: PackedFloat32Array, white: float) -> float:
	state[0] = 0.997 * state[0] + white * 0.029
	state[1] = 0.985 * state[1] + white * 0.032
	state[2] = 0.950 * state[2] + white * 0.048
	state[3] = 0.850 * state[3] + white * 0.070
	return (state[0] + state[1] + state[2] + state[3] + white * 0.040) * 1.45

func _bake_wind_loop(dur_sec: float) -> AudioStreamWAV:
	var fade := int(0.45 * MIX_RATE)
	var total := int(dur_sec * MIX_RATE) + fade
	var l := PackedFloat32Array()
	var r := PackedFloat32Array()
	l.resize(total)
	r.resize(total)
	var pl := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var pr := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var b1l := 0.0
	var b2l := 0.0
	var b1r := 0.0
	var b2r := 0.0
	var inv_r := 1.0 / float(MIX_RATE)
	for i in range(total):
		var t := float(i) * inv_r
		# Soft overlapping spruce-breeze gusts
		var gust_l := 0.62 + 0.24 * sin(TAU * 0.25 * t) + 0.14 * sin(TAU * 0.62 * t + 0.9)
		var gust_r := 0.62 + 0.24 * sin(TAU * 0.25 * t + 0.7) + 0.14 * sin(TAU * 0.56 * t + 2.1)
		var sl := _pink_step(pl, _rng.randf_range(-1.0, 1.0))
		var sr := _pink_step(pr, _rng.randf_range(-1.0, 1.0))
		var cut_l := 0.032 + 0.026 * gust_l
		var cut_r := 0.032 + 0.026 * gust_r
		b1l = lerpf(b1l, sl, cut_l)
		b2l = lerpf(b2l, b1l, cut_l * 1.15)
		b1r = lerpf(b1r, sr, cut_r)
		b2r = lerpf(b2r, b1r, cut_r * 1.15)
		# Gentle spruce-needle rustle whisper
		var needle_l := (sl - b1l) * 0.11 * gust_l
		var needle_r := (sr - b1r) * 0.11 * gust_r
		l[i] = (b2l * 0.92 * gust_l + needle_l) * 0.58
		r[i] = (b2r * 0.92 * gust_r + needle_r) * 0.58
	return _bake_seamless_loop_wav(l, r, true, MIX_RATE, 0.45)

func _bake_rain_loop(dur_sec: float) -> AudioStreamWAV:
	var fade := int(0.45 * MIX_RATE)
	var total := int(dur_sec * MIX_RATE) + fade
	var l := PackedFloat32Array()
	var r := PackedFloat32Array()
	l.resize(total)
	r.resize(total)
	var pl := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var pr := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var lpl := 0.0
	var lpr := 0.0
	var hpl := 0.0
	var hpr := 0.0
	var drop_l := 0.0
	var drop_r := 0.0
	for i in range(total):
		var sl := _pink_step(pl, _rng.randf_range(-1.0, 1.0))
		var sr := _pink_step(pr, _rng.randf_range(-1.0, 1.0))
		lpl = lerpf(lpl, sl, 0.34)
		hpl = lerpf(hpl, lpl, 0.045)
		lpr = lerpf(lpr, sr, 0.34)
		hpr = lerpf(hpr, lpr, 0.045)
		# Occasional soft droplet patter
		if _rng.randf() < 0.0045:
			drop_l = _rng.randf_range(0.08, 0.22)
		if _rng.randf() < 0.0045:
			drop_r = _rng.randf_range(0.08, 0.22)
		drop_l *= 0.96
		drop_r *= 0.96
		l[i] = ((lpl - hpl) * 0.52 + drop_l * _rng.randf_range(-0.6, 0.6))
		r[i] = ((lpr - hpr) * 0.52 + drop_r * _rng.randf_range(-0.6, 0.6))
	return _bake_seamless_loop_wav(l, r, true, MIX_RATE, 0.45)

func _bake_cave_loop(dur_sec: float) -> AudioStreamWAV:
	var fade := int(0.45 * MIX_RATE)
	var total := int(dur_sec * MIX_RATE) + fade
	var l := PackedFloat32Array()
	var r := PackedFloat32Array()
	l.resize(total)
	r.resize(total)
	var b1l := 0.0
	var b2l := 0.0
	var b1r := 0.0
	var b2r := 0.0
	var inv_r := 1.0 / float(MIX_RATE)
	for i in range(total):
		var t := float(i) * inv_r
		b1l = lerpf(b1l, _rng.randf_range(-1.0, 1.0), 0.009)
		b2l = lerpf(b2l, b1l, 0.015)
		b1r = lerpf(b1r, _rng.randf_range(-1.0, 1.0), 0.009)
		b2r = lerpf(b2r, b1r, 0.015)
		var f_base := 54.0 # Snap harmonics to integer cycles across dur_sec (3.5s -> 189/284 cycles or 4.0s exact)
		var f_sub_l := roundf(f_base * dur_sec) / dur_sec
		var f_har_l := roundf(81.0 * dur_sec) / dur_sec
		var f_sub_r := roundf(54.5 * dur_sec) / dur_sec
		var f_har_r := roundf(80.5 * dur_sec) / dur_sec
		var hum_l := sin(TAU * f_sub_l * t) * 0.055 + sin(TAU * f_har_l * t + 0.5) * 0.025
		var hum_r := sin(TAU * f_sub_r * t + 1.1) * 0.055 + sin(TAU * f_har_r * t + 1.8) * 0.025
		l[i] = b2l * 1.15 + hum_l
		r[i] = b2r * 1.15 + hum_r
	return _bake_seamless_loop_wav(l, r, true, MIX_RATE, 0.45)

func _bake_river_loop(dur_sec: float) -> AudioStreamWAV:
	var fade := int(0.45 * MIX_RATE)
	var total := int(dur_sec * MIX_RATE) + fade
	var s := PackedFloat32Array()
	s.resize(total)
	var p := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var lp_low := 0.0
	var lp_mid := 0.0
	var hp_mid := 0.0
	var inv_r := 1.0 / float(MIX_RATE)
	var bub_t := 9.0
	var bub_dur := 0.06
	var bub_f0 := 420.0
	var bub_f1 := 820.0
	var bub_ph := 0.0
	for i in range(total):
		var t := float(i) * inv_r
		var pn := _pink_step(p, _rng.randf_range(-1.0, 1.0))
		# Soft babbling mountain stream current
		var mod1 := 0.72 + 0.28 * sin(TAU * 1.7 * t + sin(TAU * 0.43 * t) * 1.4)
		var mod2 := 0.65 + 0.35 * sin(TAU * 2.9 * t + 1.3)
		lp_low = lerpf(lp_low, pn, 0.045)
		lp_mid = lerpf(lp_mid, pn, 0.16 + 0.08 * mod1)
		hp_mid = lerpf(hp_mid, lp_mid, 0.032)
		var bub := 0.0
		if bub_t >= bub_dur and _rng.randf() < 0.00085:
			bub_t = 0.0
			bub_ph = 0.0
			bub_dur = _rng.randf_range(0.032, 0.068)
			bub_f0 = _rng.randf_range(340.0, 620.0)
			bub_f1 = bub_f0 * _rng.randf_range(1.45, 2.05)
		if bub_t < bub_dur:
			var bu := bub_t / bub_dur
			var bf := lerpf(bub_f0, bub_f1, bu)
			bub_ph += TAU * bf * inv_r
			bub = sin(bub_ph) * sin(PI * bu) * 0.055
			bub_t += inv_r
		s[i] = (lp_low * 0.68 + (lp_mid - hp_mid) * 0.48 * mod2 + bub) * 0.56
	return _bake_seamless_loop_wav(s, s, false, MIX_RATE, 0.45)

func _bake_waterfall_loop(dur_sec: float) -> AudioStreamWAV:
	var fade := int(0.45 * MIX_RATE)
	var total := int(dur_sec * MIX_RATE) + fade
	var s := PackedFloat32Array()
	s.resize(total)
	var p := PackedFloat32Array([0.0, 0.0, 0.0, 0.0])
	var lp_r := 0.0
	var lp_s := 0.0
	var hp_s := 0.0
	var inv_r := 1.0 / float(MIX_RATE)
	for i in range(total):
		var t := float(i) * inv_r
		var pn := _pink_step(p, _rng.randf_range(-1.0, 1.0))
		var swell := 0.88 + 0.12 * sin(TAU * 0.85 * t + sin(TAU * 0.28 * t) * 1.1)
		lp_r = lerpf(lp_r, pn, 0.032)
		lp_s = lerpf(lp_s, pn, 0.19)
		hp_s = lerpf(hp_s, lp_s, 0.035)
		s[i] = (lp_r * 1.05 + (lp_s - hp_s) * 0.58) * swell * 0.52
	return _bake_seamless_loop_wav(s, s, false, MIX_RATE, 0.45)

func _bake_all_clips() -> void:
	# Footsteps (3 organic variations per surface)
	for surf in ["grass", "trail", "rock", "bridge", "snow", "water"]:
		var bank: Array[AudioStreamWAV] = []
		for v in range(3):
			bank.append(_bake_footstep_clip(surf, v))
		_step_clips[surf] = bank

	# Organic alpine birdsong (soft FM warbles & European cuckoo echo)
	_bird_clips.append(_bake_cuckoo_clip())
	_bird_clips.append(_bake_chaffinch_clip(0))
	_bird_clips.append(_bake_chaffinch_clip(1))
	_bird_clips.append(_bake_accentor_clip())

	# Gentle night ambience (crickets & soft distant owl)
	_night_clips.append(_bake_cricket_clip())
	_night_clips.append(_bake_owl_clip())

	# Subterranean water drips with cavern echoes
	for v in range(3):
		_drip_clips.append(_bake_cave_drip_clip(v))

	# Rolling valley thunder (2 variations)
	_thunder_clips.append(_bake_thunder_clip(2.25))
	_thunder_clips.append(_bake_thunder_clip(2.65))

	# Water swim & splash
	_swim_surface_clips.append(_bake_water_sweep_clip(0.36, 0.055, 0.21, 0.025, 360.0, 690.0, 0.52))
	_swim_surface_clips.append(_bake_water_sweep_clip(0.32, 0.065, 0.18, 0.028, 320.0, 620.0, 0.50))
	_swim_under_clip = _bake_water_sweep_clip(0.42, 0.020, 0.045, 0.005, 115.0, 185.0, 0.55)
	_splash_in_clip = _bake_water_sweep_clip(0.44, 0.28, 0.055, 0.022, 290.0, 640.0, 0.72)
	_splash_out_clip = _bake_water_sweep_clip(0.30, 0.22, 0.060, 0.026, 360.0, 740.0, 0.58)

	# Climb & jump
	_grip_clip = _bake_grip_clip(0.085, 0.45)
	_mantle_clip = _bake_grip_clip(0.145, 0.58)
	_jump_clips["takeoff"] = _bake_footstep_clip("trail", 0)
	_jump_clips["wall_jump"] = _bake_grip_clip(0.115, 0.56)
	_jump_clips["land"] = _bake_land_clip()

	# Warm acoustic harmonic discovery & UI cues
	_discovery_clip = _bake_acoustic_chime([523.25, 659.25, 783.99, 1046.5], 0.095, 0.65)
	_build_eco_clip = _bake_acoustic_chime([293.66, 440.0], 0.05, 0.28)
	_build_vegas_clip = _bake_acoustic_chime([659.25, 880.0, 1174.66], 0.05, 0.24)
	_demolish_clip = _bake_land_clip()
	_breath_clip = _bake_breath_clip()

func _bake_footstep_clip(surface: String, variant: int) -> AudioStreamWAV:
	var dur := 0.13 if surface == "grass" else (0.14 if surface == "snow" else (0.20 if surface == "water" else 0.11))
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var lp := 0.0
	var hp := 0.0
	var lp2 := 0.0
	var v_off := float(variant) * 0.11
	for i in range(n):
		var t := float(i) * inv_r
		var u := t / dur
		var wn := _rng.randf_range(-1.0, 1.0)
		if surface == "grass":
			var thump := sin(TAU * (78.0 + v_off * 14.0) * t) * exp(-t * 48.0) * 0.42
			lp = lerpf(lp, wn, 0.14)
			hp = lerpf(hp, lp, 0.03)
			var brush := (lp - hp) * pow(sin(PI * clampf(u * 1.15, 0.0, 1.0)), 0.7) * exp(-t * 22.0) * 0.42
			s[i] = thump + brush
		elif surface == "trail":
			var thump := sin(TAU * (92.0 + v_off * 20.0) * t) * exp(-t * 58.0) * 0.36
			var grit_env := exp(-t * 32.0) + exp(-pow((t - 0.026 - v_off * 0.015) / 0.014, 2.0)) * 0.75 + exp(-pow((t - 0.052) / 0.018, 2.0)) * 0.40
			lp = lerpf(lp, wn, 0.36)
			hp = lerpf(hp, lp, 0.09)
			s[i] = thump + (lp - hp) * clampf(grit_env, 0.0, 1.2) * 0.46
		elif surface == "rock":
			var tap := sin(TAU * (158.0 + v_off * 28.0) * t) * exp(-t * 78.0) * 0.40
			var click := sin(TAU * (460.0 + v_off * 90.0) * t) * exp(-t * 140.0) * 0.22
			lp = lerpf(lp, wn, 0.42)
			hp = lerpf(hp, lp, 0.12)
			s[i] = tap + click + (lp - hp) * exp(-t * 55.0) * 0.34
		elif surface == "bridge":
			var hollow := (sin(TAU * (112.0 + v_off * 12.0) * t) * 0.55 + sin(TAU * (196.0 + v_off * 22.0) * t) * 0.28) * exp(-t * 34.0)
			lp = lerpf(lp, wn, 0.24)
			hp = lerpf(hp, lp, 0.06)
			s[i] = hollow * 0.75 + (lp - hp) * exp(-t * 60.0) * 0.24
		elif surface == "snow":
			var cr := pow(sin(PI * u), 0.65) * (0.65 + 0.35 * sin(TAU * 42.0 * t))
			lp = lerpf(lp, wn, 0.28)
			hp = lerpf(hp, lp, 0.08)
			var pack := sin(TAU * 72.0 * t) * exp(-t * 38.0) * 0.25
			s[i] = pack + (lp - hp) * cr * 0.62
		elif surface == "water":
			var env_w := pow(sin(PI * u), 0.70) * (1.0 - u * 0.25)
			var cut := lerpf(0.24, 0.08, u)
			lp = lerpf(lp, wn, cut)
			lp2 = lerpf(lp2, lp, cut)
			hp = lerpf(hp, lp2, 0.03)
			var bub := 0.0
			if t > 0.035 and t < 0.085:
				var bu := (t - 0.035) / 0.050
				var bph := TAU * (320.0 * (t - 0.035) + 0.5 * (580.0 - 320.0) * (t - 0.035) * bu)
				bub = sin(bph) * sin(PI * bu) * 0.14
			s[i] = (lp2 - hp) * env_w * 0.92 + bub
	return _bake_oneshot_wav(s)

func _bake_cuckoo_clip() -> AudioStreamWAV:
	var dur := 1.05
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var notes := [
		{"t0": 0.02, "dur": 0.16, "f": 739.99, "amp": 0.26},
		{"t0": 0.26, "dur": 0.22, "f": 587.33, "amp": 0.24},
		# Soft distant mountain valley echo
		{"t0": 0.56, "dur": 0.16, "f": 739.99, "amp": 0.06},
		{"t0": 0.80, "dur": 0.22, "f": 587.33, "amp": 0.05}
	]
	for i in range(n):
		var t := float(i) * inv_r
		var val := 0.0
		for nt in notes:
			var dt := t - float(nt["t0"])
			var nd := float(nt["dur"])
			if dt >= 0.0 and dt < nd:
				var u := dt / nd
				var env := smoothstep_val(0.0, 0.18, u) * (1.0 - smoothstep_val(0.45, 1.0, u))
				var f := float(nt["f"]) * (1.0 + sin(TAU * 5.2 * dt) * 0.004)
				val += (sin(TAU * f * dt) + 0.12 * sin(TAU * f * 2.0 * dt)) * env * float(nt["amp"])
		s[i] = val
	return _bake_oneshot_wav(s)

func _bake_chaffinch_clip(variant: int) -> AudioStreamWAV:
	var dur := 0.92
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var phase := 0.0
	var base := 2380.0 if variant == 0 else 2640.0
	var notes := [
		[0.00, 0.075, base * 1.05, base * 0.94],
		[0.10, 0.070, base * 1.12, base * 0.96],
		[0.20, 0.068, base * 1.00, base * 0.88],
		[0.30, 0.062, base * 0.92, base * 0.80],
		[0.40, 0.090, base * 0.84, base * 1.10],
		[0.54, 0.130, base * 1.15, base * 0.82]
	]
	for i in range(n):
		var t := float(i) * inv_r
		var val := 0.0
		for nt in notes:
			var t0 := float(nt[0])
			var nd := float(nt[1])
			var dt := t - t0
			if dt >= 0.0 and dt < nd:
				var u := dt / nd
				var env := sin(PI * u) * (1.0 - u * 0.15)
				var f := lerpf(float(nt[2]), float(nt[3]), u)
				phase += TAU * f * inv_r
				val += (sin(phase) + 0.15 * sin(phase * 2.0)) * env * 0.22
		s[i] = val
	return _bake_oneshot_wav(s)

func _bake_accentor_clip() -> AudioStreamWAV:
	var dur := 0.65
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var phase := 0.0
	for i in range(n):
		var t := float(i) * inv_r
		var val := 0.0
		for k in range(2):
			var dt := t - float(k) * 0.22
			if dt >= 0.0 and dt < 0.13:
				var u := dt / 0.13
				var f := lerpf(2100.0, 2950.0, sin(PI * u))
				phase += TAU * f * inv_r
				val += sin(phase) * sin(PI * u) * 0.18
		s[i] = val
	return _bake_oneshot_wav(s)

func _bake_cricket_clip() -> AudioStreamWAV:
	var dur := 0.55
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	for i in range(n):
		var t := float(i) * inv_r
		var pulse := maxf(0.0, sin(TAU * 18.0 * t))
		var env := sin(PI * clampf(t / dur, 0.0, 1.0))
		s[i] = sin(TAU * 3850.0 * t) * pulse * env * 0.14
	return _bake_oneshot_wav(s)

func _bake_owl_clip() -> AudioStreamWAV:
	var dur := 0.95
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var ph := 0.0
	for i in range(n):
		var t := float(i) * inv_r
		var env := smoothstep_val(0.0, 0.16, t / dur) * (1.0 - smoothstep_val(0.55, 1.0, t / dur))
		var f := lerpf(365.0, 322.0, t / dur) * (1.0 + sin(TAU * 4.8 * t) * 0.008)
		ph += TAU * f * inv_r
		s[i] = (sin(ph) + 0.16 * sin(ph * 2.0)) * env * 0.22
	return _bake_oneshot_wav(s)

func _bake_cave_drip_clip(variant: int) -> AudioStreamWAV:
	var dur := 0.62
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var f0 := 680.0 + float(variant) * 145.0
	var taps := [[0.0, 1.0], [0.14, 0.34], [0.29, 0.15], [0.44, 0.07]]
	var tap_ph := [0.0, 0.0, 0.0, 0.0]
	for i in range(n):
		var t := float(i) * inv_r
		var val := 0.0
		for ti in range(taps.size()):
			var tp: Array = taps[ti]
			var dt := t - float(tp[0])
			if dt >= 0.0 and dt < 0.06:
				var u := dt / 0.06
				var f := lerpf(f0, f0 * 1.72, pow(u, 0.6))
				var nph := float(tap_ph[ti]) + TAU * f * inv_r
				tap_ph[ti] = nph
				var env := sin(PI * u) * exp(-dt * 42.0)
				val += sin(nph) * env * float(tp[1]) * 0.55
		s[i] = val
	return _bake_oneshot_wav(s)

func _bake_thunder_clip(dur_sec: float) -> AudioStreamWAV:
	var n := int(dur_sec * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var lp1 := 0.0
	var lp2 := 0.0
	var sub_ph := 0.0
	for i in range(n):
		var t := float(i) * inv_r
		var u := t / dur_sec
		var crack := exp(-pow((u - 0.07) / 0.045, 2.0)) * 0.95
		var roll := exp(-pow((u - 0.30) / 0.14, 2.0)) * 0.68 + exp(-pow((u - 0.62) / 0.20, 2.0)) * 0.42
		var tail := clampf(1.0 - u, 0.0, 1.0)
		var wn := _rng.randf_range(-1.0, 1.0)
		lp1 = lerpf(lp1, wn, lerpf(0.036, 0.014, u))
		lp2 = lerpf(lp2, lp1, 0.045)
		sub_ph += TAU * (42.0 + sin(TAU * 0.8 * t) * 5.0) * inv_r
		var sub := sin(sub_ph) * 0.22
		s[i] = clampf((lp2 * 3.8 + sub) * (crack + roll) * tail, -0.95, 0.95)
	return _bake_oneshot_wav(s)

func _bake_water_sweep_clip(dur_sec: float, cut0: float, cut1: float, hp_cut: float, bf0: float, bf1: float, gain: float) -> AudioStreamWAV:
	var n := int(dur_sec * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var lp1 := 0.0
	var lp2 := 0.0
	var hp := 0.0
	var bub_ph := 0.0
	for i in range(n):
		var t := float(i) * inv_r
		var u := t / dur_sec
		var env := pow(sin(PI * u), 0.72) * (1.0 - u * 0.28)
		var c := lerpf(cut0, cut1, u)
		lp1 = lerpf(lp1, _rng.randf_range(-1.0, 1.0), c)
		lp2 = lerpf(lp2, lp1, c)
		hp = lerpf(hp, lp2, hp_cut)
		var bub := 0.0
		if t > 0.04 and t < 0.11:
			var bu := (t - 0.04) / 0.07
			bub_ph += TAU * lerpf(bf0, bf1, bu) * inv_r
			bub = sin(bub_ph) * sin(PI * bu) * 0.16
		s[i] = ((lp2 - hp) * 1.45 * env + bub) * gain
	return _bake_oneshot_wav(s)

func _bake_grip_clip(dur_sec: float, gain: float) -> AudioStreamWAV:
	var n := int(dur_sec * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var lp := 0.0
	var hp := 0.0
	for i in range(n):
		var t := float(i) * inv_r
		lp = lerpf(lp, _rng.randf_range(-1.0, 1.0), 0.34)
		hp = lerpf(hp, lp, 0.08)
		var th := sin(TAU * 135.0 * t) * exp(-t * 58.0) * 0.35
		s[i] = (th + (lp - hp) * exp(-t * 28.0) * 0.65) * gain
	return _bake_oneshot_wav(s)

func _bake_land_clip() -> AudioStreamWAV:
	var dur := 0.16
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	var lp := 0.0
	var th_ph := 0.0
	for i in range(n):
		var t := float(i) * inv_r
		th_ph += TAU * lerpf(98.0, 48.0, clampf(t / 0.12, 0.0, 1.0)) * inv_r
		var th := sin(th_ph) * exp(-t * 28.0) * 0.62
		lp = lerpf(lp, _rng.randf_range(-1.0, 1.0), 0.22)
		s[i] = th + lp * exp(-t * 36.0) * 0.42
	return _bake_oneshot_wav(s)

func _bake_acoustic_chime(freqs: Array, step_sec: float, note_dur: float) -> AudioStreamWAV:
	var total_dur := float(freqs.size()) * step_sec + note_dur
	var n := int(total_dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var inv_r := 1.0 / float(MIX_RATE)
	for i in range(n):
		var t := float(i) * inv_r
		var val := 0.0
		for ni in range(freqs.size()):
			var dt := t - float(ni) * step_sec
			if dt >= 0.0 and dt < note_dur:
				var f := float(freqs[ni])
				var env := smoothstep_val(0.0, 0.014, dt) * exp(-dt * 4.8)
				val += (sin(TAU * f * dt) * 0.72 + sin(TAU * f * 2.0 * dt) * 0.20 + sin(TAU * f * 3.0 * dt) * 0.08) * env * 0.28
		s[i] = val
	return _bake_oneshot_wav(s)

func _bake_breath_clip() -> AudioStreamWAV:
	var dur := 0.34
	var n := int(dur * MIX_RATE)
	var s := PackedFloat32Array()
	s.resize(n)
	var lp := 0.0
	var hp := 0.0
	for i in range(n):
		var u := float(i) / float(maxi(1, n - 1))
		var env := pow(sin(PI * u), 1.4)
		lp = lerpf(lp, _rng.randf_range(-1.0, 1.0), 0.14)
		hp = lerpf(hp, lp, 0.03)
		s[i] = (lp - hp) * env * 0.45
	return _bake_oneshot_wav(s)

func smoothstep_val(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(0.0001, edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)
