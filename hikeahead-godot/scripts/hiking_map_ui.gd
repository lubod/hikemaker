class_name HikingMapUI
extends Control

signal map_open_changed(is_open: bool)
signal waypoint_changed(active: bool, label: String)
signal waypoint_arrived(label: String)
signal teleport_requested(pos: Vector2, label: String)
signal map_change_requested(map_id: String, start_id: String)

const TEX_SIZE := 2048
const LIST_MAX := 60 # rows in the sidebar
const REAL_FILTERS := [["all", "Všetky"], ["peak", "Vrcholy"], ["hut", "Chaty"], ["water", "Plesá"], ["ferrata", "Ferraty"], ["start", "Štarty"]]
const GORGE_FILTERS := [["all", "Všetky"], ["peak", "Vrcholy"], ["hut", "Chaty"], ["water", "Voda"], ["ferrata", "Rebríky"], ["boardwalk", "Lávky"], ["start", "Štarty"]]
const LEGEND := "LEGENDA (KST / VKÚ):\n━ Červená / Modrá / Zelená / Žltá trasa\n┄ Oranžová línia  ⛓ %s\n═ Hnedá čiara  ▤ Drevená lávka / Most\n▲ Vrchol   ≈ Pleso/Vodopád   ∩ Jaskyňa\n★ Štart   ⌂ Chata   ◉ Vyhliadka"
const STREAM_COLOR := Color(0.20, 0.50, 0.70, 0.9)
const WILD_FILTERS := [["all", "Všetky"], ["ferrata", "Ferraty"], ["cave", "Jaskyne"], ["peak", "Vrcholy"], ["boardwalk", "Lávky"]]

var map_half := Vector2(735.0, 735.0)
var map_span := Vector2(1470.0, 1470.0)
var minimap_half_m := 120.0
var _contour_minor := 5.0
var _contour_major := 20.0
var _grid_step := 200.0
var _elev_offset := 0.0
var _gorges := false # a map with hundreds of ladders and footbridges: they are listed only in their own categories
var _streams: Array = [] # [line, its box, is a river]
var _is_real_tatry := false

const KST_MAP_COLORS := {
	"red": Color(0.84, 0.16, 0.14),
	"blue": Color(0.14, 0.44, 0.88),
	"green": Color(0.16, 0.62, 0.28),
	"yellow": Color(0.92, 0.72, 0.12)
}

var terrain_ref: TerrainSystem = null
var trails_ref: TrailSystem = null
var _trail_batch_rev := -1
var _trail_world_batches := {}
var ferrata_ref = null
var buildings_ref: BuildingSystem = null
var caves_ref: CaveSystem = null

var base_texture: ImageTexture = null
var _painter := MapPainter.new()
var _full_view := {"task": -1, "tex": null, "rect": Rect2(), "scale": 0.0}
var _mini_view := {"task": -1, "tex": null, "rect": Rect2(), "scale": 0.0}
var _base_view := {"task": -1}
var entries: Array[Dictionary] = []
var active_filter := "all"

var map_open := false
var minimap_visible := true

var player_pos := Vector3(33.2, 12.0, 91.2)
var hiker_at := Vector2.INF # where the hiker waits while the drone flies
var player_yaw := 0.0

var waypoint_active := false
var waypoint_pos := Vector2.ZERO
var waypoint_label := ""
var waypoint_kind := ""

var view_center := Vector2.ZERO
var view_zoom := 1.0
var _max_zoom := 3.8
var _near_zoom := 1.8 # when the map jumps to a place
var _by_importance: Array[Dictionary] = []
var _shown: Array[Dictionary] = [] # places drawn with a marker in the open map
var hovered_entry: Dictionary = {}

# UI nodes
var minimap_panel: PanelContainer = null
var _minimap_canvas: Control = null
var map_backdrop: ColorRect = null
var map_panel: PanelContainer = null
var _map_canvas: Control = null
var _sidebar_list: VBoxContainer = null
var _filter_buttons := {}
var _filter_row: HBoxContainer = null
var _legend_lbl: Label = null
var _search: LineEdit = null
var _maps_popup: PanelContainer = null
var _wp_status_lbl: Label = null
var _tooltip_panel: PanelContainer = null
var _tooltip_lbl: Label = null
var _clear_wp_btn: Button = null
var _teleport_btn: Button = null
var _map_title_lbl: Label = null

var _dragging := false
var _drag_moved := false
var _drag_start_pos := Vector2.ZERO
var _drag_start_center := Vector2.ZERO
var _pulse_t := 0.0
var _pulse_redraw_accum := 0.0
var _minimap_bottom_margin := 74.0
var _last_catalog_refresh := -10.0
var _last_vp_size := Vector2.ZERO

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()
	_sync_viewport_layout()
	if get_viewport() != null:
		get_viewport().size_changed.connect(_sync_viewport_layout)

func _sync_viewport_layout() -> void:
	var vp := get_viewport_rect().size
	if vp.x < 10.0 or vp.y < 10.0:
		return
	_last_vp_size = vp
	position = Vector2.ZERO
	size = vp
	if map_backdrop != null:
		map_backdrop.position = Vector2.ZERO
		map_backdrop.size = vp
	if map_panel != null:
		var pad_x := clampf(vp.x * 0.03, 14.0, 48.0)
		var pad_y := clampf(vp.y * 0.04, 14.0, 40.0)
		map_panel.position = Vector2(pad_x, pad_y)
		map_panel.size = Vector2(vp.x - pad_x * 2.0, vp.y - pad_y * 2.0)
		map_panel.clip_contents = true
	if minimap_panel != null:
		minimap_panel.position = Vector2(vp.x - 212.0, vp.y - 196.0 - _minimap_bottom_margin)
		minimap_panel.size = Vector2(196.0, 196.0)

func set_minimap_bottom_margin(margin: float) -> void:
	if is_equal_approx(_minimap_bottom_margin, margin):
		return
	_minimap_bottom_margin = margin
	_sync_viewport_layout()

func _process(dt: float) -> void:
	_take_base()
	var cur_vp := get_viewport_rect().size
	if cur_vp != _last_vp_size:
		_sync_viewport_layout()
	if map_open or (minimap_visible and waypoint_active):
		_pulse_t += dt * 3.8
		_pulse_redraw_accum += dt
		if _pulse_redraw_accum >= 0.066:
			_pulse_redraw_accum = 0.0
			if map_open and _map_canvas != null:
				_map_canvas.queue_redraw()
			elif minimap_visible and not map_open and _minimap_canvas != null and waypoint_active:
				_minimap_canvas.queue_redraw()

func set_world_refs(terrain: TerrainSystem, trails: TrailSystem, ferrata, buildings: BuildingSystem, caves: CaveSystem = null) -> void:
	terrain_ref = terrain
	trails_ref = trails
	ferrata_ref = ferrata
	buildings_ref = buildings
	caves_ref = caves
	if terrain_ref != null and terrain_ref.is_real_tatry_map():
		_is_real_tatry = true
		map_half = terrain_ref.half_world
		map_span = terrain_ref.world_size
		minimap_half_m = 360.0 if map_span.x > 8000.0 else 320.0
		_contour_minor = 25.0
		_contour_major = 100.0
		_grid_step = 1000.0
		_elev_offset = terrain_ref.elevation_offset_m
		_max_zoom = maxf(3.8, map_span.x / 900.0)
		_near_zoom = maxf(1.8, map_span.x / 5000.0)
		view_zoom = maxf(1.0, map_span.x / 9000.0)
		_gorges = terrain_ref.real_map_data.has("walkways")
		_streams.clear()
		for st in terrain_ref.real_map_data.get("streams", []):
			var line := PackedVector2Array()
			for p in st["points"]:
				line.append(Vector2(p[0], p[1]))
			var box := Rect2(line[0], Vector2.ZERO)
			for q in line:
				box = box.expand(q)
			_streams.append([line, box.grow(1.0), String(st["kind"]) == "river"])
		_build_filters(GORGE_FILTERS if _gorges else REAL_FILTERS)
		if _legend_lbl != null and _gorges:
			_legend_lbl.text = LEGEND % "Rebrík, kramle\n▶ Šípka: jednosmerná trasa"
		if _map_title_lbl != null:
			_map_title_lbl.text = "Turistická mapa — %s" % terrain_ref.dem_source_name
		base_texture = null
	else:
		_is_real_tatry = false
		map_half = Vector2(735.0, 735.0)
		map_span = Vector2(1470.0, 1470.0)
		minimap_half_m = 120.0
		_contour_minor = 5.0
		_contour_major = 20.0
		_grid_step = 200.0
		_elev_offset = 0.0
		_gorges = false
		_streams.clear()
		_build_filters(WILD_FILTERS)
		if _map_title_lbl != null:
			_map_title_lbl.text = "Turistická mapa — Vysoké Tatry & Dolina"
	if base_texture == null and terrain_ref != null:
		bake_terrain_map(terrain_ref)
	refresh_catalog()
	if _minimap_canvas != null:
		_minimap_canvas.queue_redraw()
	if _map_canvas != null:
		_map_canvas.queue_redraw()

