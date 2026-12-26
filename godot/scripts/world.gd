extends Node3D
class_name World
## Dunia 3D Gedung Sidang Paripurna (~70m x 60m) — Edisi Shader High-End & AStarGrid2D Presisi:
## Dilengkapi pemindaian fisika otomatis ke AStarGrid2D (0.5m) dengan penghindaran meja/kursi/pilar,
## bobot pintu sekuriti dinamis (agar Wowok memutar lewat pintu terbuka), dan penghalusan jalur string-pulling.

@export_group("Standalone F6 Editor Test")
@export_range(1, 6, 1) var standalone_test_night: int = 1
@export var standalone_infinite_power: bool = false
@export var standalone_god_mode: bool = false
@export var standalone_freeze_enemy: bool = false

const PropShaderUtil := preload("res://scripts/prop_shader_util.gd")
const JOKOWI_SCENE := preload("res://scenes/jokowi.tscn")
const DESK_PHONE_SCENE := preload("res://scenes/props/desk_phone.tscn")
const BEACON_PA_MODEL := preload("res://assets/models/emergency_beacon_pa.glb")
const GRID_CELL := 0.5
const GRID_MIN := Vector2(-35.5, -30.5)
const GRID_SIZE := Vector2i(142, 122) # mencakup X[-35.5..+35.5], Z[-30.5..+30.5]

var managed_by_main := false
var player: Player
var enemy: Enemy
var siege: OfficeSiege
var jokowi: Node3D
var desk_phone: DeskPhone
var room_acoustics: RoomAcoustics
var nav := AStar3D.new()
var nav_grid := AStarGrid2D.new()
var nav_grid_ready := false
var patrol_ids := PackedInt32Array()
var generator_nav_id: int = -1
var cams: Array[Dictionary] = []

var _door_cells: Dictionary = {} # door_id -> Array[Vector2i]
var _lights: Array[Dictionary] = []
var _emergency: Array[Light3D] = []
var _beacons: Array[Dictionary] = []
var _shafts: Array[Node3D] = []
var _we: WorldEnvironment
var _light_time := 0.0
var _emergency_bases: Array[float] = []
var _ballast_sfx: AudioStreamPlayer3D
var _ballast_sfx_cd := 0.0
var _pa_siren_sfx: AudioStreamPlayer3D
var _pa_siren_cd := 0.0
var _was_sabotaged := false
var _shadow_t := 0.0
var _max_shadow_lights := 5
var _is_compat := false
var _built := false
var _standalone_mode := false
var _standalone_hud: HUD
var _standalone_cctv: CCTV
var _standalone_fx: CanvasLayer
var _standalone_fx_mat: ShaderMaterial


func _ready() -> void:
	var method := RenderingServer.get_current_rendering_method()
	_is_compat = method == "gl_compatibility" or method == "mobile" or OS.has_feature("web")
	_collect_scene_nodes()
	_apply_prop_grime_shaders()
	_apply_graphics_preset(Game.graphics_preset)
	Game.graphics_changed.connect(_apply_graphics_preset)
	Game.door_state_changed.connect(_on_door_grid_weight)
	_bake_nav_grid_deferred.call_deferred()

	if not managed_by_main and get_tree().current_scene == self:
		_standalone_mode = true
		Game.debug_infinite_power = standalone_infinite_power
		Game.debug_god_mode = standalone_god_mode
		build(standalone_test_night)
		if enemy and standalone_freeze_enemy:
			enemy.freeze_ai = true
		_spawn_standalone_bodycam_fx()
		var cctv_packed := load("res://scenes/cctv.tscn") as PackedScene
		_standalone_cctv = cctv_packed.instantiate() as CCTV
		_standalone_cctv.bind(self)
		add_child(_standalone_cctv)
		var hud_packed := load("res://scenes/hud.tscn") as PackedScene
		_standalone_hud = hud_packed.instantiate() as HUD
		add_child(_standalone_hud)
		Game.start_night(standalone_test_night)
		_standalone_hud.bind(player)
		Game.camera_toggled.connect(func(o: bool) -> void:
			if _standalone_fx:
				_standalone_fx.visible = not o
			_update_standalone_mouse())
		Game.threat_changed.connect(func(lv: int) -> void:
			if _standalone_fx_mat:
				_standalone_fx_mat.set_shader_parameter("intensity", float(lv) * 0.5))
		Game.cam_lens_updated.connect(func(z: float, fb: float) -> void:
			if _standalone_fx_mat:
				_standalone_fx_mat.set_shader_parameter("zoom_amount", z)
				_standalone_fx_mat.set_shader_parameter("focus_blur", fb))
		_update_standalone_mouse()


func _bake_nav_grid_deferred() -> void:
	if not is_inside_tree():
		return
	await get_tree().physics_frame
	if not is_inside_tree():
		return
	bake_nav_grid()


