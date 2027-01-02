class_name GameHUD
extends CanvasLayer

const HikingMapScript := preload("res://scripts/hiking_map_ui.gd")

signal mode_toggle_requested()
signal tool_selected(tool_id: String)
signal rotate_requested()
signal blaze_toggle_requested()
signal run_toggle_requested()
signal pace_toggle_requested()
signal drone_toggle_requested()
signal flight_toggle_requested()
signal day0_toggle_requested()
signal wildlife_overlay_requested()
signal slope_overlay_requested()
signal time_changed(hour: float)
signal mute_toggle_requested()
signal weather_cycle_requested()
signal quality_cycle_requested()
signal map_toggle_requested()
signal minimap_toggle_requested()
signal instruments_toggle_requested()
signal labels_toggle_requested()
signal teleport_requested(pos: Vector2, label: String)
signal map_change_requested(map_id: String, start_id: String)
signal save_requested()
signal reset_confirmed()

var top_panel: PanelContainer
var title_lbl: Label
var budget_lbl: Label
var rate_lbl: Label
var nat_box: HBoxContainer
var nature_bar: ProgressBar
var nature_lbl: Label
var wild_box: HBoxContainer
var wildlife_bar: ProgressBar
var wildlife_lbl: Label
var veg_box: HBoxContainer
var vegas_bar: ProgressBar
var vegas_lbl: Label
var visitors_lbl: Label
var sights_lbl: Label

var mode_btn: Button
var day0_btn: Button
var save_btn: Button
var reset_btn: Button
var time_lbl: Label
var time_slider: HSlider
var weather_btn: Button
var map_btn: Button
var quality_btn: Button
var mute_btn: Button
var instruments_btn: Button
var labels_btn: Button
var instruments: HikeInstruments
var place_labels: PlaceLabels
var hiking_map: HikingMapUI = null
var _dragging_time_slider := false

var fp_bar: PanelContainer
var arch_bar: PanelContainer
var compass_lbl: Label
var trail_badge_lbl: Label
var hint_lbl: Label
var pointer_lbl: Label
var run_btn: Button
var pace_btn: Button
var drone_btn: Button
var flight_btn: Button
var flying := false
var blaze_btn: Button
var fp_cta: Button
var hiker_only_mode := false
var custom_world_title := ""
var total_landmarks_count := 15
var current_view_mode := "first-person"
var pointer_locked := false
var wild_overlay_btn: Button
var slope_overlay_btn: Button
var rot_btn: Button
var build_hint_lbl: Label
var crosshair: ColorRect
var underwater_overlay: ColorRect
var stamina_panel: PanelContainer
var stamina_bar: ProgressBar
var stamina_fill: StyleBoxFlat
var stamina_lbl: Label
var toast_box: VBoxContainer

var guide_dialog: AcceptDialog
var reset_dialog: ConfirmationDialog
var tool_buttons := {}

func _ready() -> void:
	_build_ui()