func _glass_box(bg: Color, border: Color, rad: int = 12, pad: int = 10) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(rad)
	sb.content_margin_left = pad
	sb.content_margin_right = pad
	sb.content_margin_top = pad
	sb.content_margin_bottom = pad
	return sb

func _btn_flat(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(7)
	sb.content_margin_left = 8
	sb.content_margin_right = 8
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb

func _style_map_btn(b: Button, accent: bool = false) -> void:
	b.focus_mode = Control.FOCUS_NONE
	var bg := Color(0.84, 0.62, 0.16, 0.28) if accent else Color(1.0, 1.0, 1.0, 0.09)
	var bd := Color(0.95, 0.78, 0.34, 0.65) if accent else Color(0.84, 0.78, 0.64, 0.26)
	b.add_theme_stylebox_override("normal", _btn_flat(bg, bd))
	b.add_theme_stylebox_override("hover", _btn_flat(Color(1.0, 1.0, 1.0, 0.18), bd))
	b.add_theme_stylebox_override("pressed", _btn_flat(Color(0.88, 0.68, 0.20, 0.45), Color(0.98, 0.86, 0.48)))
	b.add_theme_font_size_override("font_size", 12)

func _build_ui() -> void:
	# --- Compact Live Corner Minimap (Bottom-Right above fp_bar) ---
	minimap_panel = PanelContainer.new()
	minimap_panel.add_theme_stylebox_override("panel", _glass_box(Color(0.06, 0.08, 0.07, 0.84), Color(0.84, 0.74, 0.52, 0.50), 12, 4))
	minimap_panel.visible = minimap_visible
	add_child(minimap_panel)

	var mm_wrap := Control.new()
	mm_wrap.custom_minimum_size = Vector2(188, 188)
	mm_wrap.clip_contents = true
	mm_wrap.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	minimap_panel.add_child(mm_wrap)

	_minimap_canvas = Control.new()
	_minimap_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_minimap_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_minimap_canvas.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_minimap_canvas.draw.connect(_draw_minimap)
	_minimap_canvas.gui_input.connect(func(ev: InputEvent):
		if ev is InputEventMouseButton and (ev as InputEventMouseButton).pressed and (ev as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			toggle_full_map()
			accept_event()
	)
	mm_wrap.add_child(_minimap_canvas)

	var mm_badge := Label.new()
	mm_badge.text = "Mapa (M)"
	mm_badge.add_theme_font_size_override("font_size", 10)
	mm_badge.add_theme_color_override("font_color", Color(0.96, 0.88, 0.62))
	mm_badge.add_theme_color_override("font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	mm_badge.add_theme_constant_override("shadow_offset_x", 1)
	mm_badge.add_theme_constant_override("shadow_offset_y", 1)
	mm_badge.position = Vector2(6, 168)
	mm_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mm_wrap.add_child(mm_badge)

	# --- Full-Screen Interactive Tourist Map Overlay ---
	map_backdrop = ColorRect.new()
	map_backdrop.color = Color(0.02, 0.03, 0.04, 0.68)
	map_backdrop.visible = false
	map_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(map_backdrop)

	map_panel = PanelContainer.new()
	map_panel.add_theme_stylebox_override("panel", _glass_box(Color(0.07, 0.08, 0.07, 0.95), Color(0.86, 0.75, 0.50, 0.55), 14, 12))
	map_backdrop.add_child(map_panel)

	var root_vb := VBoxContainer.new()
	root_vb.add_theme_constant_override("separation", 8)
	map_panel.add_child(root_vb)

	# Header bar
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override("separation", 8)
	root_vb.add_child(hdr)

	_map_title_lbl = Label.new()
	_map_title_lbl.text = "Turistická mapa — Vysoké Tatry & Dolina"
	_map_title_lbl.add_theme_font_size_override("font_size", 16)
	_map_title_lbl.add_theme_color_override("font_color", Color(0.96, 0.89, 0.68))
	_map_title_lbl.clip_text = true
	_map_title_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_map_title_lbl.custom_minimum_size = Vector2(220, 0)
	_map_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_title_lbl.size_flags_stretch_ratio = 1.4
	hdr.add_child(_map_title_lbl)

	_wp_status_lbl = Label.new()
	_wp_status_lbl.text = "Klikni na atrakciu alebo na mapu pre navigáciu"
	_wp_status_lbl.add_theme_font_size_override("font_size", 12)
	_wp_status_lbl.add_theme_color_override("font_color", Color(0.76, 0.82, 0.74))
	_wp_status_lbl.clip_text = true
	_wp_status_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_wp_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_wp_status_lbl.size_flags_stretch_ratio = 1.0
	hdr.add_child(_wp_status_lbl)

	var z_out := Button.new()
	z_out.text = "−"
	_style_map_btn(z_out)
	z_out.pressed.connect(func(): _adjust_zoom(0.78))
	hdr.add_child(z_out)

	var z_in := Button.new()
	z_in.text = "+"
	_style_map_btn(z_in)
	z_in.pressed.connect(func(): _adjust_zoom(1.28))
	hdr.add_child(z_in)

	var center_btn := Button.new()
	center_btn.text = "Na mňa"
	_style_map_btn(center_btn)
	center_btn.pressed.connect(func():
		view_center = Vector2(player_pos.x, player_pos.z)
		view_zoom = maxf(view_zoom, _near_zoom)
		_clamp_view_center()
		_map_canvas.queue_redraw()
	)
	hdr.add_child(center_btn)

	var maps_btn := Button.new()
	maps_btn.text = "Iná mapa…"
	_style_map_btn(maps_btn)
	maps_btn.pressed.connect(func(): _maps_popup.visible = not _maps_popup.visible)
	hdr.add_child(maps_btn)

	_teleport_btn = Button.new()
	_teleport_btn.text = "⚡ Presunúť na cieľ"
	_style_map_btn(_teleport_btn, true)
	_teleport_btn.disabled = true
	_teleport_btn.pressed.connect(func():
		if waypoint_active:
			teleport_requested.emit(waypoint_pos, waypoint_label)
	)
	hdr.add_child(_teleport_btn)

	_clear_wp_btn = Button.new()
	_clear_wp_btn.text = "Zrušiť cieľ"
	_style_map_btn(_clear_wp_btn)
	_clear_wp_btn.disabled = true
	_clear_wp_btn.pressed.connect(func(): clear_waypoint())
	hdr.add_child(_clear_wp_btn)

	var close_btn := Button.new()
	close_btn.text = "Zavrieť (M / Esc)"
	_style_map_btn(close_btn, true)
	close_btn.pressed.connect(func(): set_map_open(false))
	hdr.add_child(close_btn)

	# Body split (70% canvas / 30% sidebar)
	var body_hb := HBoxContainer.new()
	body_hb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body_hb.add_theme_constant_override("separation", 10)
	root_vb.add_child(body_hb)

	var map_frame := PanelContainer.new()
	map_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_frame.size_flags_stretch_ratio = 2.4
	map_frame.add_theme_stylebox_override("panel", _glass_box(Color(0.10, 0.12, 0.10, 1.0), Color(0.84, 0.75, 0.54, 0.42), 10, 3))
	body_hb.add_child(map_frame)

	var map_clip := Control.new()
	map_clip.set_anchors_preset(Control.PRESET_FULL_RECT)
	map_clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_clip.size_flags_vertical = Control.SIZE_EXPAND_FILL
	map_clip.clip_contents = true
	map_frame.add_child(map_clip)

	_map_canvas = Control.new()
	_map_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_map_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_map_canvas.mouse_default_cursor_shape = Control.CURSOR_CROSS
	_map_canvas.draw.connect(_draw_full_map)
	_map_canvas.gui_input.connect(_on_map_gui_input)
	_map_canvas.mouse_exited.connect(func():
		hovered_entry = {}
		if _tooltip_panel != null:
			_tooltip_panel.visible = false
	)
	map_clip.add_child(_map_canvas)

	_tooltip_panel = PanelContainer.new()
	_tooltip_panel.visible = false
	_tooltip_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tooltip_panel.add_theme_stylebox_override("panel", _glass_box(Color(0.05, 0.06, 0.06, 0.92), Color(0.95, 0.80, 0.40, 0.65), 8, 6))
	map_clip.add_child(_tooltip_panel)

	_tooltip_lbl = Label.new()
	_tooltip_lbl.add_theme_font_size_override("font_size", 11)
	_tooltip_lbl.add_theme_color_override("font_color", Color(0.98, 0.94, 0.84))
	_tooltip_panel.add_child(_tooltip_lbl)

	# Sidebar (Filters + Attractions List + Legend)
	var side_vb := VBoxContainer.new()
	side_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_vb.size_flags_stretch_ratio = 1.0
	side_vb.custom_minimum_size = Vector2(250, 0)
	side_vb.add_theme_constant_override("separation", 6)
	body_hb.add_child(side_vb)

	_search = LineEdit.new()
	_search.placeholder_text = "Hľadať miesto…"
	_search.clear_button_enabled = true
	_search.add_theme_font_size_override("font_size", 12)
	_search.text_changed.connect(func(_t: String): _rebuild_sidebar())
	_search.text_submitted.connect(func(_t: String):
		var found := _listed_entries()
		if not found.is_empty():
			_go_to_entry(found[0])
	)
	side_vb.add_child(_search)

	_filter_row = HBoxContainer.new()
	_filter_row.add_theme_constant_override("separation", 4)
	side_vb.add_child(_filter_row)
	_build_filters(WILD_FILTERS)

	var list_scroll := ScrollContainer.new()
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side_vb.add_child(list_scroll)

	_sidebar_list = VBoxContainer.new()
	_sidebar_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sidebar_list.add_theme_constant_override("separation", 4)
	list_scroll.add_child(_sidebar_list)

	# Legend box
	var leg_panel := PanelContainer.new()
	leg_panel.add_theme_stylebox_override("panel", _glass_box(Color(0.05, 0.06, 0.06, 0.85), Color(0.84, 0.75, 0.54, 0.30), 8, 8))
	side_vb.add_child(leg_panel)

	var leg_lbl := Label.new()
	_legend_lbl = leg_lbl
	leg_lbl.text = LEGEND % "Via Ferrata (B/C–D)"
	leg_lbl.add_theme_font_size_override("font_size", 11)
	leg_lbl.add_theme_color_override("font_color", Color(0.84, 0.82, 0.74))
	leg_panel.add_child(leg_lbl)
	_build_maps_popup()

func _build_filters(filters: Array) -> void:
	for ch in _filter_row.get_children():
		ch.queue_free()
	_filter_buttons.clear()
	active_filter = "all"
	for pair in filters:
		var f_id: String = pair[0]
		var fb := Button.new()
		fb.text = pair[1]
		fb.toggle_mode = true
		fb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_style_map_btn(fb, f_id == "all")
		fb.add_theme_font_size_override("font_size", 11)
		fb.set_pressed_no_signal(f_id == active_filter)
		fb.pressed.connect(func(): _set_filter(f_id))
		_filter_row.add_child(fb)
		_filter_buttons[f_id] = fb

# The other maps, each with a choice of the place to start from
func _build_maps_popup() -> void:
	_maps_popup = PanelContainer.new()
	_maps_popup.visible = false
	_maps_popup.add_theme_stylebox_override("panel", _glass_box(Color(0.06, 0.07, 0.07, 0.98), Color(0.95, 0.80, 0.40, 0.65), 12, 16))
	map_backdrop.add_child(_maps_popup)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 12)
	_maps_popup.add_child(vb)
	var head := Label.new()
	head.text = "Kam sa vyberieme?"
	head.add_theme_font_size_override("font_size", 17)
	head.add_theme_color_override("font_color", Color(0.96, 0.89, 0.68))
	vb.add_child(head)
	for m in MapCatalog.MAPS:
		var id: String = m["id"]
		if not TerrainSystem.has_map(id):
			continue
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		vb.add_child(row)
		var text := Label.new()
		text.text = "%s\n%s" % [m["name"], m["about"]]
		text.add_theme_font_size_override("font_size", 13)
		text.custom_minimum_size = Vector2(430, 0)
		row.add_child(text)
		var starts := OptionButton.new()
		starts.focus_mode = Control.FOCUS_NONE
		starts.custom_minimum_size = Vector2(210, 0)
		for s in m["starts"]:
			starts.add_item(s[1])
		row.add_child(starts)
		var go := Button.new()
		go.text = "Vyraziť"
		_style_map_btn(go, true)
		go.pressed.connect(func():
			_maps_popup.visible = false
			map_change_requested.emit(id, String(m["starts"][starts.selected][0]))
		)
		row.add_child(go)
	var cancel := Button.new()
	cancel.text = "Zostať tu"
	_style_map_btn(cancel)
	cancel.pressed.connect(func(): _maps_popup.visible = false)
	vb.add_child(cancel)
	_maps_popup.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_maps_popup.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_maps_popup.grow_vertical = Control.GROW_DIRECTION_BOTH

# The whole map in one coarse picture; _sharpen adds the visible part in full resolution
func bake_terrain_map(terrain: TerrainSystem) -> void:
	_painter.terrain = terrain
	_painter.contour_minor = _contour_minor
	_painter.contour_major = _contour_major
	_painter.grid_step = _grid_step
	# A rough picture at once, the good one is painted while the game already runs
	base_texture = ImageTexture.create_from_image(_paint_base(TEX_SIZE / 6, true))
	_base_view["task"] = WorkerThreadPool.add_task(func() -> void: _base_view["img"] = _paint_base(TEX_SIZE), false, "Paint map")

func _paint_base(width: int, urgent: bool = false) -> Image:
	var img := _painter.paint(Rect2(-map_half, map_span), Vector2i(width, int(width * map_span.y / map_span.x)), urgent)
	img.generate_mipmaps()
	return img

func _take_base() -> void:
	if int(_base_view["task"]) >= 0 and WorkerThreadPool.is_task_completed(int(_base_view["task"])):
		WorkerThreadPool.wait_for_task_completion(int(_base_view["task"]))
		_base_view["task"] = -1
		base_texture = ImageTexture.create_from_image(_base_view["img"])

# Repaints the picture under a canvas in the background when the view has left it
func _sharpen(view: Dictionary, wanted: Rect2, px_per_m: float, canvas: Control) -> void:
	if int(view["task"]) >= 0:
		if not WorkerThreadPool.is_task_completed(int(view["task"])):
			return
		WorkerThreadPool.wait_for_task_completion(int(view["task"]))
		view["task"] = -1
		view["tex"] = ImageTexture.create_from_image(view["img"])
		view["rect"] = view["next"]
		view["scale"] = view["next_scale"]
		canvas.queue_redraw()
	wanted = wanted.intersection(Rect2(-map_half, map_span))
	if terrain_ref == null or wanted.size.x < 1.0 or wanted.size.y < 1.0 or px_per_m <= TEX_SIZE / map_span.x:
		return
	if (view["rect"] as Rect2).encloses(wanted) and is_equal_approx(float(view["scale"]), px_per_m):
		return
	var r := wanted.grow(minf(wanted.size.x, wanted.size.y) * 0.25).intersection(Rect2(-map_half, map_span))
	view["next"] = r
	view["next_scale"] = px_per_m
	view["task"] = WorkerThreadPool.add_task(func() -> void:
		view["img"] = _painter.paint(r, Vector2i((r.size * px_per_m).ceil()).clamp(Vector2i.ONE, Vector2i(3000, 3000)))
	, false, "Paint map view")

func _exit_tree() -> void:
	for view in [_full_view, _mini_view, _base_view]:
		if int(view["task"]) >= 0:
			WorkerThreadPool.wait_for_task_completion(int(view["task"]))

func refresh_catalog() -> void:
	entries.clear()
	if terrain_ref != null:
		for lm in terrain_ref.landmarks:
			var id := String(lm["id"])
			var p3: Vector3 = lm["pos"]
			var cat := "sight"
			var icon := "◆"
			var col := Color(0.95, 0.80, 0.34)
			var lm_cat := String(lm.get("category", ""))
			if lm_cat == "water" or id in ["lake", "waterfall", "azure_tarn", "hotsprings", "velicke_pleso", "dlhe_pleso", "velicky_vodopad"]:
				cat = "water"
				icon = "≈"
				col = Color(0.38, 0.84, 0.98)
			elif lm_cat in ["peak", "pass"] or id in ["summit", "sunridge", "crag", "highland_pass", "vychodna_vysoka", "gerlach", "polsky_hreben"]:
				cat = "peak"
				icon = "▲"
				col = Color(0.96, 0.62, 0.38)
			elif lm_cat == "hut":
				cat = "hut" if _is_real_tatry else "sight"
				icon = "⌂"
				col = Color(0.98, 0.78, 0.42)
			elif lm_cat == "start":
				cat = "start" if _is_real_tatry else "sight"
				icon = "★"
				col = Color(0.46, 0.92, 0.52)
			elif id in ["crystal_grotto", "echo_tunnel", "frostfang_ice"]:
				cat = "cave"
				icon = "∩"
				col = Color(0.72, 0.66, 1.0)
			elif id == "cedars":
				cat = "sight"
				icon = "♣"
				col = Color(0.50, 0.88, 0.52)
			entries.append({
				"id": "lm_" + id,
				"name": String(lm["name"]),
				"subtitle": String(lm.get("subtitle", "")),
				"category": cat,
				"icon": icon,
				"color": col,
				"pos": Vector2(p3.x, p3.z),
				"elev": int(round(p3.y + _elev_offset)),
				"discovered": bool(lm.get("discovered", false)),
				"grade": ""
			})

	if ferrata_ref != null:
		for fr_var in ferrata_ref.ferratas:
			var fr: Dictionary = fr_var
			var samples: Array = fr.get("samples", [])
			if samples.is_empty():
				continue
			var s0: Vector3 = (samples[0] as Dictionary)["pos"]
			var grade := String(fr.get("grade", "B/C"))
			entries.append({
				"id": "fr_" + String(fr["id"]),
				"name": String(fr["name"]) if _gorges else "%s (%s)" % [String(fr["name"]), grade],
				"subtitle": "%s • %dm" % ["Zaistená cesta" if not _gorges else ("Kramle" if fr["style"] == "rungs" else "Rebrík"), int(round(float(fr.get("total_len", 0.0))))],
				"category": "ferrata",
				"icon": "⛓",
				"color": Color(0.98, 0.52, 0.16),
				"pos": Vector2(s0.x, s0.z),
				"elev": int(round(s0.y + _elev_offset)),
				"discovered": false,
				"grade": grade
			})
		for bw_var in ferrata_ref.boardwalks:
			var bw: Dictionary = bw_var
			var segs: Array = bw.get("segs", [])
			if segs.is_empty():
				continue
			var mid_seg: Dictionary = segs[int(segs.size() >> 1)]
			var mp: Vector3 = ((mid_seg["a"] as Vector3) + (mid_seg["b"] as Vector3)) * 0.5
			entries.append({
				"id": "bw_" + String(bw["id"]),
				"name": String(bw["name"]),
				"subtitle": "%s • %dm" % [FerrataSystem.DECK_LABELS[bw.get("kind", "planks")], int(round(float(bw.get("total_len", 0.0))))],
				"category": "boardwalk",
				"icon": "▤",
				"color": Color(0.84, 0.64, 0.36),
				"pos": Vector2(mp.x, mp.z),
				"elev": int(round(mp.y + _elev_offset)),
				"discovered": false,
				"grade": ""
			})
	_by_importance = entries.duplicate()
	_by_importance.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _importance(a) > _importance(b))
	_rebuild_sidebar()

# When places are too close to each other on the map, the more important one is drawn
func _importance(e: Dictionary) -> float:
	var cat := String(e["category"])
	if not _is_real_tatry:
		return 2.0 if cat == "ferrata" else (1.0 if cat in ["peak", "water", "cave"] else 0.0)
	return float(e["elev"]) + float({"hut": 2500.0, "start": 2200.0, "peak": 1000.0, "ferrata": 600.0}.get(cat, 0.0))

func _set_filter(f_id: String) -> void:
	active_filter = f_id
	for k in _filter_buttons.keys():
		(_filter_buttons[k] as Button).set_pressed_no_signal(String(k) == f_id)
	_rebuild_sidebar()

func _rebuild_sidebar() -> void:
	if _sidebar_list == null:
		return
	for ch in _sidebar_list.get_children():
		ch.queue_free()
	var p2 := Vector2(player_pos.x, player_pos.z)
	for e in _listed_entries():
		var ep: Vector2 = e["pos"]
		var dist := int(round(p2.distance_to(ep)))
		var brg := _bearing_cardinal(p2, ep)
		var disc_tag := " ✓" if bool(e["discovered"]) else ""
		var btn := Button.new()
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.text = "%s %s%s\n    %dm %s • %d m n.m." % [String(e["icon"]), String(e["name"]), disc_tag, dist, brg, int(e["elev"])]
		var is_wp := waypoint_active and waypoint_pos.distance_to(ep) < 3.0
		_style_map_btn(btn, is_wp)
		btn.add_theme_font_size_override("font_size", 11)
		btn.add_theme_color_override("font_color", e["color"] if is_wp else Color(0.92, 0.90, 0.84))
		btn.pressed.connect(func(): _go_to_entry(e))
		_sidebar_list.add_child(btn)

# Places for the sidebar, nearest first; a search looks through all categories
func _listed_entries() -> Array[Dictionary]:
	var p2 := Vector2(player_pos.x, player_pos.z)
	var wanted := _plain(_search.text) if _search != null else ""
	var out: Array[Dictionary] = []
	for e in entries:
		if wanted != "":
			if _plain(e["name"]).contains(wanted):
				out.append(e)
		elif _is_listed(e):
			out.append(e)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return p2.distance_squared_to(a["pos"] as Vector2) < p2.distance_squared_to(b["pos"] as Vector2)
	)
	return out.slice(0, LIST_MAX)