## Pemindaian fisika 3D -> AStarGrid2D resolusi 0.5m agar meja, kursi, rak, & pilar terhindar otomatis!
func bake_nav_grid() -> void:
	nav_grid.region = Rect2i(Vector2i.ZERO, GRID_SIZE)
	nav_grid.cell_size = Vector2(GRID_CELL, GRID_CELL)
	nav_grid.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	nav_grid.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	nav_grid.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	nav_grid.update()

	var space := get_world_3d().direct_space_state
	var box := BoxShape3D.new()
	# Lebar 0.84m (radius agen 0.40m + margin aman), tinggi y=0.44..1.66m (di atas ramp podium 0.34m, mengenai meja 0.84m!)
	box.size = Vector3(0.84, 1.22, 0.84)
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = box
	q.collision_mask = 1
	var excl: Array[RID] = []
	if player:
		excl.append(player.get_rid())
	if enemy:
		excl.append(enemy.get_rid())
	# Abaikan pintu sekuriti saat memanggang peta dasar (pintu diatur dinamis lewat weight_scale!)
	for dn in get_tree().get_nodes_in_group("doors"):
		if dn is CollisionObject3D:
			excl.append((dn as CollisionObject3D).get_rid())
	q.exclude = excl

	for gx in GRID_SIZE.x:
		var wx := GRID_MIN.x + (float(gx) + 0.5) * GRID_CELL
		for gz in GRID_SIZE.y:
			var wz := GRID_MIN.y + (float(gz) + 0.5) * GRID_CELL
			# Tandai luar siluet stepped gedung Paripurna sebagai solid
			var outside := false
			if absf(wx) > 34.6 or absf(wz) > 29.6:
				outside = true
			elif absf(wx) > 13.7 and absf(wz) > 24.6:
				outside = true
			if outside:
				nav_grid.set_point_solid(Vector2i(gx, gz), true)
				continue
			q.transform = Transform3D(Basis.IDENTITY, Vector3(wx, 1.05, wz))
			if not space.intersect_shape(q, 1).is_empty():
				nav_grid.set_point_solid(Vector2i(gx, gz), true)

	# Petakan sel di bawah tiap pintu sekuriti agar menutup 1 pintu membuat Wowok memutar lewat pintu terbuka!
	_door_cells.clear()
	for dn in get_tree().get_nodes_in_group("doors"):
		if dn is Interactable:
			var d := dn as Interactable
			var cells: Array[Vector2i] = []
			var c_center := world_to_grid(d.global_position)
			for ox in range(-3, 4):
				for oz in range(-3, 4):
					var cell := c_center + Vector2i(ox, oz)
					if nav_grid.is_in_boundsv(cell) and not nav_grid.is_point_solid(cell):
						var wp := grid_to_world(cell)
						var local := d.global_transform.affine_inverse() * wp
						if absf(local.x) <= 1.25 and absf(local.z) <= 0.75:
							cells.append(cell)
			_door_cells[d.door_id] = cells
			_on_door_grid_weight(d.door_id, d.closed)

	nav_grid_ready = true


func _on_door_grid_weight(door_id: int, is_closed: bool) -> void:
	if not _door_cells.has(door_id):
		return
	var w_scale := 90.0 if is_closed else 1.0
	for cell: Vector2i in _door_cells[door_id]:
		if nav_grid.is_in_boundsv(cell) and not nav_grid.is_point_solid(cell):
			nav_grid.set_point_weight_scale(cell, w_scale)


func world_to_grid(pos: Vector3) -> Vector2i:
	var gx := clampi(int(floorf((pos.x - GRID_MIN.x) / GRID_CELL)), 0, GRID_SIZE.x - 1)
	var gz := clampi(int(floorf((pos.z - GRID_MIN.y) / GRID_CELL)), 0, GRID_SIZE.y - 1)
	return Vector2i(gx, gz)


func grid_to_world(cell: Vector2i) -> Vector3:
	return Vector3(
		GRID_MIN.x + (float(cell.x) + 0.5) * GRID_CELL,
		0.0,
		GRID_MIN.y + (float(cell.y) + 0.5) * GRID_CELL
	)


func _nearest_walkable_cell(start_cell: Vector2i) -> Vector2i:
	if nav_grid.is_in_boundsv(start_cell) and not nav_grid.is_point_solid(start_cell):
		return start_cell
	for r in range(1, 9):
		var best := start_cell
		var best_d2 := 1e9
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				if maxi(absi(dx), absi(dz)) != r:
					continue
				var c := start_cell + Vector2i(dx, dz)
				if nav_grid.is_in_boundsv(c) and not nav_grid.is_point_solid(c):
					var d2 := float(dx * dx + dz * dz)
					if d2 < best_d2:
						best_d2 = d2
						best = c
		if best_d2 < 1e8:
			return best
	return start_cell


## Uji apakah koridor selebar bahu agen (y=0.55m, bebas meja/kursi/tembok) bersih untuk jalan lurus.
func has_clear_walk_corridor(from_pos: Vector3, to_pos: Vector3, half_width: float = 0.38) -> bool:
	var diff := Vector3(to_pos.x - from_pos.x, 0.0, to_pos.z - from_pos.z)
	var dist := diff.length()
	if dist < 0.08:
		return true
	var dir := diff / dist
	var side := Vector3(-dir.z, 0.0, dir.x) * half_width
	var space := get_world_3d().direct_space_state
	var excl: Array[RID] = []
	if player:
		excl.append(player.get_rid())
	if enemy:
		excl.append(enemy.get_rid())
	for offs: Vector3 in [Vector3.ZERO, side, -side]:
		var a: Vector3 = Vector3(from_pos.x, 0.56, from_pos.z) + offs
		var b: Vector3 = Vector3(to_pos.x, 0.56, to_pos.z) + offs
		var q := PhysicsRayQueryParameters3D.create(a, b, 1, excl)
		if not space.intersect_ray(q).is_empty():
			return false
	return true