func _glass_style(bg := Color(0.05, 0.08, 0.13, 0.80), border := Color(1, 1, 1, 0.16)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 12
	sb.content_margin_right = 12
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	return sb

func _btn_style(bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(8)
	sb.content_margin_left = 7
	sb.content_margin_right = 7
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	return sb

func _style_button(b: Button, eco := false, vegas := false) -> void:
	b.focus_mode = Control.FOCUS_NONE
	var normal_bg := Color(1, 1, 1, 0.08)
	var border := Color(0.2, 0.8, 0.45, 0.38) if eco else (Color(0.95, 0.3, 0.65, 0.4) if vegas else Color(1, 1, 1, 0.18))
	b.add_theme_stylebox_override("normal", _btn_style(normal_bg, border))
	b.add_theme_stylebox_override("hover", _btn_style(Color(1, 1, 1, 0.18), border))
	b.add_theme_stylebox_override("pressed", _btn_style(Color(0.15, 0.72, 0.42, 0.38), Color(0.3, 0.92, 0.55)))
	b.add_theme_font_size_override("font_size", 12)

func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	place_labels = PlaceLabels.new()
	place_labels.visible = false
	root.add_child(place_labels)

	# Underwater visual tint
	underwater_overlay = ColorRect.new()
	underwater_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	underwater_overlay.color = Color(0.06, 0.30, 0.36, 0.42)
	underwater_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	underwater_overlay.visible = false
	root.add_child(underwater_overlay)

	# Crosshair
	crosshair = ColorRect.new()
	crosshair.color = Color(1, 1, 1, 0.8)
	crosshair.custom_minimum_size = Vector2(5, 5)
	crosshair.size = Vector2(5, 5)
	crosshair.set_anchors_preset(Control.PRESET_CENTER)
	crosshair.offset_left = -2.5
	crosshair.offset_top = -2.5
	crosshair.offset_right = 2.5
	crosshair.offset_bottom = 2.5
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(crosshair)

	instruments = HikeInstruments.new()
	root.add_child(instruments)

	# Top Bar
	top_panel = PanelContainer.new()
	top_panel.set_anchors_preset(Control.PRESET_TOP_WIDE)
	top_panel.offset_left = 14
	top_panel.offset_right = -14
	top_panel.offset_top = 12
	top_panel.add_theme_stylebox_override("panel", _glass_style())
	root.add_child(top_panel)

	var top_hbox := HBoxContainer.new()
	top_hbox.add_theme_constant_override("separation", 5)
	top_panel.add_child(top_hbox)

	title_lbl = Label.new()
	title_lbl.text = "Untouched Wilderness"
	title_lbl.add_theme_font_size_override("font_size", 13)
	top_hbox.add_child(title_lbl)

	budget_lbl = Label.new()
	budget_lbl.text = "$1,200"
	budget_lbl.add_theme_font_size_override("font_size", 13)
	budget_lbl.add_theme_color_override("font_color", Color(0.99, 0.90, 0.52))
	top_hbox.add_child(budget_lbl)

	rate_lbl = Label.new()
	rate_lbl.text = "+$0/5s"
	rate_lbl.add_theme_font_size_override("font_size", 12)
	rate_lbl.add_theme_color_override("font_color", Color(0.52, 0.94, 0.68))
	top_hbox.add_child(rate_lbl)

	var nat_pair := _make_meter(top_hbox, "Nat", Color(0.18, 0.80, 0.42), 82)
	nature_bar = nat_pair[0]
	nature_lbl = nat_pair[1]
	nat_box = nat_pair[2]

	var wild_pair := _make_meter(top_hbox, "Wild", Color(0.22, 0.74, 0.96), 100)
	wildlife_bar = wild_pair[0]
	wildlife_lbl = wild_pair[1]
	wild_box = wild_pair[2]

	var veg_pair := _make_meter(top_hbox, "Veg", Color(0.92, 0.28, 0.60), 0)
	vegas_bar = veg_pair[0]
	vegas_lbl = veg_pair[1]
	veg_box = veg_pair[2]

	visitors_lbl = Label.new()
	visitors_lbl.text = "0 Visitors"
	top_hbox.add_child(visitors_lbl)

	sights_lbl = Label.new()
	sights_lbl.text = "0/6 Sights"
	top_hbox.add_child(sights_lbl)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_hbox.add_child(spacer)

	mode_btn = Button.new()
	mode_btn.text = "3D Builder (Tab)"
	mode_btn.focus_mode = Control.FOCUS_NONE
	mode_btn.add_theme_stylebox_override("normal", _btn_style(Color(0.08, 0.65, 0.72, 0.9), Color(0.3, 0.92, 0.7)))
	mode_btn.add_theme_stylebox_override("hover", _btn_style(Color(0.12, 0.78, 0.80, 0.95), Color(0.4, 0.98, 0.78)))
	mode_btn.pressed.connect(func(): mode_toggle_requested.emit())
	top_hbox.add_child(mode_btn)

	day0_btn = Button.new()
	day0_btn.text = "Day 0"
	day0_btn.toggle_mode = true
	_style_button(day0_btn)
	day0_btn.pressed.connect(func(): day0_toggle_requested.emit())
	top_hbox.add_child(day0_btn)

	time_lbl = Label.new()
	time_lbl.text = "09:12"
	top_hbox.add_child(time_lbl)

	time_slider = HSlider.new()
	time_slider.min_value = 0.0
	time_slider.max_value = 23.5
	time_slider.step = 0.5
	time_slider.value = 9.2
	time_slider.custom_minimum_size = Vector2(62, 18)
	time_slider.focus_mode = Control.FOCUS_NONE
	time_slider.drag_started.connect(func(): _dragging_time_slider = true)
	time_slider.drag_ended.connect(func(_changed: bool): _dragging_time_slider = false)
	time_slider.value_changed.connect(func(v: float): time_changed.emit(v))
	top_hbox.add_child(time_slider)

	weather_btn = Button.new()
	weather_btn.text = "Clear"
	_style_button(weather_btn)
	weather_btn.pressed.connect(func(): weather_cycle_requested.emit())
	top_hbox.add_child(weather_btn)

	map_btn = Button.new()
	map_btn.text = "Mapa (M)"
	map_btn.focus_mode = Control.FOCUS_NONE
	map_btn.add_theme_stylebox_override("normal", _btn_style(Color(0.84, 0.62, 0.16, 0.30), Color(0.95, 0.78, 0.34, 0.62)))
	map_btn.add_theme_stylebox_override("hover", _btn_style(Color(0.92, 0.70, 0.22, 0.44), Color(0.98, 0.86, 0.48)))
	map_btn.add_theme_font_size_override("font_size", 12)
	map_btn.pressed.connect(func(): map_toggle_requested.emit())
	top_hbox.add_child(map_btn)

	labels_btn = Button.new()
	labels_btn.text = "Popisy (L)"
	labels_btn.tooltip_text = "Mená vrcholov, chát, plies a ďalších miest v krajine"
	labels_btn.toggle_mode = true
	_style_button(labels_btn)
	labels_btn.pressed.connect(func(): labels_toggle_requested.emit())
	top_hbox.add_child(labels_btn)

	instruments_btn = Button.new()
	instruments_btn.text = "Prístroje (I)"
	instruments_btn.tooltip_text = "Kompas, výška, rýchlosť, sklon a prejdená trasa"
	instruments_btn.toggle_mode = true
	_style_button(instruments_btn)
	instruments_btn.pressed.connect(func(): instruments_toggle_requested.emit())
	top_hbox.add_child(instruments_btn)

	quality_btn = Button.new()
	quality_btn.text = "GFX: High (G)"
	_style_button(quality_btn)
	quality_btn.pressed.connect(func(): quality_cycle_requested.emit())
	top_hbox.add_child(quality_btn)

	mute_btn = Button.new()
	mute_btn.text = "Sound"
	_style_button(mute_btn)
	mute_btn.pressed.connect(func(): mute_toggle_requested.emit())
	top_hbox.add_child(mute_btn)

	save_btn = Button.new()
	save_btn.text = "Save"
	_style_button(save_btn)
	save_btn.pressed.connect(func(): save_requested.emit())
	top_hbox.add_child(save_btn)

	reset_btn = Button.new()
	reset_btn.text = "Reset"
	_style_button(reset_btn)
	reset_btn.pressed.connect(func():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		reset_dialog.popup_centered())
	top_hbox.add_child(reset_btn)

	var guide_btn := Button.new()
	guide_btn.text = "?"
	_style_button(guide_btn)
	guide_btn.pressed.connect(func():
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		guide_dialog.popup_centered())
	top_hbox.add_child(guide_btn)

	# Compact Stamina Bar above First-Person Bottom Bar
	stamina_panel = PanelContainer.new()
	stamina_panel.anchor_left = 0.5
	stamina_panel.anchor_right = 0.5
	stamina_panel.anchor_top = 1.0
	stamina_panel.anchor_bottom = 1.0
	stamina_panel.offset_left = -105
	stamina_panel.offset_right = 105
	stamina_panel.offset_top = -98
	stamina_panel.offset_bottom = -68
	stamina_panel.add_theme_stylebox_override("panel", _glass_style(Color(0.05, 0.08, 0.13, 0.84), Color(1, 1, 1, 0.18)))
	stamina_panel.visible = false
	stamina_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(stamina_panel)

	var stam_hb := HBoxContainer.new()
	stam_hb.add_theme_constant_override("separation", 6)
	stamina_panel.add_child(stam_hb)

	stamina_lbl = Label.new()
	stamina_lbl.text = "Stamina"
	stamina_lbl.add_theme_font_size_override("font_size", 11)
	stam_hb.add_child(stamina_lbl)

	stamina_bar = ProgressBar.new()
	stamina_bar.max_value = 100.0
	stamina_bar.value = 100.0
	stamina_bar.show_percentage = false
	stamina_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stamina_bar.custom_minimum_size = Vector2(90, 9)
	stamina_fill = StyleBoxFlat.new()
	stamina_fill.bg_color = Color(0.22, 0.84, 0.60)
	stamina_fill.set_corner_radius_all(4)
	stamina_bar.add_theme_stylebox_override("fill", stamina_fill)
	stam_hb.add_child(stamina_bar)

	# First-Person Bottom Bar
	fp_bar = PanelContainer.new()
	fp_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	fp_bar.offset_left = 14
	fp_bar.offset_right = -14
	fp_bar.offset_bottom = -12
	fp_bar.offset_top = -62
	fp_bar.add_theme_stylebox_override("panel", _glass_style())
	root.add_child(fp_bar)

	var fp_hb := HBoxContainer.new()
	fp_hb.add_theme_constant_override("separation", 10)
	fp_bar.add_child(fp_hb)

	compass_lbl = Label.new()
	compass_lbl.text = "N • 11m"
	fp_hb.add_child(compass_lbl)

	trail_badge_lbl = Label.new()
	trail_badge_lbl.text = ""
	trail_badge_lbl.visible = false
	fp_hb.add_child(trail_badge_lbl)

	hint_lbl = Label.new()
	hint_lbl.text = "Scout the valley to discover sights"
	hint_lbl.add_theme_color_override("font_color", Color(0.99, 0.90, 0.54))
	fp_hb.add_child(hint_lbl)

	pointer_lbl = Label.new()
	pointer_lbl.text = "WASD Move • Space Jump • F Drone Cam • Click Look"
	pointer_lbl.add_theme_color_override("font_color", Color(0.65, 0.72, 0.82))
	pointer_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pointer_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS # the buttons behind it must fit
	fp_hb.add_child(pointer_lbl)

	var fp_sp := Control.new()
	fp_hb.add_child(fp_sp)

	run_btn = Button.new()
	run_btn.text = "Run (R): OFF"
	run_btn.toggle_mode = true
	_style_button(run_btn)
	run_btn.pressed.connect(func(): run_toggle_requested.emit())
	fp_hb.add_child(run_btn)

	pace_btn = Button.new()
	pace_btn.text = "Rýchlo (X)"
	pace_btn.toggle_mode = true
	_style_button(pace_btn)
	pace_btn.pressed.connect(func(): pace_toggle_requested.emit())
	fp_hb.add_child(pace_btn)

	drone_btn = Button.new()
	drone_btn.text = "Drone (F): OFF"
	drone_btn.toggle_mode = true
	_style_button(drone_btn)
	drone_btn.pressed.connect(func(): drone_toggle_requested.emit())
	fp_hb.add_child(drone_btn)

	flight_btn = Button.new()
	flight_btn.text = "Dron (T)"
	flight_btn.toggle_mode = true
	_style_button(flight_btn)
	flight_btn.pressed.connect(func(): flight_toggle_requested.emit())
	fp_hb.add_child(flight_btn)

	blaze_btn = Button.new()
	blaze_btn.text = "Blaze (B): OFF"
	blaze_btn.toggle_mode = true
	_style_button(blaze_btn, true)
	blaze_btn.pressed.connect(func(): blaze_toggle_requested.emit())
	fp_hb.add_child(blaze_btn)

	fp_cta = Button.new()
	fp_cta.text = "3D Architect (Tab)"
	fp_cta.focus_mode = Control.FOCUS_NONE
	fp_cta.add_theme_stylebox_override("normal", _btn_style(Color(0.08, 0.65, 0.72, 0.9), Color(0.3, 0.92, 0.7)))
	fp_cta.pressed.connect(func(): mode_toggle_requested.emit())
	fp_hb.add_child(fp_cta)

	# Architect Bottom Bar
	arch_bar = PanelContainer.new()
	arch_bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	arch_bar.offset_left = 14
	arch_bar.offset_right = -14
	arch_bar.offset_bottom = -12
	arch_bar.offset_top = -114
	arch_bar.add_theme_stylebox_override("panel", _glass_style())
	arch_bar.visible = false
	root.add_child(arch_bar)

	var arch_vb := VBoxContainer.new()
	arch_vb.add_theme_constant_override("separation", 8)
	arch_bar.add_child(arch_vb)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 8)
	arch_vb.add_child(row1)

	_add_tool_btn(row1, "explore", "Explore (Esc)")
	_add_tool_btn(row1, "trail-dirt", "Dirt Trail ($15)", true)
	_add_tool_btn(row1, "trail-asphalt", "Asphalt Road ($40)", false, true)
	_add_tool_btn(row1, "demolish", "Demolish (X)")

	var r1_sp := Control.new()
	r1_sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row1.add_child(r1_sp)

	build_hint_lbl = Label.new()
	build_hint_lbl.text = "R / Shift+Scroll rotate"
	build_hint_lbl.add_theme_font_size_override("font_size", 11)
	build_hint_lbl.add_theme_color_override("font_color", Color(0.68, 0.78, 0.88))
	row1.add_child(build_hint_lbl)

	rot_btn = Button.new()
	rot_btn.text = "Rotate (R) 0°"
	_style_button(rot_btn)
	rot_btn.pressed.connect(func(): rotate_requested.emit())
	row1.add_child(rot_btn)

	wild_overlay_btn = Button.new()
	wild_overlay_btn.text = "Wildlife Paths"
	wild_overlay_btn.toggle_mode = true
	_style_button(wild_overlay_btn)
	wild_overlay_btn.pressed.connect(func(): wildlife_overlay_requested.emit())
	row1.add_child(wild_overlay_btn)

	slope_overlay_btn = Button.new()
	slope_overlay_btn.text = "Slope Map"
	slope_overlay_btn.toggle_mode = true
	_style_button(slope_overlay_btn)
	slope_overlay_btn.pressed.connect(func(): slope_overlay_requested.emit())
	row1.add_child(slope_overlay_btn)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 6)
	arch_vb.add_child(row2)

	var eco_lbl := Label.new()
	eco_lbl.text = "ECO:"
	eco_lbl.add_theme_color_override("font_color", Color(0.52, 0.94, 0.68))
	row2.add_child(eco_lbl)
	for id in ["trailhead", "bridge", "viewpoint", "crag", "hut"]:
		var d: Dictionary = BuildingSystem.CATALOG[id]
		_add_tool_btn(row2, id, "%s $%d" % [d["short"], d["cost"]], true)

	var veg_lbl := Label.new()
	veg_lbl.text = "VEGAS:"
	veg_lbl.add_theme_color_override("font_color", Color(0.98, 0.64, 0.82))
	row2.add_child(veg_lbl)
	for id in ["casino", "billboard", "parking", "gondola", "skywalk"]:
		var d: Dictionary = BuildingSystem.CATALOG[id]
		_add_tool_btn(row2, id, "%s $%d" % [d["short"], d["cost"]], false, true)

	# Dialogs & Map
	hiking_map = HikingMapScript.new()
	add_child(hiking_map)

	# Toast Stack (sibling after hiking_map so toasts render above full map overlay)
	toast_box = VBoxContainer.new()
	toast_box.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	toast_box.offset_left = -360
	toast_box.offset_right = -16
	toast_box.offset_top = 72
	toast_box.z_index = 20
	toast_box.add_theme_constant_override("separation", 8)
	toast_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(toast_box)

	guide_dialog = AcceptDialog.new()
	guide_dialog.title = "HikeAhead 3D — Field Guide"
	guide_dialog.dialog_text = "First-Person / Follow-Drone Explorer:\n• F toggles Follow-Drone 3rd-person camera (Scroll zooms closer/higher, Mouse/Right-Drag orbits)\n• WASD Move / Strafe, Hold Shift or press R to Run, Space Jump\n• Arrows (← → ↑ ↓) Look / Rotate camera only (never move); Q·E / PgUp·PgDn also look\n• Swim (Auto): Walk or jump into rivers/lakes to swim; C dives, Space rises\n• Climb (Auto): Walk straight into boulders or steep cliffs to climb automatically; W/S up/down, A/D traverse, Space wall-jump, C drop\n• Click scene for mouse-look (Esc releases), or Right-Drag / Arrows / Q·E / PgUp·PgDn\n• B toggles Blaze Trail while hiking • Tab flies to 3D Architect • V cycles weather\n\n3D Architect Builder:\n• Right/Middle-Drag Orbit, Scroll Zoom, WASD Pan, Arrows Orbit, X Demolish\n• R / Shift+R / Shift+Scroll rotates structures in 15° steps\n• Bridges auto-align across rivers & span bank-to-bank (R for manual)"
	add_child(guide_dialog)

	reset_dialog = ConfirmationDialog.new()
	reset_dialog.title = "Restore Untouched Wilderness?"
	reset_dialog.dialog_text = "Clear all trails, roads, and buildings and return the valley to Day 0 untouched nature with a fresh $1,200 seed grant?"
	reset_dialog.confirmed.connect(func(): reset_confirmed.emit())
	add_child(reset_dialog)