func _is_listed(e: Dictionary) -> bool:
	if active_filter == "all":
		return not (_gorges and String(e["category"]) in ["ferrata", "boardwalk"])
	return String(e["category"]) == active_filter

func _go_to_entry(e: Dictionary) -> void:
	set_waypoint(e["pos"], String(e["name"]), String(e["category"]))
	view_center = e["pos"]
	view_zoom = maxf(view_zoom, _near_zoom)
	_clamp_view_center()
	if _map_canvas != null:
		_map_canvas.queue_redraw()

# Lower case without accents, so that "krivan" finds Kriváň
static func _plain(text: String) -> String:
	var out := text.to_lower().strip_edges()
	for pair in ["áäa", "čc", "ďd", "éěe", "íi", "ĺľl", "ňn", "óôöo", "ŕřr", "šs", "ťt", "úůüu", "ýy", "žz"]:
		for i in range(pair.length() - 1):
			out = out.replace(pair[i], pair[-1])
	return out

func is_map_open() -> bool:
	return map_open

func set_map_open(open: bool) -> void:
	if map_open == open:
		return
	map_open = open
	map_backdrop.visible = open
	if minimap_panel != null:
		minimap_panel.visible = minimap_visible and not open
	if open:
		_sync_viewport_layout()
		refresh_catalog()
		view_center = Vector2(player_pos.x, player_pos.z)
		_clamp_view_center()
		if _map_canvas != null:
			_map_canvas.queue_redraw()
	else:
		_maps_popup.visible = false
		_search.release_focus()
		_dragging = false
		_drag_moved = false
		hovered_entry = {}
		if _tooltip_panel != null:
			_tooltip_panel.visible = false
	map_open_changed.emit(open)