## Menghasilkan jalur halus bebas meja/kursi/tembok dengan string-pulling pada AStarGrid2D!
func find_smooth_path(from_pos: Vector3, to_pos: Vector3) -> PackedVector3Array:
	if not nav_grid_ready:
		if nav.get_point_count() == 0:
			return PackedVector3Array([to_pos])
		var a := nav.get_closest_point(from_pos)
		var b := nav.get_closest_point(to_pos)
		return nav.get_point_path(a, b)

	var c_from := _nearest_walkable_cell(world_to_grid(from_pos))
	var c_to := _nearest_walkable_cell(world_to_grid(to_pos))
	var id_path := nav_grid.get_id_path(c_from, c_to, true)
	if id_path.is_empty():
		return PackedVector3Array([to_pos])

	var raw := PackedVector3Array()
	raw.resize(id_path.size())
	for i in id_path.size():
		raw[i] = grid_to_world(id_path[i])

	# String-pulling: lompati titik grid perantara selama koridor bahu lurus bebas hambatan & tanpa melewati pintu tertutup!
	var smooth := PackedVector3Array()
	var anchor := 0
	smooth.append(raw[0])
	while anchor < raw.size() - 1:
		var furthest := anchor + 1
		var max_look := mini(raw.size() - 1, anchor + 18)
		for probe in range(max_look, anchor + 1, -1):
			# Jangan melompati sel berpintu tertutup (weight > 1.5)
			var crosses_weighted := false
			for mid in range(anchor + 1, probe + 1):
				if nav_grid.get_point_weight_scale(id_path[mid]) > 1.5:
					crosses_weighted = true
					break
			if not crosses_weighted and has_clear_walk_corridor(raw[anchor], raw[probe], 0.40):
				furthest = probe
				break
		smooth.append(raw[furthest])
		anchor = furthest
	return smooth


func _spawn_standalone_bodycam_fx() -> void:
	_standalone_fx = CanvasLayer.new()
	_standalone_fx.layer = 5
	var rect := ColorRect.new()
	rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_standalone_fx_mat = ShaderMaterial.new()
	_standalone_fx_mat.shader = load("res://shaders/bodycam_post.gdshader") as Shader
	rect.material = _standalone_fx_mat
	_standalone_fx.add_child(rect)
	add_child(_standalone_fx)


func _update_standalone_mouse() -> void:
	if not _standalone_mode:
		return
	var cap := Game.state == Game.S.PLAYING and not Game.camera_open
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if cap else Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if not _standalone_mode:
		return
	if event.is_action_pressed(&"pause") and not Game.camera_open:
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			Game.toast.emit("Kursor dilepas (tekan Esc lagi untuk mengunci mouse)")
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		get_viewport().set_input_as_handled()


