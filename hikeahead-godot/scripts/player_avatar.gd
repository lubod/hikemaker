class_name PlayerAvatar
extends Node3D

const HIKER_GLB_PATH := "res://assets/models/hiker/hiker.glb"

# Compatibility tracker pivots (also used to verify pose targets & drive Skeleton3D)
var body_pivot: Node3D
var spine_piv: Node3D
var head_piv: Node3D
var pack_piv: Node3D
var l_arm_piv: Node3D
var r_arm_piv: Node3D
var l_elbow_piv: Node3D
var r_elbow_piv: Node3D
var l_hand_piv: Node3D
var r_hand_piv: Node3D
var l_leg_piv: Node3D
var r_leg_piv: Node3D
var l_knee_piv: Node3D
var r_knee_piv: Node3D
var l_ankle_piv: Node3D
var r_ankle_piv: Node3D

# GLB Skeleton3D rig state
var using_glb := false
var using_alpine_tex := false
var body_rig_piv: Node3D
var char_space_node: Node3D
var model_root: Node3D
var skeleton: Skeleton3D
var _char_from_skel_basis := Basis.IDENTITY
var _skel_inv_scale := 1.0
var _bones := {}
var _rest_local_rot := {}
var _rest_global_char := {}
var _rest_pos_char := {}
var _rest_dir_char := {}
var _q_tpose_L := Quaternion.IDENTITY
var _q_tpose_R := Quaternion.IDENTITY

# Segment lengths (meters in character space)
var _thigh_len := 0.39
var _shin_len := 0.48
var _upper_arm_len := 0.26
var _forearm_len := 0.23

# Dynamic wetness & cloned character materials
var wetness_level := 0.0
var _applied_wetness := -1.0
var _ferrata_smoothed_holds: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _ferrata_has_smooth := false
var _char_mats: Array[Dictionary] = []

# Secondary spring-damper physics for backpack & chalk bag
var _pack_attach: BoneAttachment3D
var _chalk_attach: BoneAttachment3D
var _chalk_piv: Node3D
var _pack_rest_pos := Vector3.ZERO
var _pack_spring_pos := Vector3.ZERO
var _pack_spring_vel := Vector3.ZERO
var _prev_feet_pos := Vector3.ZERO
var _prev_vel := Vector3.ZERO
var _has_prev_pos := false

# World & IK state
var terrain_ref: TerrainSystem = null
var nature_ref: NatureSystem = null
var slope_ik_active := false
var climb_ik_holds_valid := 0
var climb_ik_exact_hits := 0
var _pelvis_y_offset := 0.0
var _climb_holds: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _climb_hold_valid: Array[bool] = [false, false, false, false]
var _climb_hold_exact: Array[bool] = [false, false, false, false]
var _climb_prev_holds: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]
var _climb_step_limb := 0
var _climb_step_t := 0.0
var _was_climbing := false
var _last_climb_phase := 0.0
var _last_swim_phase := 0.0
var _lanyard_root: Node3D = null
var _lanyard_strap_l: MeshInstance3D = null
var _lanyard_strap_r: MeshInstance3D = null
var _lanyard_binner: MeshInstance3D = null

# Particle FX
var chalk_particles: GPUParticles3D
var water_splash_particles: GPUParticles3D
var bubble_particles: GPUParticles3D
var run_dust_particles: GPUParticles3D
var _run_dust_mat: StandardMaterial3D

# Walking and running, always the left foot first
const HEEL_BACK := 0.055 # from the ankle to the end of the heel
const FOOT_X := [0.125, 0.075, 0.04] # ankle beside the middle of the body: standing, walking, running
var gait := Gait.new() # the time of the steps, shared with the camera controller
var _planted: Array[bool] = [true, true]
var _foot_at: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO] # the ground below the ankle of a standing foot
var _foot_yaw: Array[float] = [0.0, 0.0]
var _foot_up: Array[Vector3] = [Vector3.UP, Vector3.UP]
var _foot_pitch: Array[float] = [0.0, 0.0]
var _lift_from: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO] # the ankle where the foot left the ground, seen from the body
var _lift_phase: Array[float] = [0.6, 0.6]
var _lift_bend: Array[float] = [0.0, 0.0] # of the ankle
var _ankle_y := 0.089
var _ball := 0.146
var _steps_at := Vector3.INF # where the body was in the last frame of walking or standing
var _steps_t := 0.0
var _leg_need: Array[float] = [0.0, 0.0] # how far the pelvis has to sink for this leg
var _leg_slack: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO] # what is left of the pose before a jump or a climb
var _fore_down: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY] # forearms and hands hanging straight down
var _hand_down: Array[Basis] = [Basis.IDENTITY, Basis.IDENTITY]

var _idle_t := 0.0
var _look_yaw := 0.0
var _look_pitch := 0.0

func _ready() -> void:
	_build_tracker_rig()
	_load_glb_or_fallback()
	_build_particles()
	_build_lanyard_visuals()

func _build_lanyard_visuals() -> void:
	_lanyard_root = Node3D.new()
	_lanyard_root.visible = false
	_lanyard_root.top_level = true
	add_child(_lanyard_root)

	var strap_mat := StandardMaterial3D.new()
	strap_mat.albedo_color = Color(0.95, 0.62, 0.08)
	strap_mat.roughness = 0.72
	var binner_mat := StandardMaterial3D.new()
	binner_mat.albedo_color = Color(0.76, 0.80, 0.86)
	binner_mat.metallic = 0.90
	binner_mat.roughness = 0.28

	var strap_m := BoxMesh.new()
	strap_m.size = Vector3(0.022, 0.008, 1.0)
	_lanyard_strap_l = MeshInstance3D.new()
	_lanyard_strap_l.mesh = strap_m
	_lanyard_strap_l.material_override = strap_mat
	_lanyard_strap_l.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lanyard_root.add_child(_lanyard_strap_l)

	_lanyard_strap_r = MeshInstance3D.new()
	_lanyard_strap_r.mesh = strap_m
	_lanyard_strap_r.material_override = strap_mat
	_lanyard_strap_r.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lanyard_root.add_child(_lanyard_strap_r)

	var bin_m := TorusMesh.new()
	bin_m.inner_radius = 0.024
	bin_m.outer_radius = 0.042
	bin_m.rings = 12
	bin_m.ring_segments = 8
	_lanyard_binner = MeshInstance3D.new()
	_lanyard_binner.mesh = bin_m
	_lanyard_binner.material_override = binner_mat
	_lanyard_binner.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lanyard_root.add_child(_lanyard_binner)

func _update_lanyard(active: bool, cable_world: Vector3) -> void:
	if _lanyard_root == null:
		return
	if not active or not visible or not cable_world.is_finite():
		_lanyard_root.visible = false
		return
	var harness_w := global_position + Vector3(0.0, 0.98, 0.0)
	if body_pivot != null:
		harness_w = body_pivot.global_position
	var delta := cable_world - harness_w
	var d_len := delta.length()
	if d_len < 0.04 or d_len > 3.5:
		_lanyard_root.visible = false
		return
	_lanyard_root.visible = true
	_lanyard_root.global_position = Vector3.ZERO
	_lanyard_root.global_rotation = Vector3.ZERO
	var dir := delta / d_len
	var side := dir.cross(Vector3.UP)
	if side.length_squared() < 0.001:
		side = Vector3.RIGHT
	else:
		side = side.normalized()
	for i in range(2):
		var strap := _lanyard_strap_l if i == 0 else _lanyard_strap_r
		var sgn := -1.0 if i == 0 else 1.0
		var a := harness_w + side * (sgn * 0.045)
		var b := cable_world + side * (sgn * 0.025)
		var seg := b - a
		var slen := seg.length()
		if slen < 0.01:
			continue
		var sdir := seg / slen
		var ref_up := Vector3.RIGHT if absf(sdir.y) > 0.94 else Vector3.UP
		var basis := Basis.looking_at(sdir, ref_up)
		strap.global_transform = Transform3D(basis.scaled_local(Vector3(1.0, 1.0, maxf(0.04, slen))), (a + b) * 0.5)
	_lanyard_binner.global_position = cable_world
	var bin_up := Vector3.RIGHT if absf(dir.y) > 0.94 else Vector3.UP
	_lanyard_binner.look_at(cable_world + dir, bin_up)

func setup_world(terrain: TerrainSystem, nature: NatureSystem) -> void:
	terrain_ref = terrain
	nature_ref = nature