func toggle_full_map() -> bool:
	set_map_open(not map_open)
	return map_open

func is_minimap_visible() -> bool:
	return minimap_visible

func set_minimap_visible(vis: bool) -> void:
	minimap_visible = vis
	if minimap_panel != null:
		minimap_panel.visible = vis and not map_open
	if vis and not map_open and _minimap_canvas != null:
		_minimap_canvas.queue_redraw()

func toggle_minimap() -> bool:
	set_minimap_visible(not minimap_visible)
	return minimap_visible

func set_waypoint(pos: Vector2, label: String, kind: String = "") -> void:
	waypoint_active = true
	waypoint_pos = pos
	waypoint_label = label
	waypoint_kind = kind
	if _clear_wp_btn != null:
		_clear_wp_btn.disabled = false
	if _teleport_btn != null:
		_teleport_btn.disabled = false
	if _wp_status_lbl != null:
		var d := int(round(Vector2(player_pos.x, player_pos.z).distance_to(pos)))
		var brg := _bearing_cardinal(Vector2(player_pos.x, player_pos.z), pos)
		_wp_status_lbl.text = "Cieľ: %s • %dm (%s)" % [label, d, brg]
		_wp_status_lbl.add_theme_color_override("font_color", Color(0.99, 0.86, 0.40))
	_rebuild_sidebar()
	if _map_canvas != null:
		_map_canvas.queue_redraw()
	if _minimap_canvas != null:
		_minimap_canvas.queue_redraw()
	waypoint_changed.emit(true, label)