func _collect_scene_nodes() -> void:
	player = get_node_or_null("Player") as Player
	enemy = get_node_or_null("Enemy") as Enemy

	# Pastikan plafon Utara & Selatan selalu penuh (71m x 19m, tanpa offset liar)
	for ceil_name in ["Architecture/Ceilings/Ceil_North/Mesh", "Architecture/Ceilings/Ceil_South/Mesh"]:
		var cm := get_node_or_null(ceil_name) as MeshInstance3D
		if cm:
			cm.position = Vector3.ZERO
			if cm.mesh is BoxMesh:
				(cm.mesh as BoxMesh).size = Vector3(71.0, 0.2, 19.0)

	_we = get_node_or_null("WorldEnvironment") as WorldEnvironment
	if _we and _we.environment:
		_we.environment = _we.environment.duplicate() as Environment
		if _is_compat:
			_we.environment.background_color = Color(0.008, 0.012, 0.02)
			_we.environment.ambient_light_color = Color(0.11, 0.135, 0.18)
			_we.environment.ambient_light_energy = 0.22
			_we.environment.glow_enabled = false
			_we.environment.ssao_enabled = false
			_we.environment.fog_density = 0.010
			_we.environment.volumetric_fog_enabled = false

	_lights.clear()
	var rl := get_node_or_null("Lighting/RoomLights")
	if rl:
		var l_idx := 0
		for ch in rl.get_children():
			if ch is Light3D:
				var l := ch as Light3D
				if _is_compat:
					l.light_energy *= 1.18
				l.shadow_enabled = false
				var fix_mat: StandardMaterial3D = null
				var fix_base_em := 1.0
				var fix_node := rl.get_node_or_null(String(l.name) + "_Fixture") as MeshInstance3D
				if fix_node and fix_node.material_override is StandardMaterial3D:
					fix_mat = (fix_node.material_override as StandardMaterial3D).duplicate() as StandardMaterial3D
					fix_node.material_override = fix_mat
					fix_base_em = fix_mat.emission_energy_multiplier
				var is_cool := l.light_color.b > l.light_color.r
				_lights.append({
					"node": l,
					"base": l.light_energy,
					"color": l.light_color,
					"flicker": bool(l.get_meta("flicker", false)),
					"is_cool": is_cool,
					"phase": float(l_idx) * 2.17 + randf() * 3.14,
					"hum_rate": (19.0 + float(l_idx % 5) * 3.7) if is_cool else (2.1 + float(l_idx % 4) * 0.45),
					"dip_timer": randf_range(0.6, 4.5),
					"dip_rem": 0.0,
					"dip_level": 1.0,
					"fixture_mat": fix_mat,
					"fixture_base_em": fix_base_em,
					"shaft_mat": null,
				})
				l_idx += 1

	_shafts.clear()
	var ls := get_node_or_null("Lighting/LightShafts")
	if ls:
		for ch in ls.get_children():
			if ch is Node3D:
				var sn := ch as Node3D
				_shafts.append(sn)
				# Pasangkan tiap LightShaft dengan RoomLight terdekat agar berkedip & redup sinkron!
				if sn is MeshInstance3D:
					var smi := sn as MeshInstance3D
					if smi.material_override is ShaderMaterial:
						var dup_sm := (smi.material_override as ShaderMaterial).duplicate() as ShaderMaterial
						smi.material_override = dup_sm
						var best_d := 2.6
						var best_idx := -1
						for li in _lights.size():
							var ln: Light3D = _lights[li].node
							var dx := sn.position.x - ln.position.x
							var dz := sn.position.z - ln.position.z
							var d := sqrt(dx * dx + dz * dz)
							if d < best_d:
								best_d = d
								best_idx = li
						if best_idx >= 0:
							_lights[best_idx].shaft_mat = dup_sm

	if _ballast_sfx == null:
		_ballast_sfx = AudioStreamPlayer3D.new()
		_ballast_sfx.bus = &"SFX"
		_ballast_sfx.stream = load("res://assets/audio/sfx/electric_spark.mp3") as AudioStream
		_ballast_sfx.volume_db = -14.0
		_ballast_sfx.unit_size = 5.5
		_ballast_sfx.max_distance = 16.0
		add_child(_ballast_sfx)

	_emergency.clear()
	_emergency_bases.clear()
	_beacons.clear()
	var el := get_node_or_null("Lighting/EmergencyLights")
	if el:
		var beacon_root := get_node_or_null("Lighting/EmergencyBeacons")
		if beacon_root == null:
			beacon_root = Node3D.new()
			beacon_root.name = "EmergencyBeacons"
			var lighting_parent := get_node_or_null("Lighting")
			if lighting_parent:
				lighting_parent.add_child(beacon_root)
			else:
				add_child(beacon_root)
		for ch in el.get_children():
			if ch is Light3D:
				var em_l := ch as Light3D
				_emergency.append(em_l)
				_emergency_bases.append(maxf(em_l.light_energy, 1.4))
				# Pasang prop 3D suar darurat + corong PA di plafon tepat di atas lampu darurat koridor
				if em_l.position.y < 5.0 and beacon_root.get_node_or_null("Beacon_" + em_l.name) == null:
					var b_inst := BEACON_PA_MODEL.instantiate() as Node3D
					b_inst.name = "Beacon_" + em_l.name
					b_inst.position = em_l.position + Vector3(0.0, 0.56, 0.0)
					# Arahkan corong PA menghadap ke tengah gedung / koridor
					var to_center := Vector3(-em_l.position.x, 0.0, -em_l.position.z)
					if to_center.length_squared() > 0.5:
						b_inst.rotation.y = atan2(to_center.x, to_center.z)
					beacon_root.add_child(b_inst)
					var dome_m := b_inst.find_child("Beacon_Dome", true, false) as MeshInstance3D
					var ref_n := b_inst.find_child("Beacon_Reflector", true, false) as Node3D
					var dome_mat: StandardMaterial3D = null
					if dome_m:
						dome_mat = StandardMaterial3D.new()
						dome_mat.albedo_color = Color(0.55, 0.05, 0.04, 0.78)
						dome_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
						dome_mat.roughness = 0.16
						dome_mat.emission_enabled = true
						dome_mat.emission = Color(1.0, 0.09, 0.05)
						dome_mat.emission_energy_multiplier = 0.0
						dome_m.material_override = dome_mat
						dome_m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					_beacons.append({
						"node": b_inst,
						"reflector": ref_n,
						"dome_mat": dome_mat,
					})

	if _pa_siren_sfx == null:
		_pa_siren_sfx = AudioStreamPlayer3D.new()
		_pa_siren_sfx.bus = &"SFX"
		_pa_siren_sfx.stream = load("res://assets/audio/sfx/pa_siren.mp3") as AudioStream
		_pa_siren_sfx.volume_db = -5.5
		_pa_siren_sfx.unit_size = 18.0
		_pa_siren_sfx.max_distance = 62.0
		add_child(_pa_siren_sfx)

	# Pasang Telepon Pos Sekuriti 1991 di atas meja kanan Pos Sekuriti Tenggara + Kalender Nov 1991 & Memo Arsip
	var pos_room := get_node_or_null("Rooms/PosSekuritiTenggara")
	if pos_room and pos_room.get_node_or_null("DeskPhone") == null:
		desk_phone = DESK_PHONE_SCENE.instantiate() as DeskPhone
		desk_phone.name = "DeskPhone"
		desk_phone.position = Vector3(26.95, 0.85, 22.55)
		desk_phone.rotation.y = PI # menghadap -Z ke arah pemain di meja pos
		pos_room.add_child(desk_phone)
	elif pos_room:
		desk_phone = pos_room.get_node_or_null("DeskPhone") as DeskPhone
	if pos_room:
		_spawn_pos_1991_props(pos_room)

	_disable_glass_shadows(self)

	nav.clear()
	patrol_ids.clear()
	generator_nav_id = -1
	var nw := get_node_or_null("NavWaypoints")
	if nw:
		var pending_edges: Array[Vector2i] = []
		for ch in nw.get_children():
			if ch is Node3D:
				var m := ch as Node3D
				var wid := int(m.get_meta("wp_id", -1))
				if wid < 0:
					continue
				nav.add_point(wid, m.position)
				if bool(m.get_meta("is_patrol", false)):
					patrol_ids.append(wid)
				if bool(m.get_meta("is_generator", false)):
					generator_nav_id = wid
				var conns: PackedInt32Array = m.get_meta("connect_to", PackedInt32Array())
				for target_id in conns:
					pending_edges.append(Vector2i(wid, target_id))
		for edge in pending_edges:
			if nav.has_point(edge.x) and nav.has_point(edge.y) and not nav.are_points_connected(edge.x, edge.y):
				nav.connect_points(edge.x, edge.y)

	cams.clear()
	var cc := get_node_or_null("CCTVCameras")
	var mounts := get_node_or_null("CCTVWallMounts")
	if cc:
		for ch in cc.get_children():
			if ch is Node3D:
				var cnode := ch as Node3D
				var basis_ortho := cnode.transform.basis.orthonormalized()
				if mounts:
					var mnode := mounts.get_node_or_null("Mount_" + String(cnode.name)) as Node3D
					if mnode:
						mnode.transform = Transform3D(basis_ortho, cnode.position)
				var fwd := -cnode.global_transform.basis.z.normalized()
				cams.append({
					"name": String(cnode.get_meta("cam_title", cnode.name)),
					"short": String(cnode.get_meta("cam_short", "CAM")),
					"pos": cnode.position,
					"look": cnode.position + fwd * 8.0,
					"room_center": Vector3(cnode.get_meta("room_center", Vector3.ZERO)),
					"half_extents": Vector2(cnode.get_meta("room_half_extents", Vector2(10.0, 10.0))),
					"is_ring": bool(cnode.get_meta("is_ring", false)),
				})