func _make_meter(parent: HBoxContainer, label_txt: String, col: Color, init_val: float) -> Array:
	var hb := HBoxContainer.new()
	hb.add_theme_constant_override("separation", 4)
	var lbl := Label.new()
	lbl.text = label_txt
	lbl.add_theme_color_override("font_color", Color(0.65, 0.72, 0.82))
	hb.add_child(lbl)

	var pb := ProgressBar.new()
	pb.max_value = 100.0
	pb.value = init_val
	pb.show_percentage = false
	pb.custom_minimum_size = Vector2(38, 9)
	var fill := StyleBoxFlat.new()
	fill.bg_color = col
	fill.set_corner_radius_all(4)
	pb.add_theme_stylebox_override("fill", fill)
	hb.add_child(pb)

	var val := Label.new()
	val.text = "%d%%" % int(init_val)
	hb.add_child(val)
	parent.add_child(hb)
	return [pb, val, hb]

func is_hiker_only_mode() -> bool:
	return hiker_only_mode

func set_hiker_only_mode(enabled: bool) -> void:
	hiker_only_mode = enabled
	var show_tycoon := not enabled
	budget_lbl.visible = show_tycoon
	rate_lbl.visible = show_tycoon
	nat_box.visible = show_tycoon
	wild_box.visible = show_tycoon
	veg_box.visible = show_tycoon
	visitors_lbl.visible = show_tycoon
	mode_btn.visible = show_tycoon
	day0_btn.visible = show_tycoon
	save_btn.visible = show_tycoon
	reset_btn.visible = show_tycoon
	blaze_btn.visible = show_tycoon
	fp_cta.visible = show_tycoon
	if enabled:
		arch_bar.visible = false
		var umber_glass := _glass_style(Color(0.06, 0.06, 0.05, 0.72), Color(0.84, 0.74, 0.54, 0.28))
		top_panel.add_theme_stylebox_override("panel", umber_glass)
		fp_bar.add_theme_stylebox_override("panel", umber_glass)
		title_lbl.text = "Tatry Wilderness — Hiker Mode"
		title_lbl.add_theme_color_override("font_color", Color(0.94, 0.88, 0.74))
		sights_lbl.add_theme_color_override("font_color", Color(0.96, 0.84, 0.48))
		guide_dialog.title = "Tatry Wilderness — Hiker Field Guide"
		guide_dialog.dialog_text = "Hiking & Exploration Controls:\n• M opens full interactive Topographic Tourist Map (zoom, pan, attractions, click-to-navigate)\n• N toggles live Corner Minimap (click minimap to open full map)\n• L shows the names of summits, huts, tarns and other places you can see • I toggles the compass, altitude, speed and slope\n• WASD Move along marked trails • Arrows (← → ↑ ↓) Look / Rotate camera only\n• Follow wooden rázcestník signposts to lakes, waterfalls, caves, wooden boardwalks & via ferratas\n• Hold Shift or press R to Run • X switches the quick pace for crossing the map • Space Jump\n• F toggles 3rd-person Follow Camera / First-Person view • Scroll zooms\n• T sends up a drone: WASD fly, Space / C up and down, Shift fast, Scroll sets the speed, Enter lands the hiker there, T returns\n• Walk into rivers/lakes to Swim (C dives, Space rises)\n• Walk into boulders, cliffs, or via ferrata rungs to Climb automatically (W/S up/down, A/D traverse, Space wall-jump)\n• Click scene for mouse-look (Esc releases) • V cycles Weather • G cycles Graphics quality"
	else:
		top_panel.add_theme_stylebox_override("panel", _glass_style())
		fp_bar.add_theme_stylebox_override("panel", _glass_style())
	update_view_mode(current_view_mode)
	_refresh_pointer_hint()