func clear_waypoint() -> void:
	if not waypoint_active:
		return
	waypoint_active = false
	waypoint_label = ""
	waypoint_kind = ""
	if _clear_wp_btn != null:
		_clear_wp_btn.disabled = true
	if _teleport_btn != null:
		_teleport_btn.disabled = true
	if _wp_status_lbl != null:
		_wp_status_lbl.text = "Klikni na atrakciu alebo na mapu pre navigáciu"
		_wp_status_lbl.add_theme_color_override("font_color", Color(0.76, 0.82, 0.74))
	_rebuild_sidebar()
	if _map_canvas != null:
		_map_canvas.queue_redraw()
	if _minimap_canvas != null:
		_minimap_canvas.queue_redraw()
	waypoint_changed.emit(false, "")

func get_active_waypoint_info(p_pos: Vector3) -> Dictionary:
	if not waypoint_active:
		return {"active": false, "label": "", "distance": 0, "bearing_cardinal": "", "pos": Vector2.ZERO}
	var p2 := Vector2(p_pos.x, p_pos.z)
	return {
		"active": true,
		"label": waypoint_label,
		"distance": int(round(p2.distance_to(waypoint_pos))),
		"bearing_cardinal": _bearing_cardinal(p2, waypoint_pos),
		"pos": waypoint_pos
	}

func update_player_state(p_pos: Vector3, p_yaw: float, in_cave: bool = false) -> void:
	player_pos = p_pos
	player_yaw = p_yaw
	if waypoint_active:
		var d := Vector2(p_pos.x, p_pos.z).distance_to(waypoint_pos)
		if not map_open and d < 12.0 and (waypoint_kind != "cave" or in_cave):
			var arrived_lbl := waypoint_label
			clear_waypoint()
			waypoint_arrived.emit(arrived_lbl)
		elif _wp_status_lbl != null:
			var brg := _bearing_cardinal(Vector2(p_pos.x, p_pos.z), waypoint_pos)
			_wp_status_lbl.text = "Cieľ: %s • %dm (%s)" % [waypoint_label, int(round(d)), brg]
	if minimap_visible and not map_open and _minimap_canvas != null:
		_minimap_canvas.queue_redraw()
	if map_open and _map_canvas != null:
		_map_canvas.queue_redraw()

func get_map_summary() -> Dictionary:
	var lm_c := 0
	var fr_c := 0
	var bw_c := 0
	for e in entries:
		var cat := String(e["category"])
		if cat == "ferrata":
			fr_c += 1
		elif cat == "boardwalk":
			bw_c += 1
		else:
			lm_c += 1
	return {
		"tex_w": base_texture.get_width() if base_texture != null else 0,
		"tex_h": base_texture.get_height() if base_texture != null else 0,
		"entry_count": entries.size(),
		"landmark_count": lm_c,
		"ferrata_count": fr_c,
		"boardwalk_count": bw_c,
		"map_open": map_open,
		"minimap_visible": minimap_visible,
		"has_waypoint": waypoint_active
	}

func _bearing_cardinal(from_p: Vector2, to_p: Vector2) -> String:
	var d := to_p - from_p
	if d.length_squared() < 0.01:
		return "N"
	# In Godot XZ, -Z is North (N), +X is East (E)
	var ang := fposmod(atan2(d.x, -d.y), TAU)
	var dirs := ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
	var idx := int(round(ang / (TAU / 8.0))) % 8
	return dirs[idx]

func _adjust_zoom(factor: float) -> void:
	view_zoom = clampf(view_zoom * factor, 1.0, _max_zoom)
	_clamp_view_center()
	if _map_canvas != null:
		_map_canvas.queue_redraw()

func _clamp_view_center() -> void:
	var half_x := map_half.x / view_zoom
	var half_y := map_half.y / view_zoom
	if _map_canvas != null and _map_canvas.size.x > 1.0 and _map_canvas.size.y > 1.0:
		var xf := _full_map_xform(_map_canvas.size)
		var ppm := maxf(0.0001, float(xf["px_per_m"]))
		half_x = (_map_canvas.size.x * 0.5) / ppm
		half_y = (_map_canvas.size.y * 0.5) / ppm
	var lim_x := maxf(0.0, map_half.x - half_x)
	var lim_y := maxf(0.0, map_half.y - half_y)
	view_center.x = clampf(view_center.x, -lim_x, lim_x)
	view_center.y = clampf(view_center.y, -lim_y, lim_y)

func _full_map_xform(canvas_sz: Vector2) -> Dictionary:
	var px_per_m := minf(canvas_sz.x / map_span.x, canvas_sz.y / map_span.y) * view_zoom
	return {"px_per_m": px_per_m, "center_px": canvas_sz * 0.5, "view_center": view_center}

func _w2s(w: Vector2, xf: Dictionary) -> Vector2:
	return (xf["center_px"] as Vector2) + (w - (xf["view_center"] as Vector2)) * float(xf["px_per_m"])