func _make_mat(col: Color, rough: float = 0.78, metal: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	return m

func _add_part(
	parent: Node3D,
	mesh: Mesh,
	mat: Material,
	pos: Vector3,
	rot: Vector3 = Vector3.ZERO,
	scl: Vector3 = Vector3.ONE
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	mi.scale = scl
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	parent.add_child(mi)
	return mi

func _cap(rad: float, h: float, radial_segs: int = 16, rings: int = 6) -> CapsuleMesh:
	var m := CapsuleMesh.new()
	m.radius = rad
	m.height = h
	m.radial_segments = radial_segs
	m.rings = rings
	return m

func _cyl(top_r: float, bot_r: float, h: float, radial_segs: int = 16) -> CylinderMesh:
	var m := CylinderMesh.new()
	m.top_radius = top_r
	m.bottom_radius = bot_r
	m.height = h
	m.radial_segments = radial_segs
	return m

func _sph(rad: float, h: float = -1.0, radial_segs: int = 16, rings: int = 10) -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = rad
	m.height = h if h > 0.0 else rad * 2.0
	m.radial_segments = radial_segs
	m.rings = rings
	return m

func _box(sz: Vector3) -> BoxMesh:
	var m := BoxMesh.new()
	m.size = sz
	return m

func _build_tracker_rig() -> void:
	body_pivot = Node3D.new()
	body_pivot.position = Vector3(0.0, 0.94, 0.0)
	add_child(body_pivot)

	spine_piv = Node3D.new()
	spine_piv.position = Vector3(0.0, 0.04, 0.0)
	body_pivot.add_child(spine_piv)

	head_piv = Node3D.new()
	head_piv.position = Vector3(0.0, 0.54, 0.0)
	spine_piv.add_child(head_piv)

	pack_piv = Node3D.new()
	pack_piv.position = Vector3(0.0, 0.27, 0.19)

	l_arm_piv = Node3D.new()
	l_arm_piv.position = Vector3(-0.21, 0.44, 0.0)
	spine_piv.add_child(l_arm_piv)
	l_elbow_piv = Node3D.new()
	l_elbow_piv.position = Vector3(0.0, -0.26, 0.0)
	l_arm_piv.add_child(l_elbow_piv)
	l_hand_piv = Node3D.new()
	l_hand_piv.position = Vector3(0.0, -0.23, 0.0)
	l_elbow_piv.add_child(l_hand_piv)

	r_arm_piv = Node3D.new()
	r_arm_piv.position = Vector3(0.21, 0.44, 0.0)
	spine_piv.add_child(r_arm_piv)
	r_elbow_piv = Node3D.new()
	r_elbow_piv.position = Vector3(0.0, -0.26, 0.0)
	r_arm_piv.add_child(r_elbow_piv)
	r_hand_piv = Node3D.new()
	r_hand_piv.position = Vector3(0.0, -0.23, 0.0)
	r_elbow_piv.add_child(r_hand_piv)

	l_leg_piv = Node3D.new()
	l_leg_piv.position = Vector3(-0.105, -0.02, 0.0)
	body_pivot.add_child(l_leg_piv)
	l_knee_piv = Node3D.new()
	l_knee_piv.position = Vector3(0.0, -0.42, 0.0)
	l_leg_piv.add_child(l_knee_piv)
	l_ankle_piv = Node3D.new()
	l_ankle_piv.position = Vector3(0.0, -0.44, 0.0)
	l_knee_piv.add_child(l_ankle_piv)

	r_leg_piv = Node3D.new()
	r_leg_piv.position = Vector3(0.105, -0.02, 0.0)
	body_pivot.add_child(r_leg_piv)
	r_knee_piv = Node3D.new()
	r_knee_piv.position = Vector3(0.0, -0.42, 0.0)
	r_leg_piv.add_child(r_knee_piv)
	r_ankle_piv = Node3D.new()
	r_ankle_piv.position = Vector3(0.0, -0.44, 0.0)
	r_knee_piv.add_child(r_ankle_piv)

func _load_glb_or_fallback() -> void:
	if ResourceLoader.exists(HIKER_GLB_PATH):
		var scene_inst := (load(HIKER_GLB_PATH) as PackedScene).instantiate()
		var sk := _find_skeleton(scene_inst)
		if sk != null:
			_setup_glb_rig(scene_inst, sk)
			if using_glb:
				return
		scene_inst.queue_free()

	# Procedural fallback if GLB is unavailable
	spine_piv.add_child(pack_piv)
	_build_procedural_meshes()

func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for c in node.get_children():
		var found := _find_skeleton(c)
		if found != null:
			return found
	return null

func _stop_all_animations(node: Node) -> void:
	if node is AnimationPlayer:
		(node as AnimationPlayer).stop()
	for c in node.get_children():
		_stop_all_animations(c)

func _node_rel_xf(target: Node, ancestor: Node) -> Transform3D:
	var acc := Transform3D.IDENTITY
	var cur: Node = target
	while cur != null and cur != ancestor:
		if cur is Node3D:
			acc = (cur as Node3D).transform * acc
		cur = cur.get_parent()
	return acc

func _collect_local_aabb(node: Node, acc_xf: Transform3D, bounds: Array) -> void:
	var next_xf := acc_xf
	if node is Node3D:
		next_xf = acc_xf * (node as Node3D).transform
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			var aabb := mi.mesh.get_aabb()
			for c_idx in range(8):
				var p := next_xf * aabb.get_endpoint(c_idx)
				bounds[0] = (bounds[0] as Vector3).min(p)
				bounds[1] = (bounds[1] as Vector3).max(p)
	for ch in node.get_children():
		_collect_local_aabb(ch, next_xf, bounds)

func _setup_glb_rig(scene_inst: Node, sk: Skeleton3D) -> void:
	body_rig_piv = Node3D.new()
	body_rig_piv.position = Vector3(0.0, 0.94, 0.0)
	add_child(body_rig_piv)

	char_space_node = Node3D.new()
	char_space_node.position = Vector3(0.0, -0.94, 0.0)
	body_rig_piv.add_child(char_space_node)

	model_root = Node3D.new()
	char_space_node.add_child(model_root)
	model_root.add_child(scene_inst)

	skeleton = sk
	_stop_all_animations(scene_inst)
	skeleton.reset_bone_poses()

	# Mixamo bone names
	_bones = {
		"hips": skeleton.find_bone("Hips"),
		"spine": skeleton.find_bone("Spine"),
		"spine1": skeleton.find_bone("Spine1"),
		"spine2": skeleton.find_bone("Spine2"),
		"neck": skeleton.find_bone("Neck"),
		"head": skeleton.find_bone("Head"),
		"l_sh": skeleton.find_bone("LeftShoulder"),
		"l_arm": skeleton.find_bone("LeftArm"),
		"l_fore": skeleton.find_bone("LeftForeArm"),
		"l_hand": skeleton.find_bone("LeftHand"),
		"l_upleg": skeleton.find_bone("LeftUpLeg"),
		"l_leg": skeleton.find_bone("LeftLeg"),
		"l_foot": skeleton.find_bone("LeftFoot"),
		"l_toe": skeleton.find_bone("LeftToeBase"),
		"r_sh": skeleton.find_bone("RightShoulder"),
		"r_arm": skeleton.find_bone("RightArm"),
		"r_fore": skeleton.find_bone("RightForeArm"),
		"r_hand": skeleton.find_bone("RightHand"),
		"r_upleg": skeleton.find_bone("RightUpLeg"),
		"r_leg": skeleton.find_bone("RightLeg"),
		"r_foot": skeleton.find_bone("RightFoot"),
		"r_toe": skeleton.find_bone("RightToeBase")
	}

	var req_bones := ["hips", "l_arm", "r_arm", "l_fore", "r_fore", "l_hand", "r_hand", "l_upleg", "r_upleg", "l_leg", "r_leg", "l_foot", "r_foot"]
	for bk in req_bones:
		if int(_bones[bk]) < 0:
			model_root.queue_free()
			model_root = null
			skeleton = null
			body_rig_piv = null
			char_space_node = null
			return

	# Measure raw mesh bounds & foot-to-toe forward axis relative to model_root
	var bounds := [Vector3(1e9, 1e9, 1e9), Vector3(-1e9, -1e9, -1e9)]
	_collect_local_aabb(scene_inst, Transform3D.IDENTITY, bounds)
	var bmin: Vector3 = bounds[0]
	var bmax: Vector3 = bounds[1]
	var raw_h := clampf(bmax.y - bmin.y, 0.5, 4.0)
	if bmin.y > 1e8:
		bmin = Vector3(0.0, 0.0, 0.0)
		raw_h = 1.78
	var sc := 1.78 / raw_h

	var model_from_skel_raw := _node_rel_xf(skeleton, model_root)
	var foot_b := int(_bones["l_foot"])
	var toe_b := int(_bones["l_toe"])
	if foot_b >= 0 and toe_b >= 0:
		var foot_p := model_from_skel_raw * skeleton.get_bone_global_rest(foot_b).origin
		var toe_p := model_from_skel_raw * skeleton.get_bone_global_rest(toe_b).origin
		model_root.rotation = Vector3(0.0, PI, 0.0) if (toe_p.z - foot_p.z) > 0.0 else Vector3.ZERO
	else:
		model_root.rotation = Vector3(0.0, PI, 0.0)
	model_root.scale = Vector3(sc, sc, sc)
	model_root.position = Vector3(0.0, -bmin.y * sc, 0.0)

	# Compute transform from Skeleton3D local space into char_space_node local space
	var char_from_skel := _node_rel_xf(skeleton, char_space_node)
	var char_from_skel_basis := char_from_skel.basis.orthonormalized()
	_char_from_skel_basis = char_from_skel_basis
	var sp2_b := int(_bones["spine2"])
	var sp2_xf := char_from_skel * (skeleton.get_bone_global_rest(sp2_b) if sp2_b >= 0 else Transform3D.IDENTITY)
	_skel_inv_scale = 1.0 / maxf(0.001, sp2_xf.basis.get_scale().x)

	for bi in range(skeleton.get_bone_count()):
		var lr := skeleton.get_bone_rest(bi)
		var gr := skeleton.get_bone_global_rest(bi)
		_rest_local_rot[bi] = lr.basis.orthonormalized().get_rotation_quaternion()
		_rest_global_char[bi] = (char_from_skel_basis * gr.basis).orthonormalized()
		_rest_pos_char[bi] = char_from_skel * gr.origin

	# Compute exact segment lengths & rest directions from skeleton
	var l_arm_p: Vector3 = _rest_pos_char[int(_bones["l_arm"])]
	var l_fore_p: Vector3 = _rest_pos_char[int(_bones["l_fore"])]
	var l_hand_p: Vector3 = _rest_pos_char[int(_bones["l_hand"])]
	var r_arm_p: Vector3 = _rest_pos_char[int(_bones["r_arm"])]
	var r_fore_p: Vector3 = _rest_pos_char[int(_bones["r_fore"])]
	var l_upleg_p: Vector3 = _rest_pos_char[int(_bones["l_upleg"])]
	var l_leg_p: Vector3 = _rest_pos_char[int(_bones["l_leg"])]
	var l_foot_p: Vector3 = _rest_pos_char[int(_bones["l_foot"])]

	_upper_arm_len = maxf(0.18, l_arm_p.distance_to(l_fore_p))
	_forearm_len = maxf(0.16, l_fore_p.distance_to(l_hand_p))
	_thigh_len = maxf(0.25, l_upleg_p.distance_to(l_leg_p))
	_shin_len = maxf(0.28, l_leg_p.distance_to(l_foot_p))

	var l_arm_dir := (l_fore_p - l_arm_p).normalized()
	var r_arm_dir := (r_fore_p - r_arm_p).normalized()
	_rest_dir_char["l_arm"] = l_arm_dir
	_rest_dir_char["r_arm"] = r_arm_dir
	_rest_dir_char["l_leg"] = (l_leg_p - l_upleg_p).normalized()
	_rest_dir_char["r_leg"] = (_rest_pos_char[int(_bones["r_leg"])] - _rest_pos_char[int(_bones["r_upleg"])]).normalized()

	_rest_dir_char["l_shin"] = (l_foot_p - l_leg_p).normalized()
	_rest_dir_char["r_shin"] = (_rest_pos_char[int(_bones["r_foot"])] - _rest_pos_char[int(_bones["r_leg"])]).normalized()

	_q_tpose_L = Quaternion(l_arm_dir, Vector3(0.0, -1.0, 0.0))
	_q_tpose_R = Quaternion(r_arm_dir, Vector3(0.0, -1.0, 0.0))
	_ankle_y = l_foot_p.y
	if toe_b >= 0:
		_ball = l_foot_p.z - (_rest_pos_char[toe_b] as Vector3).z
	_relax_hands()

	# Clone mesh materials for dynamic wetness & crisp shadows
	_clone_character_materials(scene_inst)

	# Attach Alpine Expedition Backpack & Climbing Chalk Bag via BoneAttachment3D
	_attach_alpine_gear()
	using_glb = true

# The model stands with bent elbows and spread fingers. Here is what its forearms and hands look like hanging down,
# the thumbs forward, and the fingers are closed a little for good.
func _relax_hands() -> void:
	var names := ["Left", "Right"]
	for i in range(2):
		var side: String = names[i]
		var hand := skeleton.find_bone(side + "Hand")
		var fore := skeleton.find_bone(side + "ForeArm")
		var index := skeleton.find_bone(side + "HandIndex1")
		var pinky := skeleton.find_bone(side + "HandPinky1")
		var middle := skeleton.find_bone(side + "HandMiddle1")
		if mini(mini(index, pinky), middle) < 0:
			_fore_down[i] = Basis(_q_tpose_L if i == 0 else _q_tpose_R) * _rest_global_char[fore]
			_hand_down[i] = Basis(_q_tpose_L if i == 0 else _q_tpose_R) * _rest_global_char[hand]
			continue
		var fingers: Vector3 = (_rest_pos_char[middle] - _rest_pos_char[hand]).normalized()
		var thumb_side: Vector3 = (_rest_pos_char[index] - _rest_pos_char[pinky]).normalized()
		var along: Vector3 = (_rest_pos_char[hand] - _rest_pos_char[fore]).normalized()
		_fore_down[i] = _hanging(along, thumb_side) * _rest_global_char[fore]
		_hand_down[i] = _hanging(fingers, thumb_side) * _rest_global_char[hand]
		var palm := fingers.cross(thumb_side).normalized() * (1.0 if i == 0 else -1.0)
		var curl_axis := fingers.cross(palm).normalized()
		for finger in ["Index", "Middle", "Ring", "Pinky"]:
			var g_poses := {hand: _rest_global_char[hand]}
			var angle := 0.0
			for joint in range(1, 4):
				var bone := skeleton.find_bone("%sHand%s%d" % [side, finger, joint])
				if bone < 0:
					break
				angle += 0.30 if finger != "Index" else 0.20
				_set_bone_from_global_char(bone, Basis(curl_axis, angle) * _rest_global_char[bone], g_poses)

# Turns a limb so that `along` points down and `front` forward
func _hanging(along: Vector3, front: Vector3) -> Basis:
	var y := -along
	var z := -(front - along * front.dot(along)).normalized()
	return Basis(y.cross(z), y, z).inverse()

# The surfaces are named by role, see tools/build_hiker_model.py
func _clone_character_materials(node: Node) -> void:
	for child in node.find_children("*", "MeshInstance3D", true, false):
		var mi := child as MeshInstance3D
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for si in range(mi.mesh.get_surface_count()):
			var src := mi.mesh.surface_get_material(si) as StandardMaterial3D
			if src == null:
				continue
			var dup := src.duplicate() as StandardMaterial3D
			var rim := 0.10
			match src.resource_name:
				"Top":
					# Weathered terracotta hiking shirt, the folds are in the normal map
					dup.albedo_color = Color(0.66, 0.27, 0.14)
					rim = 0.14
					using_alpine_tex = dup.normal_texture != null
				"Pants":
					dup.albedo_color = Color(0.88, 0.82, 0.74)
				"Eyes":
					rim = 0.0
			dup.rim_enabled = rim > 0.0
			dup.rim = rim
			dup.rim_tint = 0.45
			mi.set_surface_override_material(si, dup)
			_char_mats.append({"mat": dup, "base_albedo": dup.albedo_color, "base_rough": dup.roughness})

func _attach_alpine_gear() -> void:
	var spine2_idx := int(_bones["spine2"])
	if spine2_idx >= 0:
		_pack_attach = BoneAttachment3D.new()
		_pack_attach.bone_name = skeleton.get_bone_name(spine2_idx)
		skeleton.add_child(_pack_attach)
		# Compute local offset inside Spine2 bone frame corresponding to character-space back (+Z)
		var g_spine2: Basis = _rest_global_char[spine2_idx]
		var pack_char_basis := Basis.IDENTITY
		_pack_attach.add_child(pack_piv)
		# Undo GLB bone scale inside attachment so backpack meters match world meters
		var inv_sc := _skel_inv_scale
		pack_piv.scale = Vector3(inv_sc, inv_sc, inv_sc)
		# Align pack_piv rotation so its local frame matches character space (-Z forward, +Y up)
		var rel_b := (g_spine2.inverse() * pack_char_basis).orthonormalized()
		pack_piv.basis = rel_b.scaled(Vector3(inv_sc, inv_sc, inv_sc))
		# Position behind Spine2 in character +Z and slightly centered vertically
		var char_offset := Vector3(0.0, 0.02, 0.185)
		_pack_rest_pos = g_spine2.inverse() * (char_offset * inv_sc)
		pack_piv.position = _pack_rest_pos
		_build_backpack_meshes(pack_piv)

	var hips_idx := int(_bones["hips"])
	if hips_idx >= 0:
		_chalk_attach = BoneAttachment3D.new()
		_chalk_attach.bone_name = skeleton.get_bone_name(hips_idx)
		skeleton.add_child(_chalk_attach)
		_chalk_piv = Node3D.new()
		_chalk_attach.add_child(_chalk_piv)
		var g_hips: Basis = _rest_global_char[hips_idx]
		var inv_sc := _skel_inv_scale
		_chalk_piv.basis = (g_hips.inverse()).orthonormalized().scaled(Vector3(inv_sc, inv_sc, inv_sc))
		_chalk_piv.position = g_hips.inverse() * (Vector3(0.0, -0.02, 0.0) * inv_sc)
		var strap_mat := _make_mat(Color(0.13, 0.15, 0.18), 0.85)
		var metal_mat := _make_mat(Color(0.72, 0.76, 0.80), 0.32, 0.88)
		var patch_mat := _make_mat(Color(0.15, 0.17, 0.21), 0.88)
		var stripe_mat := _make_mat(Color(0.94, 0.76, 0.22), 0.68)
		_add_part(_chalk_piv, _cyl(0.145, 0.148, 0.042), strap_mat, Vector3(0.0, 0.01, 0.0), Vector3.ZERO, Vector3(0.86, 1.0, 0.72))
		_add_part(_chalk_piv, _box(Vector3(0.050, 0.040, 0.020)), metal_mat, Vector3(0.0, 0.01, -0.108))
		_add_part(_chalk_piv, _cyl(0.048, 0.042, 0.110, 12), patch_mat, Vector3(0.135, -0.05, 0.082), Vector3(0.12, 0.0, -0.10))
		_add_part(_chalk_piv, _cyl(0.051, 0.051, 0.015, 12), stripe_mat, Vector3(0.140, 0.005, 0.075), Vector3(0.12, 0.0, -0.10))
		_add_part(_chalk_piv, _box(Vector3(0.018, 0.044, 0.014)), metal_mat, Vector3(-0.138, -0.01, 0.02), Vector3(0.0, 0.0, 0.16))

func _build_backpack_meshes(parent: Node3D) -> void:
	var pack_mat := _make_mat(Color(0.24, 0.36, 0.23), 0.84)
	var pack_lid_mat := _make_mat(Color(0.18, 0.27, 0.18), 0.86)
	var patch_mat := _make_mat(Color(0.14, 0.16, 0.20), 0.88)
	var roll_mat := _make_mat(Color(0.66, 0.51, 0.29), 0.88)
	if ResourceLoader.exists("res://assets/textures/forest_normal.png"):
		var weave_n := load("res://assets/textures/forest_normal.png") as Texture2D
		for fm in [pack_mat, pack_lid_mat, roll_mat]:
			(fm as StandardMaterial3D).normal_enabled = true
			(fm as StandardMaterial3D).normal_texture = weave_n
			(fm as StandardMaterial3D).normal_scale = 0.35
			(fm as StandardMaterial3D).uv1_scale = Vector3(6.0, 6.0, 1.0)
	var strap_mat := _make_mat(Color(0.13, 0.15, 0.18), 0.85)
	var metal_mat := _make_mat(Color(0.76, 0.80, 0.84), 0.24, 0.90)
	var bottle_mat := _make_mat(Color(0.18, 0.52, 0.64), 0.32, 0.55)
	var rope_mat := _make_mat(Color(0.90, 0.44, 0.18), 0.82)
	var cork_mat := _make_mat(Color(0.62, 0.46, 0.30), 0.90)

	_add_part(parent, _cap(0.148, 0.42), pack_mat, Vector3(0.0, 0.0, 0.0), Vector3.ZERO, Vector3(1.10, 1.0, 0.66))
	_add_part(parent, _box(Vector3(0.28, 0.095, 0.17)), patch_mat, Vector3(0.0, -0.15, 0.0))
	_add_part(parent, _cap(0.138, 0.24), pack_lid_mat, Vector3(0.0, 0.18, 0.0), Vector3(0.0, 0.0, PI * 0.5), Vector3(0.55, 1.15, 0.74))
	for sy in [-0.06, 0.07]:
		_add_part(parent, _box(Vector3(0.33, 0.020, 0.18)), strap_mat, Vector3(0.0, sy, 0.0))
	_add_part(parent, _cyl(0.062, 0.062, 0.32, 14), roll_mat, Vector3(0.0, 0.245, 0.02), Vector3(0.0, 0.0, PI * 0.5))
	var rope_torus := TorusMesh.new()
	rope_torus.inner_radius = 0.052
	rope_torus.outer_radius = 0.098
	rope_torus.rings = 16
	rope_torus.ring_segments = 10
	_add_part(parent, rope_torus, rope_mat, Vector3(0.0, 0.16, 0.098), Vector3(PI * 0.5, 0.0, 0.0), Vector3(1.22, 0.85, 0.85))
	_add_part(parent, _cyl(0.034, 0.034, 0.15, 12), bottle_mat, Vector3(0.17, -0.05, 0.0))
	_add_part(parent, _cyl(0.022, 0.022, 0.028, 10), strap_mat, Vector3(0.17, 0.035, 0.0))
	# Trekking poles with cork grips & snow baskets
	for pz in [0.03, -0.01]:
		_add_part(parent, _cyl(0.010, 0.008, 0.42, 8), metal_mat, Vector3(-0.17, 0.02, pz), Vector3(0.08, 0.0, 0.0))
		_add_part(parent, _cyl(0.015, 0.014, 0.08, 8), cork_mat, Vector3(-0.17, 0.20, pz - 0.014), Vector3(0.08, 0.0, 0.0))
		_add_part(parent, _cyl(0.028, 0.028, 0.008, 10), strap_mat, Vector3(-0.17, -0.15, pz + 0.012), Vector3(0.08, 0.0, 0.0))
	# Metallic daisy-chain carabiners
	_add_part(parent, _box(Vector3(0.018, 0.036, 0.014)), metal_mat, Vector3(0.12, 0.09, 0.105), Vector3(0.0, 0.0, 0.25))
	_add_part(parent, _box(Vector3(0.018, 0.036, 0.014)), metal_mat, Vector3(-0.12, 0.09, 0.105), Vector3(0.0, 0.0, -0.25))
	# Shoulder straps hugging torso shoulders snugly
	for sx in [-0.115, 0.115]:
		_add_part(parent, _box(Vector3(0.034, 0.018, 0.165)), strap_mat, Vector3(sx, 0.098, -0.132))
		_add_part(parent, _box(Vector3(0.032, 0.25, 0.014)), strap_mat, Vector3(sx, -0.035, -0.218), Vector3(-0.05, 0.0, 0.0))

func _build_procedural_meshes() -> void:
	var jacket_mat := _make_mat(Color(0.84, 0.33, 0.13), 0.72)
	var pants_mat := _make_mat(Color(0.21, 0.25, 0.31), 0.86)
	var boot_mat := _make_mat(Color(0.38, 0.23, 0.13), 0.84)
	var skin_mat := _make_mat(Color(0.91, 0.73, 0.59), 0.64)
	_add_part(body_pivot, _cap(0.17, 0.26), pants_mat, Vector3(0.0, 0.01, 0.0))
	_add_part(spine_piv, _cap(0.19, 0.40), jacket_mat, Vector3(0.0, 0.28, 0.0))
	_add_part(head_piv, _sph(0.12, 0.24), skin_mat, Vector3(0.0, 0.17, 0.0))
	_build_backpack_meshes(pack_piv)
	for piv in [l_arm_piv, r_arm_piv]:
		_add_part(piv, _cap(0.055, 0.26), jacket_mat, Vector3(0.0, -0.13, 0.0))
	for piv in [l_elbow_piv, r_elbow_piv]:
		_add_part(piv, _cap(0.045, 0.24), skin_mat, Vector3(0.0, -0.12, 0.0))
	for piv in [l_leg_piv, r_leg_piv]:
		_add_part(piv, _cap(0.08, 0.42), pants_mat, Vector3(0.0, -0.21, 0.0))
	for piv in [l_knee_piv, r_knee_piv]:
		_add_part(piv, _cap(0.062, 0.42), pants_mat, Vector3(0.0, -0.21, 0.0))
	for piv in [l_ankle_piv, r_ankle_piv]:
		_add_part(piv, _box(Vector3(0.12, 0.08, 0.24)), boot_mat, Vector3(0.0, -0.04, -0.04))

func _build_particles() -> void:
	# Climbing chalk dust puff
	chalk_particles = GPUParticles3D.new()
	chalk_particles.amount = 18
	chalk_particles.lifetime = 0.55
	chalk_particles.one_shot = true
	chalk_particles.explosiveness = 0.92
	chalk_particles.emitting = false
	var c_proc := ParticleProcessMaterial.new()
	c_proc.direction = Vector3(0.0, 0.5, 1.0)
	c_proc.spread = 55.0
	c_proc.initial_velocity_min = 0.4
	c_proc.initial_velocity_max = 1.2
	c_proc.gravity = Vector3(0.0, -0.9, 0.0)
	c_proc.scale_min = 0.6
	c_proc.scale_max = 1.4
	chalk_particles.process_material = c_proc
	var c_mesh := SphereMesh.new()
	c_mesh.radius = 0.032
	c_mesh.height = 0.064
	var c_mat := StandardMaterial3D.new()
	c_mat.albedo_color = Color(0.93, 0.94, 0.92, 0.68)
	c_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	c_mat.roughness = 0.95
	c_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	c_mesh.material = c_mat
	chalk_particles.draw_pass_1 = c_mesh
	add_child(chalk_particles)

	# Water splash droplets on frog stroke/kick
	water_splash_particles = GPUParticles3D.new()
	water_splash_particles.amount = 28
	water_splash_particles.lifetime = 0.65
	water_splash_particles.one_shot = true
	water_splash_particles.explosiveness = 0.88
	water_splash_particles.emitting = false
	var s_proc := ParticleProcessMaterial.new()
	s_proc.direction = Vector3(0.0, 1.0, 0.0)
	s_proc.spread = 65.0
	s_proc.initial_velocity_min = 1.1
	s_proc.initial_velocity_max = 2.6
	s_proc.gravity = Vector3(0.0, -7.8, 0.0)
	s_proc.scale_min = 0.6
	s_proc.scale_max = 1.4
	water_splash_particles.process_material = s_proc
	var s_mesh := SphereMesh.new()
	s_mesh.radius = 0.028
	s_mesh.height = 0.056
	var s_mat := StandardMaterial3D.new()
	s_mat.albedo_color = Color(0.88, 0.95, 0.99, 0.78)
	s_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	s_mat.roughness = 0.15
	s_mesh.material = s_mat
	water_splash_particles.draw_pass_1 = s_mesh
	add_child(water_splash_particles)

	# Underwater rising bubbles
	bubble_particles = GPUParticles3D.new()
	bubble_particles.amount = 24
	bubble_particles.lifetime = 1.4
	bubble_particles.emitting = false
	var b_proc := ParticleProcessMaterial.new()
	b_proc.direction = Vector3(0.0, 1.0, 0.0)
	b_proc.spread = 28.0
	b_proc.initial_velocity_min = 0.55
	b_proc.initial_velocity_max = 1.25
	b_proc.gravity = Vector3(0.0, 0.7, 0.0)
	b_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	b_proc.emission_sphere_radius = 0.25
	bubble_particles.process_material = b_proc
	var b_mesh := SphereMesh.new()
	b_mesh.radius = 0.022
	b_mesh.height = 0.044
	var b_mat := StandardMaterial3D.new()
	b_mat.albedo_color = Color(0.84, 0.96, 1.0, 0.55)
	b_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	b_mat.roughness = 0.08
	b_mesh.material = b_mat
	bubble_particles.draw_pass_1 = b_mesh
	add_child(bubble_particles)

	# Trail-running dust / snow / splash kick-up on footstrike
	run_dust_particles = GPUParticles3D.new()
	run_dust_particles.amount = 18
	run_dust_particles.lifetime = 0.42
	run_dust_particles.one_shot = true
	run_dust_particles.explosiveness = 0.90
	run_dust_particles.emitting = false
	var d_proc := ParticleProcessMaterial.new()
	d_proc.direction = Vector3(0.0, 0.65, 1.0)
	d_proc.spread = 48.0
	d_proc.initial_velocity_min = 0.6
	d_proc.initial_velocity_max = 1.6
	d_proc.gravity = Vector3(0.0, -3.2, 0.0)
	d_proc.scale_min = 0.6
	d_proc.scale_max = 1.3
	run_dust_particles.process_material = d_proc
	var d_mesh := SphereMesh.new()
	d_mesh.radius = 0.036
	d_mesh.height = 0.072
	_run_dust_mat = StandardMaterial3D.new()
	_run_dust_mat.albedo_color = Color(0.76, 0.66, 0.52, 0.56)
	_run_dust_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_run_dust_mat.roughness = 0.95
	_run_dust_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	d_mesh.material = _run_dust_mat
	run_dust_particles.draw_pass_1 = d_mesh
	add_child(run_dust_particles)

func trigger_run_dust(surface: String) -> void:
	if run_dust_particles == null or not visible:
		return
	if _run_dust_mat != null:
		if surface == "snow":
			_run_dust_mat.albedo_color = Color(0.94, 0.97, 1.0, 0.70)
		elif surface == "water":
			_run_dust_mat.albedo_color = Color(0.84, 0.94, 1.0, 0.72)
		else:
			_run_dust_mat.albedo_color = Color(0.76, 0.66, 0.52, 0.56)
	run_dust_particles.position = Vector3(0.0, 0.08, 0.14)
	run_dust_particles.restart()
	run_dust_particles.emitting = true

func _smooth01(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(0.0001, edge1 - edge0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)

func _bell(center: float, half_w: float, x: float) -> float:
	var d := absf(x - center)
	if d >= half_w:
		return 0.0
	var n := 1.0 - d / half_w
	return n * n * (3.0 - 2.0 * n)

func _lerp_joint(node: Node3D, tgt: Vector3, blend: float) -> void:
	node.rotation.x = lerpf(node.rotation.x, tgt.x, blend)
	node.rotation.y = lerpf(node.rotation.y, tgt.y, blend)
	node.rotation.z = lerpf(node.rotation.z, tgt.z, blend)

func _solve_two_bone_ik_char(root_pos: Vector3, target_pos: Vector3, pole_dir: Vector3, l1: float, l2: float, reserve: float = 0.015) -> Dictionary:
	var to_t := target_pos - root_pos
	var raw_d := to_t.length()
	if raw_d < 0.001:
		to_t = Vector3(0.0, -1.0, 0.0)
		raw_d = 0.001
	var min_d := absf(l1 - l2) + 0.025
	var max_d := (l1 + l2) - reserve
	var d := clampf(raw_d, min_d, max_d)
	var dir := to_t / raw_d
	var p_perp := pole_dir - dir * pole_dir.dot(dir)
	if p_perp.length_squared() < 0.0001:
		p_perp = dir.cross(Vector3.RIGHT)
		if p_perp.length_squared() < 0.0001:
			p_perp = dir.cross(Vector3.FORWARD)
	p_perp = p_perp.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -0.999, 0.999)
	var sin_a := sqrt(maxf(0.0, 1.0 - cos_a * cos_a))
	var joint_pos := root_pos + dir * (l1 * cos_a) + p_perp * (l1 * sin_a)
	var upper_dir := (joint_pos - root_pos).normalized()
	var end_pos := root_pos + dir * d
	var lower_dir := (end_pos - joint_pos).normalized()
	return {"upper_dir": upper_dir, "lower_dir": lower_dir, "joint_pos": joint_pos, "end_pos": end_pos}

func _set_bone_from_global_char(b_idx: int, desired_g: Basis, g_poses: Dictionary) -> void:
	if b_idx < 0:
		return
	var p_idx := skeleton.get_bone_parent(b_idx)
	# Parents that are not posed stay at rest
	var p_g: Basis = g_poses.get(p_idx, _rest_global_char.get(p_idx, Basis.IDENTITY))
	var local_b := (p_g.inverse() * desired_g).orthonormalized()
	skeleton.set_bone_pose_rotation(b_idx, local_b.get_rotation_quaternion())
	g_poses[b_idx] = desired_g

func _limb_basis_from_dir(rest_b: Basis, rest_dir_neutral: Vector3, tip_neutral: Vector3, target_dir: Vector3, pole_dir: Vector3) -> Basis:
	var t_dir := target_dir.normalized() if target_dir.length_squared() > 1e-6 else Vector3(0.0, -1.0, 0.0)
	var q_aim := Quaternion(rest_dir_neutral.normalized(), t_dir)
	var cur_tip := q_aim * tip_neutral
	var a := cur_tip - t_dir * cur_tip.dot(t_dir)
	var b := pole_dir - t_dir * pole_dir.dot(t_dir)
	var q_twist := Quaternion.IDENTITY
	if a.length_squared() > 0.0001 and b.length_squared() > 0.0001:
		var ang := a.normalized().signed_angle_to(b.normalized(), t_dir)
		q_twist = Quaternion(t_dir, ang)
	return Basis(q_twist * q_aim) * rest_b

func _limb_basis_by_hinge(rest_b: Basis, rest_dir: Vector3, dir: Vector3, hinge: Vector3) -> Basis:
	var rest_x := (Vector3.RIGHT - rest_dir * rest_dir.x).normalized()
	var x := (hinge - dir * hinge.dot(dir)).normalized()
	return Basis(x, dir, x.cross(dir)) * Basis(rest_x, rest_dir, rest_x.cross(rest_dir)).transposed() * rest_b

func _probe_rock_hold(ideal_world: Vector3, wall_n3: Vector3, feet_pos: Vector3, fallback_plane_pt: Vector3 = Vector3.ZERO) -> Dictionary:
	var hit_ok := false
	var exact_hit := false
	var out_pos := ideal_world
	var out_n := wall_n3
	if is_inside_tree() and get_world_3d() != null:
		var space := get_world_3d().direct_space_state
		if space != null:
			var up_w := Vector3.UP - wall_n3 * wall_n3.y
			up_w = Vector3.UP if up_w.length_squared() < 0.001 else up_w.normalized()
			var tang := up_w.cross(wall_n3)
			tang = Vector3(-wall_n3.z, 0.0, wall_n3.x).normalized() if tang.length_squared() < 0.001 else tang.normalized()
			var offsets := [
				Vector3.ZERO,
				tang * 0.14,
				-tang * 0.14,
				up_w * 0.14,
				-up_w * 0.14
			]
			for off_v in offsets:
				var probe_p: Vector3 = ideal_world + (off_v as Vector3)
				var ray_from := probe_p + wall_n3 * 0.55
				var ray_to := probe_p - wall_n3 * 0.88
				var q := PhysicsRayQueryParameters3D.create(ray_from, ray_to, 3)
				var hit := space.intersect_ray(q)
				if not hit.is_empty():
					var hp: Vector3 = hit["position"]
					var hn: Vector3 = hit["normal"]
					if not hp.is_finite() or not hn.is_finite():
						continue
					if hn.dot(wall_n3) > 0.15 and hn.y < 0.90:
						out_pos = hp + hn * 0.025
						out_n = hn
						hit_ok = true
						exact_hit = true
						break
	if not hit_ok:
		if fallback_plane_pt != Vector3.ZERO:
			var d_plane := (ideal_world - fallback_plane_pt).dot(wall_n3)
			out_pos = ideal_world - wall_n3 * (d_plane - 0.025)
		else:
			out_pos = ideal_world - wall_n3 * 0.12
		if terrain_ref != null:
			var th := terrain_ref.get_terrain_height(out_pos.x, out_pos.z)
			out_pos.y = maxf(out_pos.y, th + 0.04)
		hit_ok = true
	return {"pos": out_pos, "normal": out_n, "ok": hit_ok, "exact_hit": exact_hit}

func _world_to_char(wp: Vector3) -> Vector3:
	if char_space_node == null:
		return wp
	return char_space_node.to_local(wp)

func _char_to_world(cp: Vector3) -> Vector3:
	if char_space_node == null:
		return cp
	return char_space_node.to_global(cp)

func _live_bone_char_pos(b_idx: int) -> Vector3:
	if skeleton == null or b_idx < 0 or char_space_node == null:
		return Vector3.ZERO
	var w_p := skeleton.to_global(skeleton.get_bone_global_pose(b_idx).origin)
	return char_space_node.to_local(w_p)

func _update_wetness_and_spring(dt: float, feet_pos: Vector3, loco_state: String, env_wetness: float) -> void:
	var target_wet := 1.0 if loco_state == "swim" else clampf(env_wetness * 0.85, 0.0, 0.9)
	var rate := 4.5 if target_wet > wetness_level else 0.08
	wetness_level = lerpf(wetness_level, target_wet, minf(1.0, dt * rate))
	if absf(wetness_level - _applied_wetness) > 0.001:
		_applied_wetness = wetness_level
		for entry in _char_mats:
			var mat: StandardMaterial3D = entry["mat"]
			var base_c: Color = entry["base_albedo"]
			var base_r: float = float(entry["base_rough"])
			mat.albedo_color = base_c.lerp(base_c * Color(0.74, 0.76, 0.80, 1.0), wetness_level)
			mat.roughness = lerpf(base_r, 0.18, wetness_level)

	# 2nd-order spring-damper for pack & chalk bag secondary inertia
	if not _has_prev_pos:
		_prev_feet_pos = feet_pos
		_has_prev_pos = true
		return
	var safe_dt := clampf(dt, 0.005, 0.05)
	var vel := (feet_pos - _prev_feet_pos) / safe_dt
	var acc := (vel - _prev_vel) / safe_dt
	_prev_feet_pos = feet_pos
	_prev_vel = vel
	var local_acc := global_basis.inverse() * acc
	var force := Vector3(
		clampf(-local_acc.x * 0.003, -0.03, 0.03),
		clampf(-local_acc.y * 0.005, -0.04, 0.04),
		clampf(-local_acc.z * 0.003, -0.03, 0.03)
	)
	_pack_spring_vel += (force - _pack_spring_pos * 55.0 - _pack_spring_vel * 7.5) * safe_dt
	_pack_spring_pos = (_pack_spring_pos + _pack_spring_vel * safe_dt).limit_length(0.05)
	if using_glb and _pack_attach != null:
		var inv_sc := _skel_inv_scale
		var g_s2: Basis = _rest_global_char[int(_bones["spine2"])]
		pack_piv.position = _pack_rest_pos + g_s2.inverse() * (_pack_spring_pos * inv_sc)
	if _chalk_piv != null:
		_chalk_piv.rotation.x = clampf(_pack_spring_pos.z * 3.5, -0.22, 0.22)
		_chalk_piv.rotation.z = clampf(-_pack_spring_pos.x * 3.5, -0.22, 0.22)

func _apply_tracker_to_skeleton(
	loco_state: String,
	on_ground: bool,
	moving: bool,
	feet_pos: Vector3,
	climb_normal: Vector2,
	climb_phase: float,
	climb_input: Vector2,
	ik_overrides: Dictionary
) -> void:
	if not using_glb or skeleton == null:
		return

	# Sync whole-body rig transform with body_pivot
	body_rig_piv.position = body_pivot.position + Vector3(0.0, _pelvis_y_offset, 0.0)
	body_rig_piv.rotation = body_pivot.rotation

	var g_poses := {-1: _char_from_skel_basis}
	var q_spine := Quaternion.from_euler(spine_piv.rotation)
	var q_head := Quaternion.from_euler(head_piv.rotation)

	# Hips & spine chain
	var hips_idx := int(_bones["hips"])
	var g_hips: Basis = _rest_global_char[hips_idx]
	_set_bone_from_global_char(hips_idx, g_hips, g_poses)

	var spine_weights := [0.28, 0.36, 0.36]
	var spine_keys := ["spine", "spine1", "spine2"]
	var acc_spine := Quaternion.IDENTITY
	for i in range(3):
		var bi := int(_bones[spine_keys[i]])
		if bi >= 0:
			var w := float(spine_weights[i])
			var q_part := Quaternion.IDENTITY.slerp(q_spine, w)
			acc_spine = acc_spine * q_part
			_set_bone_from_global_char(bi, Basis(acc_spine) * _rest_global_char[bi], g_poses)

	var neck_idx := int(_bones["neck"])
	if neck_idx >= 0:
		var q_neck := acc_spine * Quaternion.IDENTITY.slerp(q_head, 0.35)
		_set_bone_from_global_char(neck_idx, Basis(q_neck) * _rest_global_char[neck_idx], g_poses)
	var head_idx := int(_bones["head"])
	if head_idx >= 0:
		var q_full_head := acc_spine * q_head
		_set_bone_from_global_char(head_idx, Basis(q_full_head) * _rest_global_char[head_idx], g_poses)

	# Shoulders slight shrug when reaching overhead (swim / climb)
	for side in ["l", "r"]:
		var sh_idx := int(_bones[side + "_sh"])
		if sh_idx >= 0:
			var arm_x: float = (l_arm_piv if side == "l" else r_arm_piv).rotation.x
			var shrug := clampf((arm_x - 1.2) * 0.16, 0.0, 0.24)
			var sgn := -1.0 if side == "l" else 1.0
			var q_sh := acc_spine * Quaternion.from_euler(Vector3(0.0, 0.0, sgn * shrug))
			_set_bone_from_global_char(sh_idx, Basis(q_sh) * _rest_global_char[sh_idx], g_poses)

	# Arms: use IK override if active (climbing), otherwise procedural tracker pose
	for side in ["l", "r"]:
		var is_l: bool = (side == "l")
		var arm_b := int(_bones[side + "_arm"])
		var fore_b := int(_bones[side + "_fore"])
		var hand_b := int(_bones[side + "_hand"])
		var tpose_q := _q_tpose_L if is_l else _q_tpose_R
		var g_arm_down: Basis = Basis(tpose_q) * _rest_global_char[arm_b]
		var g_fore_down: Basis = Basis(tpose_q) * _rest_global_char[fore_b]
		var g_hand_down: Basis = Basis(tpose_q) * _rest_global_char[hand_b]
		if ik_overrides.has("hanging_arms"):
			g_fore_down = _fore_down[0 if is_l else 1]
			g_hand_down = _hand_down[0 if is_l else 1]

		if ik_overrides.has(side + "_arm"):
			var ik: Dictionary = ik_overrides[side + "_arm"]
			var udir: Vector3 = ik["upper_dir"]
			var ldir: Vector3 = ik["lower_dir"]
			var pole: Vector3 = ik["pole_dir"]
			var g_arm := _limb_basis_from_dir(g_arm_down, Vector3(0.0, -1.0, 0.0), Vector3(0.0, 0.0, 1.0), udir, pole)
			var g_fore := Basis(Quaternion(udir, ldir)) * g_arm
			_set_bone_from_global_char(arm_b, g_arm, g_poses)
			_set_bone_from_global_char(fore_b, g_fore, g_poses)
			var h_piv := l_hand_piv if is_l else r_hand_piv
			var g_hand := g_fore * Basis.from_euler(h_piv.rotation)
			_set_bone_from_global_char(hand_b, g_hand, g_poses)
		else:
			var a_piv := l_arm_piv if is_l else r_arm_piv
			var e_piv := l_elbow_piv if is_l else r_elbow_piv
			var h_piv := l_hand_piv if is_l else r_hand_piv
			var q_arm := acc_spine * Quaternion.from_euler(a_piv.rotation)
			var q_fore := q_arm * Quaternion.from_euler(e_piv.rotation)
			var q_hand := q_fore * Quaternion.from_euler(h_piv.rotation)
			_set_bone_from_global_char(arm_b, Basis(q_arm) * g_arm_down, g_poses)
			_set_bone_from_global_char(fore_b, Basis(q_fore) * g_fore_down, g_poses)
			_set_bone_from_global_char(hand_b, Basis(q_hand) * g_hand_down, g_poses)

	# Legs: use IK override if active (climbing or slope Foot-IK), otherwise procedural tracker pose
	for side in ["l", "r"]:
		var is_l: bool = (side == "l")
		var up_b := int(_bones[side + "_upleg"])
		var leg_b := int(_bones[side + "_leg"])
		var foot_b := int(_bones[side + "_foot"])
		if ik_overrides.has(side + "_leg"):
			var ik: Dictionary = ik_overrides[side + "_leg"]
			var udir: Vector3 = ik["upper_dir"]
			var ldir: Vector3 = ik["lower_dir"]
			var pole: Vector3 = ik["pole_dir"]
			var rest_leg_dir: Vector3 = _rest_dir_char[side + "_leg"]
			var g_up := _limb_basis_from_dir(_rest_global_char[up_b], rest_leg_dir, Vector3(0.0, 0.0, -1.0), udir, pole)
			var g_low := Basis(Quaternion(udir, ldir)) * g_up
			if ik.has("foot"):
				# Turned by the axis of the knee, which stays steady however far the leg swings
				g_up = _limb_basis_by_hinge(_rest_global_char[up_b], _rest_dir_char[side + "_leg"], udir, ik["hinge"])
				g_low = _limb_basis_by_hinge(_rest_global_char[leg_b], _rest_dir_char[side + "_shin"], ldir, ik["hinge"])
			_set_bone_from_global_char(up_b, g_up, g_poses)
			_set_bone_from_global_char(leg_b, g_low, g_poses)
			if ik.has("foot"):
				_set_bone_from_global_char(foot_b, (ik["foot"] as Basis) * _rest_global_char[foot_b], g_poses)
				var toe := int(_bones[side + "_toe"])
				if toe >= 0:
					_set_bone_from_global_char(toe, (ik["toes"] as Basis) * _rest_global_char[toe], g_poses)
			else:
				var f_piv := l_ankle_piv if is_l else r_ankle_piv
				_set_bone_from_global_char(foot_b, g_low * Basis.from_euler(f_piv.rotation), g_poses)
		else:
			var lg_piv := l_leg_piv if is_l else r_leg_piv
			var kn_piv := l_knee_piv if is_l else r_knee_piv
			var an_piv := l_ankle_piv if is_l else r_ankle_piv
			var q_up := Quaternion.from_euler(lg_piv.rotation)
			var q_kn := q_up * Quaternion.from_euler(kn_piv.rotation)
			var q_an := q_kn * Quaternion.from_euler(an_piv.rotation)
			_set_bone_from_global_char(up_b, Basis(q_up) * _rest_global_char[up_b], g_poses)
			_set_bone_from_global_char(leg_b, Basis(q_kn) * _rest_global_char[leg_b], g_poses)
			_set_bone_from_global_char(foot_b, Basis(q_an) * _rest_global_char[foot_b], g_poses)

func _compute_climb_ik(dt: float, feet_pos: Vector3, climb_normal: Vector2, climb_phase: float, climb_input: Vector2, moving: bool, climb_normal_3d: Vector3 = Vector3.ZERO, climb_surface_pt: Vector3 = Vector3.ZERO, ferrata_data: Dictionary = {}) -> Dictionary:
	climb_ik_holds_valid = 0
	climb_ik_exact_hits = 0
	if not using_glb or skeleton == null:
		return {}

	var surf_n3 := climb_normal_3d if climb_normal_3d.length_squared() > 0.01 else Vector3(climb_normal.x, 0.0, climb_normal.y)
	surf_n3 = Vector3(0.0, 0.0, 1.0) if surf_n3.length_squared() < 0.001 else surf_n3.normalized()
	var up_wall := Vector3.UP - surf_n3 * surf_n3.y
	up_wall = Vector3.UP if up_wall.length_squared() < 0.001 else up_wall.normalized()
	var tang3 := up_wall.cross(surf_n3)
	tang3 = Vector3(-surf_n3.z, 0.0, surf_n3.x).normalized() if tang3.length_squared() < 0.001 else tang3.normalized()

	# Smooth steel-rung IK lock for interactive Via Ferrata climbing
	if bool(ferrata_data.get("active", false)):
		var targets_f: Array[Vector3] = [
			ferrata_data.get("l_hand", feet_pos + up_wall * 1.45 - tang3 * 0.18),
			ferrata_data.get("r_hand", feet_pos + up_wall * 1.45 + tang3 * 0.18),
			ferrata_data.get("l_foot", feet_pos + up_wall * 0.24 - tang3 * 0.16),
			ferrata_data.get("r_foot", feet_pos + up_wall * 0.24 + tang3 * 0.16)
		]
		var reach_t := minf(1.0, dt * 14.0)
		for i in range(4):
			if not _ferrata_has_smooth:
				_ferrata_smoothed_holds[i] = targets_f[i]
			else:
				_ferrata_smoothed_holds[i] = _ferrata_smoothed_holds[i].lerp(targets_f[i], reach_t)
			_climb_holds[i] = _ferrata_smoothed_holds[i]
			_climb_prev_holds[i] = _ferrata_smoothed_holds[i]
			_climb_hold_valid[i] = true
			_climb_hold_exact[i] = true
		_ferrata_has_smooth = true
		climb_ik_holds_valid = 4
		climb_ik_exact_hits = 4
		_was_climbing = true
		var out_f := {}
		var fl_arm_root: Vector3 = _rest_pos_char[int(_bones["l_arm"])]
		var fr_arm_root: Vector3 = _rest_pos_char[int(_bones["r_arm"])]
		var fl_leg_root: Vector3 = _rest_pos_char[int(_bones["l_upleg"])]
		var fr_leg_root: Vector3 = _rest_pos_char[int(_bones["r_upleg"])]
		var lh_c := _world_to_char(_ferrata_smoothed_holds[0])
		lh_c.z = minf(lh_c.z, -0.10)
		lh_c.y = clampf(lh_c.y, 1.05, 1.78)
		var rh_c := _world_to_char(_ferrata_smoothed_holds[1])
		rh_c.z = minf(rh_c.z, -0.10)
		rh_c.y = clampf(rh_c.y, 1.05, 1.78)
		out_f["l_arm"] = _solve_two_bone_ik_char(fl_arm_root, lh_c, Vector3(-0.35, -0.35, 0.85).normalized(), _upper_arm_len, _forearm_len)
		out_f["l_arm"]["pole_dir"] = Vector3(-0.35, -0.35, 0.85).normalized()
		out_f["r_arm"] = _solve_two_bone_ik_char(fr_arm_root, rh_c, Vector3(0.35, -0.35, 0.85).normalized(), _upper_arm_len, _forearm_len)
		out_f["r_arm"]["pole_dir"] = Vector3(0.35, -0.35, 0.85).normalized()
		out_f["l_leg"] = _solve_two_bone_ik_char(fl_leg_root, _world_to_char(_ferrata_smoothed_holds[2]), Vector3(-0.42, 0.12, -0.88).normalized(), _thigh_len, _shin_len)
		out_f["l_leg"]["pole_dir"] = Vector3(-0.42, 0.12, -0.88).normalized()
		out_f["r_leg"] = _solve_two_bone_ik_char(fr_leg_root, _world_to_char(_ferrata_smoothed_holds[3]), Vector3(0.42, 0.12, -0.88).normalized(), _thigh_len, _shin_len)
		out_f["r_leg"]["pole_dir"] = Vector3(0.42, 0.12, -0.88).normalized()
		return out_f
	_ferrata_has_smooth = false

	# Ideal 4 limb probes lying directly on the 3D rock plane
	var ideal_world := [
		feet_pos + up_wall * 1.46 - tang3 * 0.24 - surf_n3 * 0.27, # 0: LH
		feet_pos + up_wall * 1.46 + tang3 * 0.24 - surf_n3 * 0.27, # 1: RH
		feet_pos + up_wall * 0.24 - tang3 * 0.18 - surf_n3 * 0.27, # 2: LF
		feet_pos + up_wall * 0.24 + tang3 * 0.18 - surf_n3 * 0.27  # 3: RF
	]

	if not _was_climbing:
		_was_climbing = true
		_climb_step_limb = 0
		_climb_step_t = 0.0
		_last_climb_phase = climb_phase
		for i in range(4):
			var pr := _probe_rock_hold(ideal_world[i], surf_n3, feet_pos, climb_surface_pt)
			_climb_holds[i] = pr["pos"]
			_climb_prev_holds[i] = pr["pos"]
			_climb_hold_valid[i] = bool(pr["ok"])
			_climb_hold_exact[i] = bool(pr.get("exact_hit", false))

	# Advance single-limb stepping (3-points-of-contact: LH -> RF -> RH -> LF)
	var d_phase := absf(climb_phase - _last_climb_phase)
	_last_climb_phase = climb_phase
	var step_order := [0, 3, 1, 2]
	if moving or climb_input.length() > 0.05:
		_climb_step_t += maxf(d_phase * 0.65, dt * 1.8)
		if _climb_step_t >= 1.0:
			var cur_limb: int = step_order[_climb_step_limb % 4]
			_climb_step_limb = (_climb_step_limb + 1) % 4
			_climb_step_t = 0.0
			var next_limb: int = step_order[_climb_step_limb]
			_climb_prev_holds[next_limb] = _climb_holds[next_limb]
			var lead_up := clampf(climb_input.y, -1.0, 1.0) * (0.24 if next_limb >= 2 else 0.32)
			var lead_dir := up_wall * lead_up + tang3 * (climb_input.x * 0.26)
			var pr := _probe_rock_hold(ideal_world[next_limb] + lead_dir, surf_n3, feet_pos, climb_surface_pt)
			_climb_holds[next_limb] = pr["pos"]
			_climb_hold_valid[next_limb] = bool(pr["ok"])
			_climb_hold_exact[next_limb] = bool(pr.get("exact_hit", false))
			if cur_limb <= 1 and chalk_particles != null and visible:
				chalk_particles.global_position = _climb_holds[cur_limb]
				chalk_particles.restart()
				chalk_particles.emitting = true

	# Re-anchor any hold that drifted outside anatomical reach
	var roots_world := [
		_char_to_world(_rest_pos_char[int(_bones["l_arm"])]),
		_char_to_world(_rest_pos_char[int(_bones["r_arm"])]),
		_char_to_world(_rest_pos_char[int(_bones["l_upleg"])]),
		_char_to_world(_rest_pos_char[int(_bones["r_upleg"])])
	]
	var max_reaches := [_upper_arm_len + _forearm_len + 0.14, _upper_arm_len + _forearm_len + 0.14, _thigh_len + _shin_len + 0.14, _thigh_len + _shin_len + 0.14]
	for i in range(4):
		if _climb_holds[i].distance_to(roots_world[i]) > max_reaches[i]:
			var pr := _probe_rock_hold(ideal_world[i], surf_n3, feet_pos, climb_surface_pt)
			_climb_holds[i] = pr["pos"]
			_climb_prev_holds[i] = pr["pos"]
			_climb_hold_valid[i] = bool(pr["ok"])
			_climb_hold_exact[i] = bool(pr.get("exact_hit", false))
		if _climb_hold_valid[i]:
			climb_ik_holds_valid += 1
		if _climb_hold_exact[i]:
			climb_ik_exact_hits += 1

	var moving_idx: int = step_order[_climb_step_limb % 4]
	var targets_world: Array[Vector3] = []
	for i in range(4):
		if i == moving_idx and (moving or climb_input.length() > 0.05):
			var arc := sin(_climb_step_t * PI) * 0.15
			targets_world.append(_climb_prev_holds[i].lerp(_climb_holds[i], _smooth01(0.0, 1.0, _climb_step_t)) + surf_n3 * arc)
		else:
			targets_world.append(_climb_holds[i])

	var out := {}
	var l_arm_root: Vector3 = _rest_pos_char[int(_bones["l_arm"])]
	var r_arm_root: Vector3 = _rest_pos_char[int(_bones["r_arm"])]
	var l_leg_root: Vector3 = _rest_pos_char[int(_bones["l_upleg"])]
	var r_leg_root: Vector3 = _rest_pos_char[int(_bones["r_upleg"])]

	out["l_arm"] = _solve_two_bone_ik_char(l_arm_root, _world_to_char(targets_world[0]), Vector3(-0.35, -0.35, 0.85).normalized(), _upper_arm_len, _forearm_len)
	out["l_arm"]["pole_dir"] = Vector3(-0.35, -0.35, 0.85).normalized()
	out["r_arm"] = _solve_two_bone_ik_char(r_arm_root, _world_to_char(targets_world[1]), Vector3(0.35, -0.35, 0.85).normalized(), _upper_arm_len, _forearm_len)
	out["r_arm"]["pole_dir"] = Vector3(0.35, -0.35, 0.85).normalized()
	out["l_leg"] = _solve_two_bone_ik_char(l_leg_root, _world_to_char(targets_world[2]), Vector3(-0.62, 0.15, -0.76).normalized(), _thigh_len, _shin_len)
	out["l_leg"]["pole_dir"] = Vector3(-0.62, 0.15, -0.76).normalized()
	out["r_leg"] = _solve_two_bone_ik_char(r_leg_root, _world_to_char(targets_world[3]), Vector3(0.62, 0.15, -0.76).normalized(), _thigh_len, _shin_len)
	out["r_leg"]["pole_dir"] = Vector3(0.62, 0.15, -0.76).normalized()
	return out

# The ground under a foot; decks, caves and boulders are taken as level
func _ground_at(x: float, z: float, feet_y: float, level: bool) -> Vector3:
	if level or terrain_ref == null:
		return Vector3(x, feet_y, z)
	return Vector3(x, clampf(terrain_ref.get_terrain_height(x, z), feet_y - 0.45, feet_y + 0.45), z)

# The ankle of a foot on the ground: with the toes up it stands on the heel, with the heel up on the ball
func _ankle_over(at: Vector3, up: Vector3, yaw: float, pitch: float) -> Vector3:
	var on := Vector3(0.0, 0.0, HEEL_BACK if pitch >= 0.0 else -_ball)
	return at + _foot_basis(up, yaw) * (on + Basis(Vector3.RIGHT, pitch) * (Vector3(0.0, _ankle_y, 0.0) - on))

func _foot_basis(up: Vector3, yaw: float) -> Basis:
	return Basis(Quaternion(Vector3.UP, up)) * Basis(Vector3.UP, yaw)

# Legs of a standing, walking or running hiker. The foot that stands stays where it came down, the other one swings
# to the place of the next step; the pelvis sinks as far as the legs need. Sets body_pivot and returns the legs.
func _step(dt: float, feet_pos: Vector3, level: bool, lean: Vector3, immediate: bool) -> Dictionary:
	var yaw := rotation.y
	var turn := Basis(Vector3.UP, yaw)
	var on_deck := level or terrain_ref == null or absf(terrain_ref.get_terrain_height(feet_pos.x, feet_pos.z) - feet_pos.y) > 0.4
	var run := gait.run
	var v := gait.speed
	var side_x := lerpf(FOOT_X[0], lerpf(FOOT_X[1], FOOT_X[2], run), gait.weight)
	var from_before := _steps_at == Vector3.INF
	var fresh := immediate or from_before or _steps_at.distance_to(feet_pos) > 2.5
	_steps_at = feet_pos
	_steps_t = 0.0 if fresh else _steps_t + dt

	# How far in front of the body the foot comes down
	var reach := minf(lerpf(0.38, 0.36, run) * gait.stance * gait.length, 0.30 * v)
	var heel_strike := lerpf(0.34, 0.10, run) * clampf(reach / 0.30, 0.0, 1.0)
	var toe_off := lerpf(clampf(0.55 + 0.30 * v, 0.6, 1.05), 1.05, run)
	var home := true
	var ankles: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var holds: Array[float] = [0.0, 0.0] # how much the pelvis already sinks towards the place where the foot comes down
	var lands: Array[Vector3] = [Vector3.ZERO, Vector3.ZERO]
	var swings: Array[float] = [-1.0, -1.0]
	for i in range(2):
		var sgn := -1.0 if i == 0 else 1.0
		var toe_out := -sgn * 0.07
		var next := feet_pos + turn * Vector3(sgn * side_x, 0.0, -reach)
		if fresh:
			_planted[i] = true
			var below := feet_pos + turn * Vector3(sgn * side_x, 0.0, 0.0)
			_put_down(i, below, yaw + toe_out, feet_pos.y, on_deck)
		var p := fposmod(gait.phase + 0.5 * i, 1.0)
		var behind := (turn.inverse() * (_foot_at[i] - feet_pos)).z
		if gait.stepping:
			if _planted[i] and p < 0.97 and (p >= gait.stance or behind > 0.72 or (behind > 0.15 and _leg_need[i] > 0.07 + 0.1 * gait.steep)):
				_planted[i] = false
				var ankle := _ankle_over(_foot_at[i], _foot_up[i], _foot_yaw[i], _foot_pitch[i])
				_lift_from[i] = turn.inverse() * (ankle - feet_pos)
				_lift_phase[i] = minf(p, 0.96)
				_lift_bend[i] = (l_ankle_piv if i == 0 else r_ankle_piv).rotation.x
			elif not _planted[i] and p < _lift_phase[i] - 0.02:
				_planted[i] = true # it came down between two frames
				_put_down(i, next + turn * Vector3(0.0, 0.0, minf(p * gait.length, 0.5)), yaw + toe_out, feet_pos.y, on_deck)
				behind = (turn.inverse() * (_foot_at[i] - feet_pos)).z
		elif not _planted[i]:
			_planted[i] = true
			_put_down(i, feet_pos + turn * Vector3(sgn * side_x, 0.0, 0.0), yaw + toe_out, feet_pos.y, on_deck)

		if _planted[i]:
			var s := clampf(p / gait.stance, 0.0, 1.0) if gait.stepping else 0.4
			var heel_up := clampf((s - lerpf(0.52, 0.40, run)) / lerpf(0.48, 0.60, run), 0.0, 1.0)
			_foot_pitch[i] = heel_strike * (1.0 - smoothstep(0.0, 0.16, s)) - toe_off * pow(heel_up, 1.7) * clampf(behind / 0.30, 0.0, 1.0)
			ankles[i] = _ankle_over(_foot_at[i], _foot_up[i], _foot_yaw[i], _foot_pitch[i])
			home = home and absf(behind) < 0.09 and absf(angle_difference(_foot_yaw[i], yaw)) < 0.5
		else:
			home = false
			var u := clampf((p - _lift_phase[i]) / maxf(0.03, 1.0 - _lift_phase[i]), 0.0, 1.0)
			swings[i] = u
			_put_down(i, next, yaw + toe_out, feet_pos.y, on_deck)
			var a := _lift_from[i]
			var b := turn.inverse() * (_ankle_over(_foot_at[i], _foot_up[i], _foot_yaw[i], heel_strike) - feet_pos)
			# Seen from the body a foot on the ground runs back; the swing begins and ends with that speed
			var back := (1.0 - _lift_phase[i]) * maxf(gait.length * minf(1.0, v / 0.6), 0.01)
			back *= minf(1.0, 1.5 / back)
			var u2 := u * u
			var u3 := u2 * u
			var z := (2.0 * u3 - 3.0 * u2 + 1.0) * a.z + (u3 - 2.0 * u2 + u) * back * 0.7 + (3.0 * u2 - 2.0 * u3) * b.z + (u3 - u2) * back * 0.9
			var blend := smoothstep(0.0, 1.0, u)
			var lift := lerpf(0.045 + 0.02 * v, clampf(0.10 + 0.055 * v, 0.2, 0.42), run)
			var y := lerpf(a.y, b.y, blend) + lift * sin(PI * pow(u, lerpf(0.75, 0.85, run)))
			var q := feet_pos + turn * Vector3(lerpf(a.x, b.x, blend), y, z)
			q.y = maxf(q.y, _ground_at(q.x, q.z, feet_pos.y, on_deck).y + _ankle_y + 0.03 * sin(PI * u))
			ankles[i] = q
			holds[i] = smoothstep(0.05, 1.0, u)
			lands[i] = feet_pos + turn * b
	gait.feet_home = home

	# The body rises over the standing foot when walking, and sinks into it when running
	var ph := gait.phase * TAU
	var walk_a := 0.021 * pow(clampf(v / 1.4, 0.0, 1.4), 1.3) * (1.0 - run)
	var run_a := 0.034 * run
	var double := (gait.stance - 0.5) * 0.5
	var y_body := -0.006 - 0.11 * minf(gait.steep, 0.8) - walk_a * (1.0 + cos(2.0 * ph - 2.0 * TAU * double)) - 0.050 * run - run_a * cos(2.0 * ph - TAU * gait.stance)
	var sway := -lerpf(0.022, 0.012, run) * cos(ph - PI * gait.stance) * gait.weight
	body_pivot.position = Vector3(sway, 0.94 + y_body * maxf(gait.weight, 0.15), 0.0)
	body_pivot.rotation = lean

	var need := 0.0
	var hips := ["l_upleg", "r_upleg"]
	var body := _body_xform(0.0)
	var longest := _thigh_len + _shin_len - 0.004
	for i in range(2):
		var hip: Vector3 = body * (_rest_pos_char[int(_bones[hips[i]])] as Vector3)
		var to := ankles[i] if swings[i] < 0.0 else lands[i]
		var flat := Vector2(hip.x - to.x, hip.z - to.z).length()
		var this_need := maxf(0.0, hip.y - to.y - sqrt(maxf(0.04, longest * longest - flat * flat)))
		if swings[i] >= 0.0: # what the leg needed on the ground fades, what it will need comes
			this_need = maxf(this_need * holds[i], _leg_need[i] * exp(-dt * 9.0))
		_leg_need[i] = this_need
		need = maxf(need, this_need)
	# Down almost at once, a foot on the ground must stay in reach; up slowly
	var sink := -minf(need, 0.40)
	_pelvis_y_offset = lerpf(_pelvis_y_offset, sink, 1.0 if fresh else 1.0 - exp(-dt * (90.0 if sink < _pelvis_y_offset else 14.0)))

	# Into the space of the character, where the bones are posed
	body = _body_xform(_pelvis_y_offset)
	var inv := body.affine_inverse()
	var out := {"hanging_arms": true}
	for i in range(2):
		var side := "l" if i == 0 else "r"
		var hip_c: Vector3 = _rest_pos_char[int(_bones[side + "_upleg"])]
		var target := inv * ankles[i]
		if from_before and not immediate:
			_leg_slack[i] = _live_bone_char_pos(int(_bones[side + "_foot"])) - target
		target += _leg_slack[i]
		_leg_slack[i] *= exp(-dt * 14.0)
		var knee_out := -0.10 if i == 0 else 0.10
		var pole := (inv.basis * (Basis(Vector3.UP, yaw if swings[i] >= 0.0 else _foot_yaw[i]) * Vector3(knee_out, 0.0, -1.0))).normalized()
		var leg := _solve_two_bone_ik_char(hip_c, target, pole, _thigh_len, _shin_len, 0.003)
		leg["pole_dir"] = pole
		leg["hinge"] = (target - hip_c).cross(pole).normalized()
		var thigh_a := atan2(-leg["upper_dir"].z, -leg["upper_dir"].y)
		var knee_a := (leg["upper_dir"] as Vector3).angle_to(leg["lower_dir"])
		var shin_w: Vector3 = turn.inverse() * body.basis * (leg["lower_dir"] as Vector3)
		var shin_a := atan2(-shin_w.z, -shin_w.y)
		if swings[i] >= 0.0:
			var u := swings[i]
			# Behind the body the foot hangs from the shin, before it comes down the toes go up
			var bend := lerpf(_lift_bend[i], lerpf(0.02, -0.12, run), smoothstep(0.0, 0.5, u))
			var pitch := lerpf(shin_a + bend, heel_strike, smoothstep(0.55, 0.95, u))
			var tip := ankles[i] + turn * Vector3(0.0, 0.0, -_ball)
			var clear: float = ankles[i].y - _ground_at(tip.x, tip.z, feet_pos.y, on_deck).y
			pitch = maxf(pitch, _least_pitch(clear))
			_foot_pitch[i] = lerpf(_foot_pitch[i], pitch, 1.0 if fresh else 1.0 - exp(-dt * 40.0))
		var up := Vector3.UP if swings[i] >= 0.0 and swings[i] < 0.6 else _foot_up[i]
		var flat_b := inv.basis * _foot_basis(up, _foot_yaw[i])
		leg["foot"] = flat_b * Basis(Vector3.RIGHT, _foot_pitch[i])
		# The toes stay on the ground while the heel goes up
		var toes_pitch := maxf(_foot_pitch[i], minf(0.0, _foot_pitch[i] + 0.65)) if _planted[i] else _foot_pitch[i] + 0.65 * clampf(-_foot_pitch[i], 0.0, 1.0) * maxf(0.0, 1.0 - swings[i] * 4.0)
		leg["toes"] = flat_b * Basis(Vector3.RIGHT, toes_pitch)
		out[side + "_leg"] = leg
		(l_leg_piv if i == 0 else r_leg_piv).rotation = Vector3(thigh_a, 0.0, 0.0)
		(l_knee_piv if i == 0 else r_knee_piv).rotation = Vector3(-knee_a, 0.0, 0.0)
		(l_ankle_piv if i == 0 else r_ankle_piv).rotation = Vector3(_foot_pitch[i] - shin_a, 0.0, 0.0)
	slope_ik_active = using_glb and terrain_ref != null and not on_deck and _foot_up[0].y < 0.9945
	return out

# How far the toes must be up so that the tip of the shoe does not go into the ground this far below the ankle
func _least_pitch(clear: float) -> float:
	var tip := _ball + 0.06
	return atan2(_ankle_y, tip) + asin(clampf((0.012 - clear) / sqrt(_ankle_y * _ankle_y + tip * tip), -1.0, 0.8))

func _put_down(i: int, at: Vector3, yaw: float, feet_y: float, level: bool) -> void:
	_foot_at[i] = _ground_at(at.x, at.z, feet_y, level)
	_foot_yaw[i] = yaw
	_foot_up[i] = Vector3.UP if level or terrain_ref == null else terrain_ref.get_terrain_normal(at.x, at.z).lerp(Vector3.UP, 0.05).normalized()

func _body_xform(sink: float) -> Transform3D:
	var me := Transform3D(Basis(Vector3.UP, rotation.y), position)
	return me * Transform3D(Basis.from_euler(body_pivot.rotation), body_pivot.position + Vector3(0.0, sink, 0.0)) * Transform3D(Basis.IDENTITY, Vector3(0.0, -0.94, 0.0))

func update_pose(
	dt: float,
	feet_pos: Vector3,
	facing_yaw: float,
	loco_state: String,
	on_ground: bool,
	vel_y: float,
	moving: bool,
	swim_phase: float,
	climb_phase: float,
	is_underwater: bool,
	climb_normal: Vector2,
	swim_idle_t: float = 0.0,
	climb_input: Vector2 = Vector2.ZERO,
	wall_slope_rad: float = PI * 0.5,
	mantle_timer: float = 0.0,
	env_wetness: float = 0.0,
	turn_bank: float = 0.0,
	climb_normal_3d: Vector3 = Vector3(0.0, 0.0, 1.0),
	slope_grade_rad: float = 0.0,
	look_target_world: Vector3 = Vector3.INF,
	climb_surface_pt: Vector3 = Vector3.ZERO,
	ferrata_data: Dictionary = {},
	on_structure: bool = false,
	in_cave: bool = false,
	immediate: bool = false
) -> void:
	if body_pivot == null:
		return
	position = feet_pos
	if not immediate:
		_idle_t += dt
	var smooth := 1.0 if immediate else minf(1.0, dt * 13.0)
	var snap := 1.0 if immediate else minf(1.0, dt * 18.0)

	_update_wetness_and_spring(0.0 if immediate else dt, feet_pos, loco_state, env_wetness)

	if bubble_particles != null:
		bubble_particles.emitting = (loco_state == "swim" and is_underwater and visible)
		if bubble_particles.emitting:
			bubble_particles.global_position = feet_pos + Vector3(0.0, 0.35, 0.0)

	if loco_state != "walk" or not on_ground or mantle_timer > 0.0:
		_steps_at = Vector3.INF
	if loco_state != "climb":
		_was_climbing = false
		_ferrata_has_smooth = false
		climb_ik_holds_valid = 0
		climb_ik_exact_hits = 0
		_update_lanyard(false, Vector3.ZERO)

	# --- FROG-STYLE BREASTSTROKE SWIMMING ---
	if loco_state == "swim":
		slope_ik_active = false
		_pelvis_y_offset = lerpf(_pelvis_y_offset, 0.0, smooth)
		rotation.y = lerp_angle(rotation.y, facing_yaw, minf(1.0, dt * 8.5))
		rotation.x = 0.0
		if moving:
			var u := fposmod(swim_phase, TAU) / TAU
			var prev_u := fposmod(_last_swim_phase, TAU) / TAU
			_last_swim_phase = swim_phase
			if water_splash_particles != null and visible and not is_underwater:
				if (prev_u < 0.34 and u >= 0.34) or (prev_u < 0.64 and u >= 0.64):
					water_splash_particles.global_position = feet_pos + Vector3(0.0, 0.28, 0.0)
					water_splash_particles.restart()
					water_splash_particles.emitting = true

			var arm_sweep := _bell(0.36, 0.19, u)
			var arm_insweep := _bell(0.51, 0.13, u)
			var arm_shoot := _smooth01(0.46, 0.65, u) - _smooth01(0.18, 0.32, u)
			var arm_spread := clampf(arm_sweep * 1.05 - arm_insweep * 0.55, 0.0, 1.0)
			var breath_lift := _bell(0.37, 0.18, u) * (0.35 if is_underwater else 1.0)
			var frog_tuck := _bell(0.51, 0.17, u)
			var whip_splay := _bell(0.65, 0.14, u)

			var pitch_base := -1.46 if is_underwater else -1.32
			var tgt_body_x := pitch_base + breath_lift * 0.32
			var bob_y := (0.28 if is_underwater else 0.26) + breath_lift * (0.04 if is_underwater else 0.10) - whip_splay * 0.03
			body_pivot.position = body_pivot.position.lerp(Vector3(0.0, bob_y, 0.0), smooth)
			body_pivot.rotation.x = lerpf(body_pivot.rotation.x, tgt_body_x, smooth)
			body_pivot.rotation.y = lerpf(body_pivot.rotation.y, 0.0, smooth)
			body_pivot.rotation.z = lerpf(body_pivot.rotation.z, clampf(turn_bank * 1.8, -0.26, 0.26), smooth)

			_lerp_joint(spine_piv, Vector3(-breath_lift * 0.16, 0.0, 0.0), smooth)
			_lerp_joint(head_piv, Vector3((0.34 if is_underwater else 0.48) + breath_lift * 0.42, 0.0, 0.0), smooth)

			var arm_x := lerpf(2.90, 1.46, arm_sweep)
			arm_x = lerpf(arm_x, 1.18, arm_insweep * 0.65)
			if arm_shoot > 0.0:
				arm_x = lerpf(arm_x, 2.92, clampf(arm_shoot * 0.35, 0.0, 0.5))
			var arm_y := arm_sweep * 0.54 - arm_insweep * 0.24
			var arm_z := 0.07 + arm_spread * 0.92 + arm_insweep * 0.10
			var elbow_x := 0.10 + arm_sweep * 0.68 + arm_insweep * 0.92

			_lerp_joint(l_arm_piv, Vector3(arm_x, arm_y, -arm_z), snap)
			_lerp_joint(r_arm_piv, Vector3(arm_x, -arm_y, arm_z), snap)
			_lerp_joint(l_elbow_piv, Vector3(elbow_x, 0.0, 0.0), snap)
			_lerp_joint(r_elbow_piv, Vector3(elbow_x, 0.0, 0.0), snap)
			_lerp_joint(l_hand_piv, Vector3(-0.18 * arm_sweep, 0.42 * arm_sweep - 0.35 * arm_insweep, 0.0), snap)
			_lerp_joint(r_hand_piv, Vector3(-0.18 * arm_sweep, -0.42 * arm_sweep + 0.35 * arm_insweep, 0.0), snap)

			var leg_x := -0.04 + frog_tuck * 1.12 + whip_splay * 0.28
			var leg_y := frog_tuck * 0.62 + whip_splay * 0.32
			var leg_z := 0.04 + frog_tuck * 0.42 + whip_splay * 0.64
			var knee_x := -0.06 - frog_tuck * 1.76 - whip_splay * 0.22
			var ankle_x := -0.34 + frog_tuck * 0.68 + whip_splay * 0.42

			_lerp_joint(l_leg_piv, Vector3(leg_x, leg_y, -leg_z), snap)
			_lerp_joint(r_leg_piv, Vector3(leg_x, -leg_y, leg_z), snap)
			_lerp_joint(l_knee_piv, Vector3(knee_x, 0.0, 0.0), snap)
			_lerp_joint(r_knee_piv, Vector3(knee_x, 0.0, 0.0), snap)
			_lerp_joint(l_ankle_piv, Vector3(ankle_x, 0.18 * frog_tuck, -0.22 * whip_splay), snap)
			_lerp_joint(r_ankle_piv, Vector3(ankle_x, -0.18 * frog_tuck, 0.22 * whip_splay), snap)
		else:
			var tu := fposmod(swim_idle_t * 0.42, 1.0)
			var scull := sin(tu * TAU)
			var kick := 0.5 + 0.5 * sin(tu * TAU)
			body_pivot.position = body_pivot.position.lerp(Vector3(0.0, 0.23 + sin(swim_idle_t * 2.2) * 0.035, 0.0), minf(1.0, dt * 6.0))
			body_pivot.rotation.x = lerpf(body_pivot.rotation.x, -0.22, minf(1.0, dt * 6.0))
			body_pivot.rotation.y = lerpf(body_pivot.rotation.y, 0.0, smooth)
			body_pivot.rotation.z = lerpf(body_pivot.rotation.z, sin(swim_idle_t * 1.3) * 0.03, smooth)
			_lerp_joint(spine_piv, Vector3(-0.04, 0.0, 0.0), smooth)
			_lerp_joint(head_piv, Vector3(0.24, sin(swim_idle_t * 0.7) * 0.08, 0.0), smooth)

			_lerp_joint(l_arm_piv, Vector3(0.92 + scull * 0.14, 0.34 + scull * 0.28, -0.58 - scull * 0.24), smooth)
			_lerp_joint(r_arm_piv, Vector3(0.92 + scull * 0.14, -0.34 - scull * 0.28, 0.58 + scull * 0.24), smooth)
			_lerp_joint(l_elbow_piv, Vector3(0.95 - scull * 0.22, 0.0, 0.0), smooth)
			_lerp_joint(r_elbow_piv, Vector3(0.95 - scull * 0.22, 0.0, 0.0), smooth)
			_lerp_joint(l_hand_piv, Vector3(0.0, scull * 0.25, 0.0), smooth)
			_lerp_joint(r_hand_piv, Vector3(0.0, -scull * 0.25, 0.0), smooth)

			_lerp_joint(l_leg_piv, Vector3(0.45 + kick * 0.42, 0.38 + kick * 0.18, -0.24 - kick * 0.22), smooth)
			_lerp_joint(r_leg_piv, Vector3(0.45 + kick * 0.42, -0.38 - kick * 0.18, 0.24 + kick * 0.22), smooth)
			_lerp_joint(l_knee_piv, Vector3(-0.78 - kick * 0.62, 0.0, 0.0), smooth)
			_lerp_joint(r_knee_piv, Vector3(-0.78 - kick * 0.62, 0.0, 0.0), smooth)
			_lerp_joint(l_ankle_piv, Vector3(-0.15 + kick * 0.28, 0.0, 0.0), smooth)
			_lerp_joint(r_ankle_piv, Vector3(-0.15 + kick * 0.28, 0.0, 0.0), smooth)

		_apply_tracker_to_skeleton(loco_state, false, moving, feet_pos, climb_normal, climb_phase, climb_input, {})
		return

	# --- REALISTIC ROCK / CLIFF CLIMBING (3-POINTS-OF-CONTACT IK) ---
	if loco_state == "climb":
		slope_ik_active = false
		_pelvis_y_offset = lerpf(_pelvis_y_offset, 0.0, smooth)
		var wall_yaw := atan2(climb_normal.x, climb_normal.y)
		rotation.y = lerp_angle(rotation.y, wall_yaw, minf(1.0, dt * 14.0))
		rotation.x = 0.0

		var active_climb := climb_input.length() > 0.05
		var surf_n3 := climb_normal_3d if climb_normal_3d.length_squared() > 0.01 else Vector3(climb_normal.x, 0.0, climb_normal.y)
		surf_n3 = Vector3(0.0, 0.0, 1.0) if surf_n3.length_squared() < 0.001 else surf_n3.normalized()
		var exact_lean := -clampf(asin(clampf(surf_n3.y, -0.18, 0.80)), -0.15, 0.82)
		var slope_lean := exact_lean if climb_normal_3d.length_squared() > 0.01 else -clampf((PI * 0.5 - wall_slope_rad) * 0.55, 0.0, 0.48)
		var cu := fposmod(climb_phase, TAU) / TAU
		var l_reach := 0.5 + 0.5 * sin(cu * TAU)
		var r_reach := 1.0 - l_reach
		var trav := clampf(climb_input.x, -1.0, 1.0)
		var down_climb := climb_input.y < -0.15 and absf(trav) < 0.45

		var slope_z_comp := -sin(clampf(-slope_lean, 0.0, 0.85)) * 0.14
		if active_climb:
			var sway_x := sin(cu * TAU) * 0.04 + trav * 0.03
			var pull_bob := absf(cos(cu * TAU)) * 0.035
			body_pivot.position = body_pivot.position.lerp(Vector3(sway_x, 0.92 + pull_bob, slope_z_comp), smooth)
			body_pivot.rotation.x = lerpf(body_pivot.rotation.x, slope_lean - 0.04, smooth)
			body_pivot.rotation.y = lerpf(body_pivot.rotation.y, (r_reach - l_reach) * 0.12, smooth)
			body_pivot.rotation.z = lerpf(body_pivot.rotation.z, (l_reach - r_reach) * 0.05 - trav * 0.05, smooth)
			_lerp_joint(spine_piv, Vector3(-0.05, (l_reach - r_reach) * 0.14, (r_reach - l_reach) * 0.04), smooth)
			var look_x := -0.32 if down_climb else (0.45 + clampf(-slope_lean * 0.30, 0.0, 0.18))
			_lerp_joint(head_piv, Vector3(look_x, trav * 0.38 + (l_reach - r_reach) * 0.12, 0.0), smooth)
		else:
			body_pivot.position = body_pivot.position.lerp(Vector3(0.0, 0.92 + sin(_idle_t * 2.0) * 0.010, slope_z_comp), smooth)
			body_pivot.rotation.x = lerpf(body_pivot.rotation.x, slope_lean - 0.04, smooth)
			body_pivot.rotation.y = lerpf(body_pivot.rotation.y, 0.0, smooth)
			body_pivot.rotation.z = lerpf(body_pivot.rotation.z, 0.0, smooth)
			_lerp_joint(spine_piv, Vector3(-0.04, 0.0, 0.0), smooth)
			_lerp_joint(head_piv, Vector3(0.36, sin(_idle_t * 0.6) * 0.14, 0.0), smooth)

		# Update compatibility tracker joints
		_lerp_joint(l_arm_piv, Vector3(lerpf(1.42, 2.16, l_reach), 0.14 * (1.0 - l_reach), -lerpf(0.42, 0.22, l_reach)), snap)
		_lerp_joint(r_arm_piv, Vector3(lerpf(1.42, 2.16, r_reach), -0.14 * (1.0 - r_reach), lerpf(0.42, 0.22, r_reach)), snap)
		_lerp_joint(l_elbow_piv, Vector3(lerpf(1.22, 0.44, l_reach), 0.0, 0.0), snap)
		_lerp_joint(r_elbow_piv, Vector3(lerpf(1.22, 0.44, r_reach), 0.0, 0.0), snap)
		_lerp_joint(l_hand_piv, Vector3(-0.42, 0.0, 0.0), snap)
		_lerp_joint(r_hand_piv, Vector3(-0.42, 0.0, 0.0), snap)
		_lerp_joint(l_leg_piv, Vector3(lerpf(0.48, 1.36, r_reach), lerpf(0.28, 0.56, r_reach), -lerpf(0.14, 0.26, r_reach)), snap)
		_lerp_joint(r_leg_piv, Vector3(lerpf(0.48, 1.36, l_reach), -lerpf(0.28, 0.56, l_reach), lerpf(0.14, 0.26, l_reach)), snap)
		_lerp_joint(l_knee_piv, Vector3(-lerpf(0.52, 1.62, r_reach), 0.0, 0.0), snap)
		_lerp_joint(r_knee_piv, Vector3(-lerpf(0.52, 1.62, l_reach), 0.0, 0.0), snap)
		_lerp_joint(l_ankle_piv, Vector3(0.18, 0.0, 0.0), snap)
		_lerp_joint(r_ankle_piv, Vector3(0.18, 0.0, 0.0), snap)
		if body_rig_piv != null:
			body_rig_piv.position = body_pivot.position
			body_rig_piv.rotation = body_pivot.rotation
			if char_space_node != null:
				char_space_node.force_update_transform()

		var climb_ik := _compute_climb_ik(dt, feet_pos, climb_normal, climb_phase, climb_input, moving, surf_n3, climb_surface_pt, ferrata_data)
		_apply_tracker_to_skeleton(loco_state, false, moving, feet_pos, climb_normal, climb_phase, climb_input, climb_ik)
		_update_lanyard(bool(ferrata_data.get("active", false)), ferrata_data.get("cable_pos", Vector3.ZERO))
		return

	# --- WALK / SPRINT / AIRBORNE / MANTLE / IDLE ---
	rotation.y = lerp_angle(rotation.y, facing_yaw, smooth)
	rotation.x = 0.0

	if mantle_timer > 0.0 and on_ground:
		slope_ik_active = false
		_pelvis_y_offset = lerpf(_pelvis_y_offset, 0.0, snap)
		var m_t := clampf(mantle_timer / 0.42, 0.0, 1.0)
		body_pivot.position = body_pivot.position.lerp(Vector3(0.0, 0.78 + (1.0 - m_t) * 0.16, 0.0), snap)
		body_pivot.rotation.x = lerpf(body_pivot.rotation.x, -0.36 * m_t, snap)
		body_pivot.rotation.y = lerpf(body_pivot.rotation.y, 0.0, snap)
		body_pivot.rotation.z = lerpf(body_pivot.rotation.z, 0.0, snap)
		_lerp_joint(spine_piv, Vector3(-0.20 * m_t, 0.0, 0.0), snap)
		_lerp_joint(head_piv, Vector3(0.32 * m_t, 0.0, 0.0), snap)
		_lerp_joint(l_arm_piv, Vector3(0.85 * m_t, 0.0, -0.22), snap)
		_lerp_joint(r_arm_piv, Vector3(0.85 * m_t, 0.0, 0.22), snap)
		_lerp_joint(l_elbow_piv, Vector3(0.75 * m_t + 0.25, 0.0, 0.0), snap)
		_lerp_joint(r_elbow_piv, Vector3(0.75 * m_t + 0.25, 0.0, 0.0), snap)
		_lerp_joint(l_leg_piv, Vector3(0.88 * m_t, 0.18 * m_t, -0.10), snap)
		_lerp_joint(r_leg_piv, Vector3(0.55 * m_t, -0.14 * m_t, 0.10), snap)
		_lerp_joint(l_knee_piv, Vector3(-1.10 * m_t - 0.10, 0.0, 0.0), snap)
		_lerp_joint(r_knee_piv, Vector3(-0.70 * m_t - 0.10, 0.0, 0.0), snap)
		_lerp_joint(l_ankle_piv, Vector3.ZERO, snap)
		_lerp_joint(r_ankle_piv, Vector3.ZERO, snap)
		_lerp_joint(l_hand_piv, Vector3.ZERO, snap)
		_lerp_joint(r_hand_piv, Vector3.ZERO, snap)
		_apply_tracker_to_skeleton(loco_state, on_ground, moving, feet_pos, climb_normal, climb_phase, climb_input, {})
		return

	if not on_ground:
		slope_ik_active = false
		_pelvis_y_offset = lerpf(_pelvis_y_offset, 0.0, smooth)
		var rising := vel_y > 0.0
		body_pivot.position = body_pivot.position.lerp(Vector3(0.0, 0.94, 0.0), smooth)
		body_pivot.rotation.x = lerpf(body_pivot.rotation.x, -0.14 if rising else 0.06, smooth)
		body_pivot.rotation.y = lerpf(body_pivot.rotation.y, 0.0, smooth)
		body_pivot.rotation.z = lerpf(body_pivot.rotation.z, 0.0, smooth)
		_lerp_joint(spine_piv, Vector3(-0.06 if rising else 0.05, 0.0, 0.0), smooth)
		_lerp_joint(head_piv, Vector3(0.10 if rising else -0.08, 0.0, 0.0), smooth)
		_lerp_joint(l_leg_piv, Vector3(0.68 if rising else 0.28, 0.04, -0.06), smooth)
		_lerp_joint(r_leg_piv, Vector3(-0.22 if rising else 0.14, -0.04, 0.06), smooth)
		_lerp_joint(l_knee_piv, Vector3(-0.95 if rising else -0.52, 0.0, 0.0), smooth)
		_lerp_joint(r_knee_piv, Vector3(-0.34 if rising else -0.28, 0.0, 0.0), smooth)
		_lerp_joint(l_ankle_piv, Vector3(-0.18, 0.0, 0.0), smooth)
		_lerp_joint(r_ankle_piv, Vector3(-0.12, 0.0, 0.0), smooth)
		_lerp_joint(l_arm_piv, Vector3(0.55 if rising else -0.20, 0.0, -0.38), smooth)
		_lerp_joint(r_arm_piv, Vector3(0.55 if rising else -0.20, 0.0, 0.38), smooth)
		_lerp_joint(l_elbow_piv, Vector3(0.90 if rising else 0.45, 0.0, 0.0), smooth)
		_lerp_joint(r_elbow_piv, Vector3(0.90 if rising else 0.45, 0.0, 0.0), smooth)
		_lerp_joint(l_hand_piv, Vector3.ZERO, smooth)
		_lerp_joint(r_hand_piv, Vector3.ZERO, smooth)
		_apply_tracker_to_skeleton(loco_state, false, moving, feet_pos, climb_normal, climb_phase, climb_input, {})
		return

	var run := gait.run
	var w := gait.weight
	var tgt_look_y := 0.0
	var tgt_look_p := 0.0
	if run < 0.5 and look_target_world.is_finite():
		var to_t := global_basis.inverse() * (look_target_world - (feet_pos + Vector3(0.0, 1.55, 0.0)))
		if to_t.z < -0.25 and to_t.length() < 36.0:
			var d_loc := to_t.normalized()
			tgt_look_y = clampf(atan2(-d_loc.x, -d_loc.z), -0.38, 0.38)
			tgt_look_p = clampf(asin(clampf(d_loc.y, -0.45, 0.45)), -0.20, 0.22)
	_look_yaw = lerpf(_look_yaw, tgt_look_y, minf(1.0, dt * 4.5))
	_look_pitch = lerpf(_look_pitch, tgt_look_p, minf(1.0, dt * 4.5))

	# The pelvis turns with the leg in front and drops on the side of the swinging one, the shoulders turn against it
	var ph := gait.phase * TAU
	var swing := cos(ph) # 1 when the left foot comes down in front
	var pace := clampf(gait.speed / 1.4, 0.0, 1.3)
	var fast := clampf((gait.speed - 4.0) / 10.0, 0.0, 1.0)
	var uphill := clampf(slope_grade_rad / 0.40, 0.0, 1.0) * w
	var downhill := clampf(-slope_grade_rad / 0.40, 0.0, 1.0) * w
	var hip_turn := -swing * lerpf(0.075 * pace, 0.13, run) * w
	var hip_drop := -cos(ph - TAU * 0.14) * lerpf(0.05 * pace, 0.075, run) * w
	var shoulder_turn := swing * lerpf(0.07 * pace, 0.17, run) * w
	var tilt := (-lerpf(0.035, 0.10 + 0.08 * fast, run) - uphill * 0.12 + downhill * 0.04) * w
	var bank := clampf(turn_bank * lerpf(0.5, 1.2, run), -0.2, 0.2) * w
	var legs := _step(dt, feet_pos, on_structure or in_cave, Vector3(tilt, hip_turn, hip_drop + bank), immediate) if using_glb else {}

	# The first moments after a jump or a climb the upper body comes over gently
	var settle := 1.0 if immediate else 1.0 - exp(-dt * lerpf(9.0, 70.0, clampf(_steps_t / 0.4, 0.0, 1.0)))
	var breath := sin(_idle_t * 1.8)
	var spine_x := (-lerpf(0.02, 0.07 + 0.05 * fast, run) - uphill * 0.06) * w + breath * 0.012 * (1.0 - run)
	_lerp_joint(spine_piv, Vector3(spine_x, shoulder_turn - hip_turn, -hip_drop * 0.8), settle)
	var head_turn := lerpf(sin(_idle_t * 0.45) * 0.08, 0.0, w) + _look_yaw * (1.0 - run)
	_lerp_joint(head_piv, Vector3(-(tilt + spine_x) * 0.85 + _look_pitch * (1.0 - run), head_turn - shoulder_turn, 0.0), settle)

	# Each arm goes with the leg of the other side; a runner bends the elbows
	var arm_a := lerpf(0.12 + 0.20 * pace, 0.62 + 0.18 * fast, run) * w
	var arm_mid := lerpf(lerpf(0.03, -0.05, w), -0.22, run)
	var ahead := cos(ph - TAU * 0.03)
	for i in range(2):
		var sgn := -1.0 if i == 0 else 1.0
		var forward := ahead * sgn # the left arm is in front when the right foot comes down
		var elbow := lerpf(0.16 + w * (0.10 + 0.14 * pace * (0.5 + 0.5 * forward)), 1.52 + 0.20 * forward, run)
		_lerp_joint(l_arm_piv if i == 0 else r_arm_piv, Vector3(arm_mid + arm_a * forward, sgn * 0.20 * run, sgn * lerpf(0.10, 0.13, run)), settle)
		_lerp_joint(l_elbow_piv if i == 0 else r_elbow_piv, Vector3(elbow, sgn * lerpf(0.05, 0.10, run), 0.0), settle)
		_lerp_joint(l_hand_piv if i == 0 else r_hand_piv, Vector3.ZERO, settle)
	_apply_tracker_to_skeleton(loco_state, on_ground, moving, feet_pos, climb_normal, climb_phase, climb_input, legs)