func _add_tool_btn(parent: HBoxContainer, id: String, text: String, eco := false, vegas := false) -> void:
	var b := Button.new()
	b.text = text
	_style_button(b, eco, vegas)
	b.pressed.connect(func(): tool_selected.emit(id))
	parent.add_child(b)
	tool_buttons[id] = b

func update_metrics(m: Dictionary) -> void:
	total_landmarks_count = int(m.get("total_landmarks", 15))
	if hiker_only_mode:
		title_lbl.text = custom_world_title if custom_world_title != "" else "Tatry Wilderness — Hiker Mode"
	else:
		title_lbl.text = m["park_title"]
	budget_lbl.text = "$%s" % str(m["budget"])
	rate_lbl.text = "+$%d/5s" % int(m["income_rate"])
	nature_bar.value = float(m["nature_health"])
	nature_lbl.text = "%d%%" % int(m["nature_health"])
	wildlife_bar.value = float(m["wildlife_integrity"])
	wildlife_lbl.text = "%d%%" % int(m["wildlife_integrity"])
	vegas_bar.value = float(m["vegas_index"])
	vegas_lbl.text = "%d%%" % int(m["vegas_index"])

	var v: Dictionary = m["visitors"]
	if int(v["total"]) == 0:
		visitors_lbl.text = "0 Vis"
	else:
		visitors_lbl.text = "%d Vis (%dH·%dC·%dR·%dV)" % [v["total"], v["hikers"], v["climbers"], v["runners"], v["tourists"]]
	sights_lbl.text = "%d/%d Sights" % [m["discovered_count"], m["total_landmarks"]]