func _s2w(s: Vector2, xf: Dictionary) -> Vector2:
	return (xf["view_center"] as Vector2) + (s - (xf["center_px"] as Vector2)) / maxf(0.0001, float(xf["px_per_m"]))

func _world_to_screen_xform(xf: Dictionary) -> Transform2D:
	var k := float(xf["px_per_m"])
	return Transform2D(Vector2(k, 0.0), Vector2(0.0, k), (xf["center_px"] as Vector2) - (xf["view_center"] as Vector2) * k)

func _on_map_gui_input(event: InputEvent) -> void:
	var xf := _full_map_xform(_map_canvas.size)
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_adjust_zoom(1.18)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_adjust_zoom(0.84)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = true
				_drag_moved = false
				_drag_start_pos = mb.position
				_drag_start_center = view_center
				_search.release_focus()
				_maps_popup.visible = false
			else:
				if _dragging and not _drag_moved:
					_handle_map_click(mb.position, xf)
				_dragging = false
			accept_event()
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		if _dragging:
			var delta_px := mm.position - _drag_start_pos
			if delta_px.length() > 5.0:
				_drag_moved = true
			view_center = _drag_start_center - delta_px / maxf(0.0001, float(xf["px_per_m"]))
			_clamp_view_center()
			_map_canvas.queue_redraw()
			accept_event()
		else:
			_update_hover(mm.position, xf)

func _handle_map_click(click_px: Vector2, xf: Dictionary) -> void:
	var hit := _find_entry_at_px(click_px, xf, 20.0)
	if not hit.is_empty():
		set_waypoint(hit["pos"] as Vector2, String(hit["name"]), String(hit["category"]))
	else:
		var wp := _s2w(click_px, xf)
		wp = wp.clamp(-map_half, map_half)
		var elev := int(round(terrain_ref.get_terrain_height(wp.x, wp.y) + _elev_offset)) if terrain_ref != null else 0
		set_waypoint(wp, "Bod na mape (%d m n.m.)" % elev, "pin")

func _find_entry_at_px(px: Vector2, xf: Dictionary, radius: float) -> Dictionary:
	var best_d := radius
	var best := {}
	for e in _shown:
		var sp := _w2s(e["pos"] as Vector2, xf)
		var d := sp.distance_to(px)
		if d < best_d:
			best_d = d
			best = e
	return best

func _update_hover(px: Vector2, xf: Dictionary) -> void:
	hovered_entry = _find_entry_at_px(px, xf, 22.0)
	if hovered_entry.is_empty():
		_tooltip_panel.visible = false
		return
	var ep: Vector2 = hovered_entry["pos"]
	var dist := int(round(Vector2(player_pos.x, player_pos.z).distance_to(ep)))
	var brg := _bearing_cardinal(Vector2(player_pos.x, player_pos.z), ep)
	_tooltip_lbl.text = "%s %s\n%s\n%dm %s • %d m n.m. (klikni pre navigáciu)" % [
		String(hovered_entry["icon"]),
		String(hovered_entry["name"]),
		String(hovered_entry["subtitle"]),
		dist, brg, int(hovered_entry["elev"])
	]
	_tooltip_panel.visible = true
	var t_sz := _tooltip_panel.get_combined_minimum_size()
	var tw := maxf(180.0, t_sz.x)
	var th := maxf(58.0, t_sz.y)
	var tpos := px + Vector2(14, -10)
	tpos.x = clampf(tpos.x, 8.0, maxf(8.0, _map_canvas.size.x - tw - 8.0))
	tpos.y = clampf(tpos.y, 8.0, maxf(8.0, _map_canvas.size.y - th - 8.0))
	_tooltip_panel.position = tpos

func _draw_dashed_line(ctrl: Control, a: Vector2, b: Vector2, col: Color, width: float, dash: float = 8.0, gap: float = 6.0) -> void:
	var seg := b - a
	var length := seg.length()
	if length < 1.0:
		return
	var dir := seg / length
	var pos := 0.0
	while pos < length:
		var end_p := minf(length, pos + dash)
		ctrl.draw_line(a + dir * pos, a + dir * end_p, col, width, true)
		pos += dash + gap

# World-space segment end points of trail edges, grouped by map color
func _trail_batches(trail_edges: Array) -> Dictionary:
	var nm := trails_ref.get_node_map()
	var points := {}
	for e in trail_edges:
		if not nm.has(e["a"]) or not nm.has(e["b"]):
			continue
		var a: Dictionary = nm[e["a"]]
		var b: Dictionary = nm[e["b"]]
		var col: Color = KST_MAP_COLORS.get(String(e.get("route_color", "")), Color(0.78, 0.56, 0.34))
		if not points.has(col):
			points[col] = []
		(points[col] as Array).append(Vector2(float(a["x"]), float(a["z"])))
		(points[col] as Array).append(Vector2(float(b["x"]), float(b["z"])))
	var batches := {}
	for col in points:
		batches[col] = PackedVector2Array(points[col] as Array)
	return batches

# The open map redraws 15 times a second and a real map has about 20,000 edges, so its batches are kept until the trails change
func _full_map_trail_batches(xf: Dictionary) -> Dictionary:
	if _trail_batch_rev != trails_ref.graph_rev:
		_trail_batch_rev = trails_ref.graph_rev
		_trail_world_batches = _trail_batches(trails_ref.edges)
	var out := {}
	for col in _trail_world_batches:
		out[col] = _world_to_screen_xform(xf) * (_trail_world_batches[col] as PackedVector2Array)
	return out

# Arrowheads along the trails that may be walked only in one direction
func _draw_oneway_arrows(ctrl: Control, xf: Dictionary, clip_rect: Rect2) -> void:
	for line in trails_ref.real_trails.oneway_lines():
		var pts := _world_to_screen_xform(xf) * line
		var walked := 20.0
		for i in range(pts.size() - 1):
			walked += pts[i].distance_to(pts[i + 1])
			if walked >= 34.0:
				walked = 0.0
				if clip_rect.has_point(pts[i + 1]):
					var d := (pts[i + 1] - pts[maxi(0, i - 3)]).normalized()
					var tip := pts[i + 1] + d * 5.0
					var back := pts[i + 1] - d * 4.0
					var side := Vector2(-d.y, d.x) * 4.6
					ctrl.draw_colored_polygon(PackedVector2Array([tip, back + side, back - side]), Color(0.99, 0.98, 0.94))
					ctrl.draw_polyline(PackedVector2Array([tip, back + side, back - side, tip]), Color(0.08, 0.08, 0.08, 0.9), 1.2, true)