func _disable_glass_shadows(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		var is_glass := mi.name.to_lower().contains("glass")
		if not is_glass and mi.material_override is BaseMaterial3D:
			is_glass = (mi.material_override as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
		if not is_glass and mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var all_trans := true
			for s in mi.mesh.get_surface_count():
				var m := mi.get_active_material(s)
				if not (m is BaseMaterial3D and (m as BaseMaterial3D).transparency != BaseMaterial3D.TRANSPARENCY_DISABLED):
					all_trans = false
					break
			is_glass = all_trans
		if is_glass:
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_disable_glass_shadows(ch)


func _apply_prop_grime_shaders() -> void:
	var prop_opts := {
		"grime_strength": 0.44,
		"dust_strength": 0.28,
		"grime_scale": 2.1,
		"floor_ao_strength": 0.52,
		"desaturate_amount": 0.16,
	}
	for group_name in ["Rooms", "Doors", "Lockers", "Interactables", "CCTVWallMounts"]:
		var container := get_node_or_null(group_name)
		if container != null:
			PropShaderUtil.apply_to_subtree(container, prop_opts)


func _apply_graphics_preset(preset: int) -> void:
	match preset:
		Game.Gfx.LOW:
			_max_shadow_lights = 0 if _is_compat else 3
			if _we and _we.environment and not _is_compat:
				_we.environment.ssao_enabled = false
				_we.environment.glow_enabled = false
				_we.environment.volumetric_fog_enabled = false
		Game.Gfx.BALANCED:
			_max_shadow_lights = 0 if _is_compat else 6
			if _we and _we.environment and not _is_compat:
				_we.environment.ssao_enabled = false
				_we.environment.glow_enabled = true
				_we.environment.volumetric_fog_enabled = false
		_:
			_max_shadow_lights = 0 if _is_compat else 10
			if _we and _we.environment and not _is_compat:
				_we.environment.ssao_enabled = true
				_we.environment.glow_enabled = true
				_we.environment.volumetric_fog_enabled = false
	if player and player.light:
		player.light.shadow_enabled = (not _is_compat) and (preset >= Game.Gfx.BALANCED)
	_update_nearest_shadows()


func _update_nearest_shadows() -> void:
	if _is_compat or _lights.is_empty():
		return
	var ref_pos := Vector3.ZERO
	var vcam := get_viewport().get_camera_3d() if get_viewport() else null
	if vcam and vcam.is_inside_tree():
		ref_pos = vcam.global_position
	elif player and player.is_inside_tree():
		ref_pos = player.global_position

	var pairs: Array[Vector2] = []
	for i in _lights.size():
		var ln: Light3D = _lights[i].node
		if is_instance_valid(ln):
			var d2 := ref_pos.distance_squared_to(ln.global_position)
			pairs.append(Vector2(d2, float(i)))
	pairs.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)

	for rank in pairs.size():
		var idx := int(pairs[rank].y)
		var ln: Light3D = _lights[idx].node
		var want_shadow := (rank < _max_shadow_lights) and (pairs[rank].x <= 625.0) and not Game.power_is_out
		if ln.shadow_enabled != want_shadow:
			ln.shadow_enabled = want_shadow


func build(night: int) -> void:
	if nav.get_point_count() == 0:
		_collect_scene_nodes()

	var night5_tint := Color(1.0, 0.76, 0.62)
	var night6_tint := Color(1.0, 0.55, 0.5)
	var dim := Game.get_night_dim_factor(night)
	for l in _lights:
		var n: Light3D = l.node
		var base_col: Color = l.color
		if night >= Game.SECRET_NIGHT:
			n.light_color = base_col.lerp(night6_tint, 0.3)
		elif night == Game.MAX_MAIN_NIGHT:
			n.light_color = base_col.lerp(night5_tint, 0.28)
		else:
			n.light_color = base_col
		n.light_energy = float(l.base) * dim
	for s in _shafts:
		if is_instance_valid(s):
			s.visible = true

	_spawn_night5_ammo_pickups(Game.is_fps_night(night))

	if enemy and player:
		enemy.setup(nav, patrol_ids, generator_nav_id, player, night, self)
		if Game.is_fps_night(night):
			siege = OfficeSiege.new()
			siege.name = "OfficeSiege"
			add_child(siege)
			siege.setup(self)

	_update_nearest_shadows()

	if jokowi == null or not is_instance_valid(jokowi):
		jokowi = JOKOWI_SCENE.instantiate() as Node3D
		add_child(jokowi)
	jokowi.call("setup", self, player, nav, patrol_ids)

	if room_acoustics == null or not is_instance_valid(room_acoustics):
		room_acoustics = get_node_or_null("RoomAcoustics") as RoomAcoustics
		if room_acoustics == null:
			room_acoustics = RoomAcoustics.new()
			room_acoustics.name = "RoomAcoustics"
			add_child(room_acoustics)
	room_acoustics.bind(self, player)

	if not _built:
		_built = true
		Game.power_out.connect(_on_power_out)
		Game.power_restored.connect(_on_power_restored)
		Game.generator_changed.connect(_on_generator_changed)
	_was_sabotaged = false
	_pa_siren_cd = 0.0
	_set_beacon_visuals(0.0, 0.0)


func _process(delta: float) -> void:
	_light_time += delta
	_shadow_t -= delta
	if _shadow_t <= 0.0:
		_shadow_t = 0.18
		_update_nearest_shadows()

	if Game.power_is_out:
		# Denyut alarm merah organik untuk lampu darurat & suar saat listrik padam (aman fotosensitif)
		for i in _emergency.size():
			var em_l := _emergency[i]
			if is_instance_valid(em_l) and em_l.visible:
				if Game.reduce_flashing:
					em_l.light_energy = _emergency_bases[i] * 0.72
				else:
					var pulse := 0.5 + 0.5 * sin(_light_time * 3.1 + float(i) * 1.35)
					var sharpened := pow(pulse, 1.8)
					em_l.light_energy = _emergency_bases[i] * lerpf(0.28, 1.28, sharpened)
		_set_beacon_visuals(delta, 1.0)
		return

	if Game.generator_sabotaged:
		# Sabotase Generator: lampu darurat merah berdenyut lambat (~1.35 Hz) + suar berputar + sirine PA gedung
		for i in _emergency.size():
			var em_l := _emergency[i]
			if is_instance_valid(em_l):
				em_l.visible = true
				if Game.reduce_flashing:
					em_l.light_energy = _emergency_bases[i] * 0.55
				else:
					var pulse := 0.5 + 0.5 * sin(_light_time * 8.4 + float(i) * 1.1) # ~1.34 Hz (aman WCAG <3Hz)
					em_l.light_energy = _emergency_bases[i] * lerpf(0.18, 0.92, pulse * pulse)
		_set_beacon_visuals(delta, 0.85)
		_pa_siren_cd -= delta
		if _pa_siren_cd <= 0.0:
			_play_nearest_pa_siren()
			_pa_siren_cd = 6.8
	else:
		_set_beacon_visuals(0.0, 0.0)

	var has_enemy := enemy != null and is_instance_valid(enemy) and enemy.is_inside_tree() and enemy.visible
	var enemy_pos := enemy.global_position if has_enemy else Vector3(1e5, 0.0, 1e5)
	var has_player := player != null and is_instance_valid(player) and player.is_inside_tree()
	var player_pos := player.global_position if has_player else Vector3(1e5, 0.0, 1e5)
	_ballast_sfx_cd = maxf(0.0, _ballast_sfx_cd - delta)

	for l in _lights:
		var n: Light3D = l.node
		if not is_instance_valid(n):
			continue
		var base_e := float(l.base)
		var ph := float(l.phase)
		var is_cool := bool(l.is_cool)
		var hum_rate := float(l.hum_rate)

		# 1. Getaran ballast fluoresen halus / napas listrik hangat agar lampu tidak pernah terasa mati/statis
		var organic := 1.0
		if is_cool:
			organic += sin(_light_time * hum_rate + ph) * 0.028 + sin(_light_time * 43.0 + ph * 1.7) * 0.016
		else:
			organic += sin(_light_time * hum_rate + ph) * 0.032 + cos(_light_time * 5.3 + ph) * 0.012

		# 2. Interferensi elektromagnetik saat Wowok mendekati ruangan (< 13m) atau generator disabotase
		var emi := 0.0
		if has_enemy:
			var dist := n.global_position.distance_to(enemy_pos)
			if dist < 13.5:
				emi = clampf((13.5 - dist) / 10.0, 0.0, 1.0)
		var unstable := bool(l.flicker) or Game.generator_sabotaged or emi > 0.12

		# 3. Envelope kedip ballast organik (burst pendek lalu pulih halus)
		var dip_rem := float(l.dip_rem)
		var dip_level := float(l.dip_level)
		if dip_rem > 0.0:
			dip_rem = maxf(0.0, dip_rem - delta)
			l.dip_rem = dip_rem
			if dip_rem <= 0.0:
				l.dip_level = 1.0
		elif unstable:
			var dip_timer := float(l.dip_timer) - delta * (1.0 + emi * 4.5 + float(Game.threat) * 1.1 + (2.2 if Game.generator_sabotaged else 0.0))
			if dip_timer <= 0.0:
				l.dip_rem = randf_range(0.04, 0.16)
				l.dip_level = randf_range(0.06, 0.42 if emi > 0.3 else 0.58)
				l.dip_timer = randf_range(0.08, 0.45) if randf() < 0.42 else randf_range(0.9, 3.6)
				# Game feel: suara cetek/percikan ballast 3D halus jika lampu di dekat pemain berkedip tajam
				if has_player and _ballast_sfx and _ballast_sfx_cd <= 0.0 and n.global_position.distance_to(player_pos) < 14.0:
					_ballast_sfx.global_position = n.global_position
					_ballast_sfx.pitch_scale = randf_range(0.86, 1.18)
					_ballast_sfx.play()
					_ballast_sfx_cd = randf_range(0.45, 0.95)
			else:
				l.dip_timer = dip_timer

		var dip_eff := lerpf(1.0, maxf(dip_level, 0.78) if Game.reduce_flashing else dip_level, 1.0 if dip_rem > 0.0 else 0.0)
		var night_dim := Game.get_night_dim_factor(Game.night)
		var factor := clampf(organic * dip_eff * (1.0 - emi * 0.22) * night_dim, 0.04, 1.12)
		n.light_energy = lerpf(n.light_energy, base_e * factor, 1.0 - exp(-26.0 * delta))

		# Sinkronkan kecerahan emisi fisik kap lampu & berkas LightShaft di plafon
		var fix_mat: StandardMaterial3D = l.fixture_mat
		if fix_mat != null:
			fix_mat.emission_energy_multiplier = float(l.fixture_base_em) * factor
		var s_mat: ShaderMaterial = l.shaft_mat
		if s_mat != null:
			s_mat.set_shader_parameter("energy_scale", factor)


## Picu kedip ballast singkat pada lampu ruangan terdekat (dipakai oleh micro-effect RoomAcoustics).
func trigger_local_light_flicker(world_pos: Vector3, max_radius: float = 16.0) -> bool:
	if Game.power_is_out or Game.reduce_flashing or _lights.is_empty():
		return false
	var best_idx := -1
	var best_d2 := max_radius * max_radius
	for i in _lights.size():
		var ln: Light3D = _lights[i].node
		if is_instance_valid(ln):
			var d2 := ln.global_position.distance_squared_to(world_pos)
			if d2 < best_d2:
				best_d2 = d2
				best_idx = i
	if best_idx < 0:
		return false
	_lights[best_idx].dip_rem = randf_range(0.08, 0.20)
	_lights[best_idx].dip_level = randf_range(0.14, 0.38)
	return true


func _on_power_out() -> void:
	for s in _shafts:
		if is_instance_valid(s):
			s.visible = false
	for l in _lights:
		var n: Light3D = l.node
		if is_instance_valid(n):
			n.shadow_enabled = false
			var t := create_tween()
			t.tween_property(n, "light_energy", 0.0, 1.1)
			var fix_mat: StandardMaterial3D = l.fixture_mat
			if fix_mat != null:
				t.parallel().tween_property(fix_mat, "emission_energy_multiplier", 0.0, 1.1)
	await get_tree().create_timer(1.2).timeout
	if not is_inside_tree() or not Game.power_is_out:
		return
	for e in _emergency:
		if is_instance_valid(e):
			e.visible = true


func _on_generator_changed(_cd: float, sabotaged: bool) -> void:
	if sabotaged and not _was_sabotaged:
		_was_sabotaged = true
		_pa_siren_cd = 0.25 # langsung bunyikan sirine PA saat sabotase terjadi
	elif not sabotaged and _was_sabotaged:
		_was_sabotaged = false
		if _pa_siren_sfx and _pa_siren_sfx.playing:
			_pa_siren_sfx.stop()
		if not Game.power_is_out:
			for e in _emergency:
				if is_instance_valid(e):
					e.visible = false
			_set_beacon_visuals(0.0, 0.0)


func _set_beacon_visuals(delta: float, strength: float) -> void:
	for b in _beacons:
		var ref_n: Node3D = b.reflector
		var dome_mat: StandardMaterial3D = b.dome_mat
		if strength > 0.01:
			if ref_n and is_instance_valid(ref_n) and not Game.reduce_flashing:
				ref_n.rotation.y += delta * 4.2
			if dome_mat:
				var p := 0.72 if Game.reduce_flashing else lerpf(0.35, 1.0, 0.5 + 0.5 * sin(_light_time * 8.4))
				dome_mat.emission_energy_multiplier = 2.8 * strength * p
		else:
			if dome_mat:
				dome_mat.emission_energy_multiplier = 0.0


func _play_nearest_pa_siren() -> void:
	if _pa_siren_sfx == null or not is_inside_tree() or Game.state != Game.S.PLAYING:
		return
	var ref_pos := player.global_position if (player and is_instance_valid(player)) else Vector3.ZERO
	var best_pos := Vector3(0.0, 4.0, 0.0)
	var best_d2 := 1e12
	for b in _beacons:
		var bn: Node3D = b.node
		if is_instance_valid(bn):
			var d2 := bn.global_position.distance_squared_to(ref_pos)
			if d2 < best_d2:
				best_d2 = d2
				best_pos = bn.global_position
	_pa_siren_sfx.global_position = best_pos
	_pa_siren_sfx.pitch_scale = randf_range(0.96, 1.03)
	_pa_siren_sfx.play()


func _on_power_restored() -> void:
	for e in _emergency:
		if is_instance_valid(e):
			e.visible = false
	for s in _shafts:
		if is_instance_valid(s):
			s.visible = true
	for l in _lights:
		var n: Light3D = l.node
		if is_instance_valid(n):
			var t := create_tween()
			t.tween_property(n, "light_energy", float(l.base), 0.7)
			var fix_mat: StandardMaterial3D = l.fixture_mat
			if fix_mat != null:
				t.parallel().tween_property(fix_mat, "emission_energy_multiplier", float(l.fixture_base_em), 0.7)
	_update_nearest_shadows()



## Pasang Memo Arsip 1991 di atas meja Pos Sekuriti (kalender dinding dihilangkan).
func _spawn_pos_1991_props(pos_room: Node) -> void:
	var old_cal := pos_room.get_node_or_null("Calendar1991")
	if old_cal:
		old_cal.queue_free()

	if pos_room.get_node_or_null("ArchiveMemo1991") == null:
		var memo := Node3D.new()
		memo.name = "ArchiveMemo1991"
		memo.position = Vector3(26.28, 0.855, 22.52)
		memo.rotation.y = PI + 0.14
		pos_room.add_child(memo)

		var paper := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = Vector3(0.32, 0.006, 0.42)
		paper.mesh = pm
		var p_mat := StandardMaterial3D.new()
		p_mat.albedo_color = Color(0.84, 0.80, 0.68)
		p_mat.roughness = 0.92
		paper.material_override = p_mat
		memo.add_child(paper)

		var memo_lbl := Label3D.new()
		memo_lbl.text = "ARSIP RAHASIA\nNOV 1991\n----------------\nSHIFT: 00-06\nTGL 12: SIAGA 1\nKUNCI PINTU!"
		memo_lbl.font_size = 22
		memo_lbl.pixel_size = 0.0014
		memo_lbl.modulate = Color(0.16, 0.12, 0.10)
		memo_lbl.rotation.x = -PI * 0.5
		memo_lbl.position = Vector3(0.0, 0.006, 0.0)
		memo.add_child(memo_lbl)


## Cadangan 9mm di dalam pos yang dikepung.
func _spawn_night5_ammo_pickups(active: bool) -> void:
	var old := get_node_or_null("Night5AmmoPickups")
	if old:
		old.queue_free()
	if not active:
		return
	var holder := Node3D.new()
	holder.name = "Night5AmmoPickups"
	add_child(holder)

	var spots: Array[Vector3] = [
		Vector3(24.5, 0.12, 21.8), Vector3(28.1, 0.12, 21.8),
		Vector3(22.5, 0.12, 15.3), Vector3(17.5, 0.12, 22.9),
		Vector3(29.4, 0.12, 15.4), Vector3(32.2, 0.12, 20.1),
	]
	var box_mat := StandardMaterial3D.new()
	box_mat.albedo_color = Color(0.24, 0.34, 0.20)
	box_mat.roughness = 0.55
	box_mat.metallic = 0.25
	box_mat.emission_enabled = true
	box_mat.emission = Color(0.85, 0.68, 0.18)
	box_mat.emission_energy_multiplier = 0.45

	for i in spots.size():
		var item := Interactable.new()
		item.name = "AmmoBox_%d" % i
		item.position = spots[i]
		item.setup(Interactable.Kind.AMMO, Vector3(0.36, 0.22, 0.24), box_mat)
		var lbl := Label3D.new()
		lbl.text = "9MM"
		lbl.font_size = 28
		lbl.pixel_size = 0.002
		lbl.modulate = Color(1.0, 0.88, 0.35)
		lbl.position = Vector3(0.0, 0.14, 0.0)
		lbl.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		item.add_child(lbl)
		holder.add_child(item)