func update_mode(mode: String) -> void:
	var is_fp := mode == "first-person"
	fp_bar.visible = is_fp
	arch_bar.visible = (not is_fp) and (not hiker_only_mode)
	crosshair.visible = is_fp and current_view_mode != "drone" and not flying
	if not is_fp:
		underwater_overlay.visible = false
		stamina_panel.visible = false
	mode_btn.text = "3D Builder (Tab)" if is_fp else "First-Person (Tab)"
	if hiking_map != null:
		hiking_map.set_minimap_bottom_margin(74.0 if (is_fp or hiker_only_mode) else 126.0)

func update_tool(tool_id: String) -> void:
	for k in tool_buttons.keys():
		var b: Button = tool_buttons[k]
		var active: bool = (str(k) == tool_id)
		b.modulate = Color(1.25, 1.35, 1.25) if active else Color(0.88, 0.90, 0.94)

func update_build_hint(rot_deg: int, auto_aligned: bool, reason: String) -> void:
	rot_btn.text = "Rotate (R) Auto" if auto_aligned else ("Rotate (R) %d°" % rot_deg)
	if reason != "":
		build_hint_lbl.text = reason
		build_hint_lbl.add_theme_color_override("font_color", Color(0.98, 0.44, 0.42))
	elif auto_aligned:
		build_hint_lbl.text = "Auto-aligned across banks • R override"
		build_hint_lbl.add_theme_color_override("font_color", Color(0.45, 0.92, 0.65))
	else:
		build_hint_lbl.text = "R / Shift+Scroll rotate 15°"
		build_hint_lbl.add_theme_color_override("font_color", Color(0.68, 0.78, 0.88))