func _draw_world_overlays(ctrl: Control, xf: Dictionary, detailed: bool) -> void:
	var clip_rect := Rect2(Vector2(-30, -30), ctrl.size + Vector2(60, 60))

	# 1. Cave underground tunnel paths (wilderness only)
	if not _is_real_tatry:
		for cave_var in TerrainMath.CAVE_DEFS:
			var cave: Dictionary = cave_var
			var pts: Array = cave["points"]
			var c_col: Color = cave["accent_color"]
			for i in range(pts.size() - 1):
				var p0: Vector3 = (pts[i] as Dictionary)["pos"]
				var p1: Vector3 = (pts[i + 1] as Dictionary)["pos"]
				var s0 := _w2s(Vector2(p0.x, p0.z), xf)
				var s1 := _w2s(Vector2(p1.x, p1.z), xf)
				if clip_rect.has_point(s0) or clip_rect.has_point(s1):
					_draw_dashed_line(ctrl, s0, s1, Color(c_col.r, c_col.g, c_col.b, 0.72), 2.2 if detailed else 1.5, 5.0, 4.0)

	var world_view := Rect2(_s2w(clip_rect.position, xf), clip_rect.size / float(xf["px_per_m"]))
	for st in _streams:
		# Small streams only close up
		if (st[1] as Rect2).intersects(world_view) and (st[2] or not detailed or view_zoom >= 1.8):
			ctrl.draw_polyline(_world_to_screen_xform(xf) * (st[0] as PackedVector2Array), STREAM_COLOR, 2.6 if st[2] else 1.3, true)

	# 2. KST Hiking Trails (casing + color line)
	if trails_ref != null:
		var batches := {}
		if detailed and view_zoom < 4.0:
			batches = _full_map_trail_batches(xf)
		else:
			var view_tl := _s2w(clip_rect.position, xf)
			batches = _trail_batches(trails_ref.get_edges_near_rect(Rect2(view_tl, _s2w(clip_rect.end, xf) - view_tl)))
			for col in batches:
				batches[col] = _world_to_screen_xform(xf) * (batches[col] as PackedVector2Array)
		for pts in batches.values():
			ctrl.draw_multiline(pts, Color(0.08, 0.08, 0.08, 0.72), 4.2 if detailed else 3.0, true)
		for col in batches:
			ctrl.draw_multiline(batches[col], col, 2.3 if detailed else 1.7, true)
		if _gorges and (not detailed or view_zoom >= 1.8):
			_draw_oneway_arrows(ctrl, xf, clip_rect)

	# Cable cars and chair lifts: a thin black line with a dot at each tower
	if _is_real_tatry:
		for lift in terrain_ref.real_map_data.get("lifts", []):
			var line := PackedVector2Array()
			for p in lift["points"]:
				line.append(_w2s(Vector2(p[0], p[1]), xf))
			if clip_rect.intersects(Rect2(line[0], Vector2.ZERO).expand(line[line.size() - 1])):
				ctrl.draw_polyline(line, Color(0.05, 0.05, 0.05, 0.9), 1.3, true)
				if line[0].distance_to(line[line.size() - 1]) > 60.0:
					for q in line:
						ctrl.draw_circle(q, 1.8, Color(0.05, 0.05, 0.05, 0.9))

	# 3. Wooden Boardwalks & Gorge Footbridges
	if ferrata_ref != null:
		for bw_var in ferrata_ref.boardwalks:
			var bw: Dictionary = bw_var
			var segs: Array = bw.get("segs", [])
			for seg_var in segs:
				var seg: Dictionary = seg_var
				var a: Vector3 = seg["a"]
				var b: Vector3 = seg["b"]
				var s0 := _w2s(Vector2(a.x, a.z), xf)
				var s1 := _w2s(Vector2(b.x, b.z), xf)
				if clip_rect.has_point(s0) or clip_rect.has_point(s1):
					ctrl.draw_line(s0, s1, Color(0.24, 0.14, 0.06, 0.90), 5.0 if detailed else 3.5, true)
					ctrl.draw_line(s0, s1, Color(0.88, 0.68, 0.38, 0.95), 2.8 if detailed else 2.0, true)

		# 4. Via Ferratas (bold orange-red dashed ladder line + cross ticks)
		for fr_var in ferrata_ref.ferratas:
			var fr: Dictionary = fr_var
			var samples: Array = fr.get("samples", [])
			var step_i := maxi(1, int(samples.size() >> 4))
			for i in range(0, samples.size() - 1, step_i):
				var p0: Vector3 = (samples[i] as Dictionary)["pos"]
				var p1: Vector3 = (samples[mini(samples.size() - 1, i + step_i)] as Dictionary)["pos"]
				var s0 := _w2s(Vector2(p0.x, p0.z), xf)
				var s1 := _w2s(Vector2(p1.x, p1.z), xf)
				if clip_rect.has_point(s0) or clip_rect.has_point(s1):
					ctrl.draw_line(s0, s1, Color(0.12, 0.06, 0.02, 0.90), 5.4 if detailed else 4.0, true)
					_draw_dashed_line(ctrl, s0, s1, Color(1.0, 0.48, 0.12, 1.0), 3.0 if detailed else 2.2, 6.0, 3.0)
			if detailed and not samples.is_empty():
				var smid: Vector3 = (samples[int(samples.size() >> 1)] as Dictionary)["pos"]
				var mp := _w2s(Vector2(smid.x, smid.z), xf)
				var grade := String(fr.get("grade", ""))
				if clip_rect.has_point(mp) and not _gorges:
					ctrl.draw_rect(Rect2(mp + Vector2(6, -10), Vector2(30, 14)), Color(0.16, 0.08, 0.02, 0.88))
					ctrl.draw_string(ThemeDB.fallback_font, mp + Vector2(9, 1), grade, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1.0, 0.72, 0.28))

	# 5. Buildings (trailhead, huts, viewpoints, bridges)
	if buildings_ref != null:
		for inst_var in buildings_ref.get_placed():
			var b: Dictionary = inst_var
			var bt := String(b.get("type", ""))
			if bt == "bridge" and b.has("end_a") and b.has("end_b"):
				var ea: Array = b["end_a"]
				var eb: Array = b["end_b"]
				var sa := _w2s(Vector2(float(ea[0]), float(ea[1])), xf)
				var sb := _w2s(Vector2(float(eb[0]), float(eb[1])), xf)
				if clip_rect.has_point(sa) or clip_rect.has_point(sb):
					ctrl.draw_line(sa, sb, Color(0.20, 0.11, 0.05, 0.92), 5.0 if detailed else 3.4, true)
					ctrl.draw_line(sa, sb, Color(0.84, 0.62, 0.34, 0.96), 2.6 if detailed else 1.8, true)
				continue
			var sp := _w2s(Vector2(float(b["x"]), float(b["z"])), xf)
			if not clip_rect.has_point(sp):
				continue
			if bt == "hut":
				ctrl.draw_rect(Rect2(sp - Vector2(4, 4), Vector2(8, 8)), Color(0.95, 0.85, 0.65))
				ctrl.draw_rect(Rect2(sp - Vector2(3, 3), Vector2(6, 6)), Color(0.55, 0.26, 0.14))
			elif bt == "trailhead":
				ctrl.draw_circle(sp, 5.5, Color(0.98, 0.86, 0.34))
				ctrl.draw_circle(sp, 3.0, Color(0.22, 0.16, 0.08))
			elif bt == "viewpoint":
				ctrl.draw_circle(sp, 4.0, Color(0.96, 0.96, 0.92))
				ctrl.draw_circle(sp, 2.2, Color(0.24, 0.60, 0.88))

	# 6. Active Navigation Waypoint Line
	var p_sp := _w2s(Vector2(player_pos.x, player_pos.z), xf)
	if waypoint_active:
		var wp_sp := _w2s(waypoint_pos, xf)
		_draw_dashed_line(ctrl, p_sp, wp_sp, Color(1.0, 0.86, 0.28, 0.88), 2.4 if detailed else 1.8, 7.0, 5.0)
		var pulse := 1.0 + 0.25 * sin(_pulse_t)
		ctrl.draw_arc(wp_sp, (10.0 if detailed else 7.0) * pulse, 0.0, TAU, 24, Color(1.0, 0.84, 0.22, 0.95), 2.2, true)
		ctrl.draw_circle(wp_sp, 4.0, Color(1.0, 0.88, 0.30))

	# 7. Landmark & Attraction Markers (with screen-space label decluttering)
	var font := ThemeDB.fallback_font
	var placed_rects: Array[Rect2] = []
	var taken := {} # squares of the screen that already have a marker
	if detailed:
		_shown.clear()
	for e in _by_importance:
		var cat := String(e["category"])
		if detailed and not _is_listed(e):
			continue
		if not detailed and (cat == "boardwalk" or (_gorges and cat == "ferrata")):
			continue
		var sp := _w2s(e["pos"] as Vector2, xf)
		if not clip_rect.has_point(sp):
			continue
		var is_target := waypoint_active and waypoint_pos.distance_squared_to(e["pos"]) < 4.0
		if _is_real_tatry and not is_target:
			var slot := Vector2i((sp / (26.0 if detailed else 16.0)).floor())
			if taken.has(slot):
				continue
			taken[slot] = true
		if detailed:
			_shown.append(e)
		var r := 6.5 if detailed else 4.2
		var mcol: Color = e["color"]
		var ring_col := Color(0.99, 0.84, 0.28) if bool(e["discovered"]) else Color(0.98, 0.98, 0.96)
		ctrl.draw_circle(sp, r + 1.5, Color(0.06, 0.07, 0.06, 0.85))
		ctrl.draw_circle(sp, r, mcol)
		ctrl.draw_arc(sp, r + 0.5, 0.0, TAU, 16, ring_col, 1.4, true)
		if detailed and (_is_real_tatry or view_zoom >= 1.35 or cat in ["peak", "water", "cave", "ferrata"]):
			var lbl := String(e["name"])
			if not _is_real_tatry and view_zoom < 1.55 and lbl.length() > 22:
				lbl = lbl.substr(0, 20) + "…"
			var tsz := font.get_string_size(lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
			var lrect := Rect2(sp.x + 9.0, sp.y - 9.0, tsz.x + 8.0, 16.0)
			var overlaps := false
			for pr in placed_rects:
				if lrect.intersects(pr):
					overlaps = true
					break
			if not overlaps:
				placed_rects.append(lrect)
				ctrl.draw_rect(lrect, Color(0.05, 0.07, 0.06, 0.78))
				ctrl.draw_string(font, sp + Vector2(13, 3), lbl, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.99, 0.96, 0.88))

	# 8. Player Marker (View Cone + Arrow)
	if hiker_at != Vector2.INF:
		var h_sp := _w2s(hiker_at, xf)
		ctrl.draw_circle(h_sp, 7.0, Color(0.10, 0.07, 0.03))
		ctrl.draw_circle(h_sp, 5.5, Color(1.0, 0.55, 0.16))
		ctrl.draw_circle(h_sp, 2.2, Color(1.0, 0.97, 0.90))
	var fwd := Vector2(-sin(player_yaw), -cos(player_yaw))
	var right := Vector2(-fwd.y, fwd.x)
	var cone_len := 22.0 if detailed else 18.0
	var cone_pts := PackedVector2Array([
		p_sp,
		p_sp + (fwd * cone_len - right * cone_len * 0.48),
		p_sp + (fwd * cone_len + right * cone_len * 0.48)
	])
	ctrl.draw_colored_polygon(cone_pts, Color(0.98, 0.92, 0.52, 0.24))
	var arr_pts := PackedVector2Array([
		p_sp + fwd * (9.5 if detailed else 7.5),
		p_sp - fwd * 5.5 + right * 5.5,
		p_sp - fwd * 2.5,
		p_sp - fwd * 5.5 - right * 5.5
	])
	ctrl.draw_colored_polygon(arr_pts, Color(1.0, 0.26, 0.20))
	ctrl.draw_polyline(PackedVector2Array([arr_pts[0], arr_pts[1], arr_pts[2], arr_pts[3], arr_pts[0]]), Color(1.0, 1.0, 1.0), 1.4, true)