func update_tick(heading: String, elev: int, nearest: Variant, tod: float, day0: bool, wild_ov: bool, slope_ov: bool, muted: bool, weather_label: String = "Clear", weather_active: String = "clear", footing: String = "Meadow", _stamina: float = 100.0, _loco_state: String = "walk", underwater: bool = false, route_name: String = "", route_color: String = "") -> void:
	compass_lbl.text = footing if instruments.visible else "%s • %dm • %s" % [heading, elev, footing]
	var foot_col := Color(0.99, 0.56, 0.34)
	if footing.begins_with("Running"):
		foot_col = Color(0.35, 0.96, 0.78)
	elif footing in ["Swimming", "Underwater"]:
		foot_col = Color(0.32, 0.90, 0.98)
	elif footing.begins_with("Via Ferrata") or footing.ends_with("rebrík") or footing.ends_with("kramle"):
		foot_col = Color(1.0, 0.62, 0.20)
	elif footing in FerrataSystem.DECK_LABELS.values():
		foot_col = Color(0.88, 0.74, 0.44)
	elif footing in ["Climbing", "Bolted Climb", "Wet Climb"]:
		foot_col = Color(0.98, 0.82, 0.36)
	elif footing == "Airborne":
		foot_col = Color(0.62, 0.88, 1.0)
	elif footing in ["Dirt Trail", "Bridge", "Road", "Animal Path", "Timber Deck"]:
		foot_col = Color(0.58, 0.88, 0.52)
	elif not (footing.begins_with("Blocked") or footing.begins_with("Steep") or footing.begins_with("Too Steep") or footing.begins_with("Fallen") or footing.begins_with("Boulder")):
		foot_col = Color(0.90, 0.87, 0.80)
	compass_lbl.add_theme_color_override("font_color", foot_col)

	if trail_badge_lbl != null:
		if route_name != "":
			trail_badge_lbl.visible = true
			trail_badge_lbl.text = "● %s" % route_name
			var rc := Color(0.92, 0.36, 0.34) if route_color == "red" else (Color(0.42, 0.72, 0.98) if route_color == "blue" else (Color(0.44, 0.88, 0.50) if route_color == "green" else Color(0.96, 0.82, 0.32)))
			trail_badge_lbl.add_theme_color_override("font_color", rc)
		else:
			trail_badge_lbl.visible = false

	underwater_overlay.visible = fp_bar.visible and underwater
	stamina_panel.visible = false
	var wp_info := {}
	if hiking_map != null:
		wp_info = hiking_map.get_active_waypoint_info(hiking_map.player_pos)
	if bool(wp_info.get("active", false)):
		hint_lbl.text = "Cieľ: %s • %dm (%s)" % [String(wp_info["label"]), int(wp_info["distance"]), String(wp_info["bearing_cardinal"])]
		hint_lbl.add_theme_color_override("font_color", Color(0.99, 0.86, 0.36))
	elif nearest != null:
		hint_lbl.text = "Nearest sight: %s (%dm)" % [nearest["name"], nearest["distance"]]
		hint_lbl.add_theme_color_override("font_color", Color(0.99, 0.90, 0.54))
	else:
		hint_lbl.text = "All %d valley landmarks discovered!" % total_landmarks_count
		hint_lbl.add_theme_color_override("font_color", Color(0.99, 0.90, 0.54))
	pointer_lbl.visible = not (route_name != "" and bool(wp_info.get("active", false)))

	var total_mins := int(round(fposmod(tod, 24.0) * 60.0)) % 1440
	var h := int(floor(float(total_mins) / 60.0))
	var mins := total_mins - h * 60
	time_lbl.text = "%02d:%02d" % [h, mins]
	if not _dragging_time_slider:
		time_slider.set_value_no_signal(tod)

	day0_btn.set_pressed_no_signal(day0)
	wild_overlay_btn.set_pressed_no_signal(wild_ov)
	slope_overlay_btn.set_pressed_no_signal(slope_ov)
	mute_btn.text = "Muted" if muted else "Sound"
	weather_btn.text = weather_label
	var w_col := Color(0.95, 0.90, 0.62) if weather_active == "clear" else (Color(0.76, 0.88, 0.96) if weather_active == "mist" else (Color(0.45, 0.78, 1.0) if weather_active == "rain" else (Color(0.72, 0.66, 0.98) if weather_active == "storm" else Color(0.92, 0.96, 1.0))))
	weather_btn.add_theme_color_override("font_color", w_col)

func update_blaze(on: bool) -> void:
	blaze_btn.text = "Blaze (B): %s" % ("ON" if on else "OFF")
	blaze_btn.set_pressed_no_signal(on)

func update_run_toggle(on: bool) -> void:
	if run_btn != null:
		run_btn.text = "Run (R): %s" % ("ON" if on else "OFF")
		run_btn.set_pressed_no_signal(on)

func update_pace(quick: bool) -> void:
	pace_btn.set_pressed_no_signal(quick)

func update_quality(label: String, fps: int = 0) -> void:
	if quality_btn != null:
		quality_btn.text = "%s · %dfps" % [label, fps] if fps > 0 else "GFX: %s (G)" % label

func is_stamina_visible() -> bool:
	return stamina_panel != null and stamina_panel.visible

func _refresh_pointer_hint() -> void:
	if flying:
		pointer_lbl.text = "T späť • Enter pristáť • WASD let • Space / C hore, dole • Shift rýchlo"
	elif hiker_only_mode:
		pointer_lbl.text = "WASD pohyb • Šípky pohľad • R beh • Space skok • M mapa"
	elif current_view_mode == "drone":
		pointer_lbl.text = "Mouse Orbit • Shift/R Run • Space Jump • Scroll" if pointer_locked else "WASD • Shift/R Run • Space Jump • Scroll Zoom"
	else:
		pointer_lbl.text = "Mouse-look • Shift/R Run • Space Jump • Esc free" if pointer_locked else "WASD • Shift/R Run • Space Jump • Click Look"

func set_world_title(title: String, guide_title: String = "") -> void:
	custom_world_title = title
	if title_lbl != null:
		title_lbl.text = title
	if guide_dialog != null and guide_title != "":
		guide_dialog.title = guide_title