func _draw_view(ctrl: Control, view: Dictionary, xf: Dictionary) -> void:
	var rect := Rect2(_s2w(Vector2.ZERO, xf), ctrl.size / float(xf["px_per_m"]))
	_sharpen(view, rect, float(xf["px_per_m"]), ctrl)
	if view["tex"] != null:
		var r: Rect2 = view["rect"]
		ctrl.draw_texture_rect(view["tex"], Rect2(_w2s(r.position, xf), r.size * float(xf["px_per_m"])), false)

func _draw_full_map() -> void:
	if _map_canvas == null or base_texture == null:
		return
	var sz := _map_canvas.size
	var xf := _full_map_xform(sz)
	var tl := _w2s(-map_half, xf)
	var br := _w2s(map_half, xf)
	_map_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.12, 0.16, 0.13))
	_map_canvas.draw_texture_rect(base_texture, Rect2(tl, br - tl), false)
	_draw_view(_map_canvas, _full_view, xf)
	_draw_world_overlays(_map_canvas, xf, true)

	# Compass Rose (top-right)
	var font := ThemeDB.fallback_font
	var cp := Vector2(sz.x - 32, 34)
	_map_canvas.draw_circle(cp, 20, Color(0.06, 0.08, 0.07, 0.78))
	_map_canvas.draw_arc(cp, 20, 0.0, TAU, 24, Color(0.88, 0.78, 0.52, 0.8), 1.5, true)
	_map_canvas.draw_colored_polygon(PackedVector2Array([cp + Vector2(0, -14), cp + Vector2(5, 2), cp + Vector2(-5, 2)]), Color(0.92, 0.24, 0.20))
	_map_canvas.draw_string(font, cp + Vector2(-4, -2), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(1.0, 0.96, 0.84))

	# Scale Bar (bottom-left)
	var bar_m := (500.0 if float(xf["px_per_m"]) > 0.12 else (1000.0 if float(xf["px_per_m"]) > 0.05 else 5000.0)) if _is_real_tatry else (100.0 if view_zoom >= 1.8 else 200.0)
	var bar_px := bar_m * float(xf["px_per_m"])
	var bp := Vector2(16, sz.y - 22)
	_map_canvas.draw_rect(Rect2(bp - Vector2(6, 18), Vector2(bar_px + 12, 26)), Color(0.05, 0.07, 0.06, 0.78))
	_map_canvas.draw_line(bp, bp + Vector2(bar_px, 0), Color(0.96, 0.92, 0.80), 2.5)
	_map_canvas.draw_line(bp + Vector2(0, -5), bp + Vector2(0, 3), Color(0.96, 0.92, 0.80), 2.0)
	_map_canvas.draw_line(bp + Vector2(bar_px, -5), bp + Vector2(bar_px, 3), Color(0.96, 0.92, 0.80), 2.0)
	_map_canvas.draw_string(font, bp + Vector2(4, -6), "%d m" % int(bar_m), HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.96, 0.92, 0.80))

func _draw_minimap() -> void:
	if _minimap_canvas == null or base_texture == null:
		return
	var sz := _minimap_canvas.size
	var px_per_m := sz.x / (minimap_half_m * 2.0)
	var xf := {"px_per_m": px_per_m, "center_px": sz * 0.5, "view_center": Vector2(player_pos.x, player_pos.z)}
	var tl := _w2s(-map_half, xf)
	var br := _w2s(map_half, xf)
	_minimap_canvas.draw_rect(Rect2(Vector2.ZERO, sz), Color(0.10, 0.14, 0.11))
	_minimap_canvas.draw_texture_rect(base_texture, Rect2(tl, br - tl), false)
	_draw_view(_minimap_canvas, _mini_view, xf)
	_draw_world_overlays(_minimap_canvas, xf, false)

	# Edge-clamped waypoint chevron if outside minimap bounds
	if waypoint_active:
		var wp_sp := _w2s(waypoint_pos, xf)
		var pad := 14.0
		var inner := Rect2(Vector2(pad, pad), sz - Vector2(pad * 2.0, pad * 2.0))
		if not inner.has_point(wp_sp):
			var d := (wp_sp - sz * 0.5).normalized()
			var max_r := sz.x * 0.5 - pad
			var t := minf(max_r / maxf(0.001, absf(d.x)), max_r / maxf(0.001, absf(d.y)))
			var ep := sz * 0.5 + d * t
			_minimap_canvas.draw_circle(ep, 6.0, Color(0.08, 0.06, 0.02, 0.85))
			_minimap_canvas.draw_circle(ep, 4.2, Color(1.0, 0.84, 0.22))

	# North label
	_minimap_canvas.draw_circle(Vector2(sz.x * 0.5, 11), 8, Color(0.05, 0.06, 0.06, 0.78))
	_minimap_canvas.draw_string(ThemeDB.fallback_font, Vector2(sz.x * 0.5 - 3.5, 15), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.98, 0.88, 0.52))