func setup_map(terrain: TerrainSystem, trails: TrailSystem, ferrata, buildings: BuildingSystem, caves: CaveSystem = null) -> void:
	if terrain != null:
		total_landmarks_count = terrain.landmarks.size()
	instruments.setup(terrain)
	place_labels.setup(terrain)
	if hiking_map != null:
		hiking_map.set_world_refs(terrain, trails, ferrata, buildings, caves)
		if not hiking_map.teleport_requested.is_connected(_on_map_teleport):
			hiking_map.teleport_requested.connect(_on_map_teleport)
			hiking_map.map_change_requested.connect(func(m: String, s: String): map_change_requested.emit(m, s))

# Covers the screen while another map loads; the picture stays until the new scene draws its first frame
func show_loading(text: String) -> void:
	var cover := ColorRect.new()
	cover.color = Color(0.05, 0.08, 0.07)
	cover.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(cover)
	var lbl := Label.new()
	lbl.text = text
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 26)
	lbl.add_theme_color_override("font_color", Color(0.96, 0.89, 0.68))
	lbl.set_anchors_preset(Control.PRESET_FULL_RECT)
	cover.add_child(lbl)

func _on_map_teleport(pos: Vector2, label: String) -> void:
	teleport_requested.emit(pos, label)

func is_map_open() -> bool:
	return hiking_map != null and bool(hiking_map.is_map_open())

func set_map_open(open: bool) -> void:
	if hiking_map != null:
		hiking_map.set_map_open(open)

func toggle_full_map() -> bool:
	return bool(hiking_map.toggle_full_map()) if hiking_map != null else false

func toggle_minimap() -> bool:
	return bool(hiking_map.toggle_minimap()) if hiking_map != null else false

func set_instruments_visible(on: bool) -> void:
	instruments.visible = on
	instruments_btn.set_pressed_no_signal(on)

func set_labels_visible(on: bool) -> void:
	place_labels.visible = on
	labels_btn.set_pressed_no_signal(on)

# Every frame
func update_view(dt: float, feet: Vector3, camera: Camera3D, no_view: bool, flight: FlyingDrone, in_air: bool) -> void:
	var target: Variant = null
	if hiking_map != null and hiking_map.waypoint_active:
		target = hiking_map.waypoint_pos
	instruments.track(dt, feet, camera, target, flight if flight.active else null, in_air)
	place_labels.update(dt, camera, no_view or is_map_open())

func update_map_player(p_pos: Vector3, p_yaw: float, in_cave: bool = false) -> void:
	if hiking_map != null:
		hiking_map.update_player_state(p_pos, p_yaw, in_cave)

func update_view_mode(vm: String) -> void:
	current_view_mode = vm
	var is_drone := vm == "drone"
	if drone_btn != null:
		if hiker_only_mode:
			drone_btn.text = "Cam (F): 3rd" if is_drone else "Cam (F): 1st"
		else:
			drone_btn.text = "Drone (F): ON" if is_drone else "Drone (F): OFF"
		drone_btn.set_pressed_no_signal(is_drone)
	crosshair.visible = fp_bar.visible and not is_drone and not flying
	_refresh_pointer_hint()

func update_flight(on: bool) -> void:
	flying = on
	flight_btn.set_pressed_no_signal(on)
	drone_btn.disabled = on
	update_view_mode(current_view_mode)
	if on:
		hiking_map.hiker_at = Vector2(hiking_map.player_pos.x, hiking_map.player_pos.z)
	else:
		hiking_map.hiker_at = Vector2.INF
		instruments.forget_place()

func update_pointer_lock(locked: bool) -> void:
	pointer_locked = locked
	_refresh_pointer_hint()

func push_toast(title: String, detail: String, tone: String) -> void:
	while toast_box.get_child_count() >= 4:
		var old_toast := toast_box.get_child(0)
		toast_box.remove_child(old_toast)
		old_toast.queue_free()
	var p := PanelContainer.new()
	var border := Color(0.98, 0.80, 0.14, 0.7) if tone == "discovery" else (Color(0.95, 0.30, 0.62, 0.7) if tone == "vegas" else (Color(0.95, 0.48, 0.15, 0.75) if tone == "warning" else Color(0.18, 0.85, 0.42, 0.65)))
	p.add_theme_stylebox_override("panel", _glass_style(Color(0.06, 0.09, 0.16, 0.88), border))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var vb := VBoxContainer.new()
	var t_lbl := Label.new()
	t_lbl.text = title
	var d_lbl := Label.new()
	d_lbl.text = detail
	d_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	d_lbl.add_theme_color_override("font_color", Color(0.78, 0.84, 0.92))
	vb.add_child(t_lbl)
	vb.add_child(d_lbl)
	p.add_child(vb)
	toast_box.add_child(p)

	var tw := p.create_tween()
	tw.tween_interval(4.0)
	tw.tween_property(p, "modulate:a", 0.0, 0.35)
	tw.tween_callback(p.queue_free)
