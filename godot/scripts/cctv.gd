extends CanvasLayer
class_name CCTV
## Tablet Monitor CCTV Gedung Sidang Paripurna: 8 titik pantau + Mini-Map Blueprint Vektor interaktif.

@onready var sv: SubViewport = %SubViewport
@onready var cam: Camera3D = %CCTVCam
@onready var fx: ColorRect = %CRTStaticFX
@onready var name_label: Label = %NameLabel
@onready var alert_label: Label = %AlertLabel
@onready var clock_label: Label = %ClockLabel
@onready var power_label: Label = %PowerLabel
@onready var gen_map_label: Label = %GenMapLabel
@onready var minimap: ParipurnaMinimap = %ParipurnaMapCanvas
@onready var player_zone_label: Label = %PlayerZoneLabel
@onready var objective_panel: PanelContainer = %ObjectivePanel
@onready var objective_label: Label = %ObjectiveLabel

const CAM_COUNT := 8
const DOOR_COUNT := 8
const GEN_WORLD_POS := Vector3(-31.0, 0.0, -21.5)

var world: World
var idx := 0
var buttons: Array[Button] = []
var static_sfx: AudioStreamPlayer
var _flash_sfx: AudioStreamPlayer
var _flash_light: SpotLight3D
var _burst_tween: Tween
var _scan_t := 0.0
var _patrol_flash := 0.0
var _last_zone_name := ""
var _obj_panel_style: StyleBoxFlat


func bind(w: World) -> void:
	world = w
	if world.siege:
		idx = maxi(0, world.cams.find_custom(func(c: Dictionary) -> bool: return c.is_ring))
	if sv and world and world.is_inside_tree():
		sv.world_3d = world.get_world_3d()
	if is_inside_tree():
		_refresh_button_labels()
		_update_player_tracker()
		_refresh_objective_ui()
		_select(idx, false)


func _ready() -> void:
	layer = 20
	visible = Game.camera_open
	if sv:
		sv.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if visible else SubViewport.UPDATE_DISABLED

	buttons.resize(CAM_COUNT)
	for i in CAM_COUNT:
		var b := minimap.find_child("CamBtn%d" % i, true, false) as Button
		if b:
			b.focus_mode = Control.FOCUS_ALL
			b.focus_entered.connect(_select.bind(i))
			b.pressed.connect(_select.bind(i))
			buttons[i] = b
	_wire_button_focus_neighbors()

	static_sfx = AudioStreamPlayer.new()
	static_sfx.bus = &"SFX"
	static_sfx.stream = load("res://assets/audio/sfx/cctv_static.mp3") as AudioStream
	static_sfx.volume_db = -10.0
	add_child(static_sfx)

	_flash_sfx = AudioStreamPlayer.new()
	_flash_sfx.bus = &"SFX"
	_flash_sfx.stream = load("res://assets/audio/flashlight-click.mp3") as AudioStream
	_flash_sfx.volume_db = -7.0
	add_child(_flash_sfx)

	_flash_light = SpotLight3D.new()
	_flash_light.name = "CCTVFlashlight"
	_flash_light.position = Vector3(0.0, -0.06, -0.18)
	_flash_light.visible = false
	_flash_light.light_color = Color(1.0, 0.92, 0.72, 1.0)
	_flash_light.light_energy = 7.8
	_flash_light.spot_range = 34.0
	_flash_light.spot_angle = 22.0
	_flash_light.spot_angle_attenuation = 1.25
	_flash_light.shadow_enabled = false
	cam.add_child(_flash_light)

	if world and world.is_inside_tree():
		sv.world_3d = world.get_world_3d()
	_refresh_button_labels()

	if objective_panel:
		var sb := objective_panel.get_theme_stylebox("panel") as StyleBoxFlat
		if sb:
			_obj_panel_style = sb.duplicate() as StyleBoxFlat
			objective_panel.add_theme_stylebox_override("panel", _obj_panel_style)

	Game.camera_toggled.connect(_on_toggle)
	Game.hour_changed.connect(func(h: int) -> void: _refresh_clock_label(h))
	Game.night_changed.connect(func(_n: int) -> void: _refresh_clock_label(Game.hour))
	Game.power_changed.connect(func(p: float) -> void: power_label.text = "DAYA GEDUNG: %d%%" % int(ceilf(p)))
	Game.door_state_changed.connect(_on_door_state)
	Game.generator_changed.connect(func(_cd: float, _sab: bool) -> void:
		_refresh_gen_status()
		_refresh_objective_ui())
	Game.power_out.connect(func() -> void:
		_refresh_gen_status()
		_refresh_objective_ui())
	Game.power_restored.connect(func() -> void:
		_refresh_gen_status()
		_refresh_objective_ui())
	Game.objective_changed.connect(_on_objective_changed)

	_refresh_clock_label(Game.hour)
	power_label.text = "DAYA GEDUNG: %d%%" % int(ceilf(Game.power))
	_refresh_gen_status()
	for did in DOOR_COUNT:
		_on_door_state(did, Game.door_states.get(did, false))
	_update_player_tracker()
	_refresh_objective_ui()
	_select(idx, false)


func _wire_button_focus_neighbors() -> void:
	# Layout denah:
	# Atas:   4(SERVER)   1(PIMPINAN)   6(LOUNGE)
	# Tengah: 5(BARAT)  3(CINCIN)/0(SIDANG)  7(TIMUR)
	# Bawah:              2(LOBI)
	var nav := {
		0: [5, 7, 3, 2], # left, right, top, bottom
		1: [4, 6, 2, 3],
		2: [5, 7, 0, 1],
		3: [4, 6, 1, 0],
		4: [6, 1, 5, 5],
		5: [7, 0, 4, 2],
		6: [1, 4, 7, 7],
		7: [0, 5, 6, 2],
	}
	for i: int in nav:
		var b := buttons[i]
		if b == null:
			continue
		var dirs: Array = nav[i]
		if buttons[dirs[0]]:
			b.focus_neighbor_left = b.get_path_to(buttons[dirs[0]])
		if buttons[dirs[1]]:
			b.focus_neighbor_right = b.get_path_to(buttons[dirs[1]])
		if buttons[dirs[2]]:
			b.focus_neighbor_top = b.get_path_to(buttons[dirs[2]])
		if buttons[dirs[3]]:
			b.focus_neighbor_bottom = b.get_path_to(buttons[dirs[3]])


func _refresh_button_labels() -> void:
	if world == null:
		return
	for i in mini(buttons.size(), world.cams.size()):
		if buttons[i]:
			buttons[i].text = "%d•%s" % [i + 1, String(world.cams[i].get("short", "CAM"))]


func _on_door_state(door_id: int, closed_val: bool) -> void:
	if minimap:
		minimap.set_door_state(door_id, closed_val)
	if Game.objective_active and Game.objective_kind == &"door":
		_refresh_objective_marker()


func _on_objective_changed(_title: String, _time_left: float, _active: bool, _failed: bool) -> void:
	_refresh_objective_ui()


func _refresh_objective_ui() -> void:
	if objective_panel and objective_label:
		if Game.objective_failed_flag:
			objective_panel.visible = true
			objective_label.text = "⚠ OBJEKTIF GAGAL — JOKOWI MENGEJAR!"
			_set_objective_style(Color(1.0, 0.28, 0.24), Color(0.14, 0.02, 0.02, 0.90))
		elif Game.objective_active:
			objective_panel.visible = true
			var secs := int(ceilf(Game.objective_timer))
			var loc_hint := ""
			if Game.objective_kind == &"generator":
				loc_hint = " • Ruang Server NW"
			elif Game.objective_kind == &"door":
				loc_hint = " • Pintu Terdekat"
			objective_label.text = "◆ TUGAS: %s (%ds)%s" % [Game.objective_title, secs, loc_hint]
			if secs <= 10:
				_set_objective_style(Color(1.0, 0.32, 0.25), Color(0.14, 0.03, 0.02, 0.90))
			elif secs <= 20:
				_set_objective_style(Color(1.0, 0.72, 0.22), Color(0.10, 0.06, 0.01, 0.88))
			else:
				_set_objective_style(Color(1.0, 0.90, 0.34), Color(0.06, 0.05, 0.01, 0.88))
		elif Game.generator_sabotaged:
			objective_panel.visible = true
			objective_label.text = "⚠ DARURAT: Perbaiki Sekring Generator (Ruang Server NW)!"
			_set_objective_style(Color(1.0, 0.30, 0.24), Color(0.14, 0.02, 0.02, 0.90))
		else:
			objective_panel.visible = false
	_refresh_objective_marker()


func _set_objective_style(accent: Color, bg: Color) -> void:
	if objective_label:
		objective_label.add_theme_color_override("font_color", accent)
	if _obj_panel_style:
		_obj_panel_style.border_color = accent
		_obj_panel_style.bg_color = bg


func _refresh_objective_marker() -> void:
	if minimap == null:
		return
	if Game.generator_sabotaged:
		minimap.set_objective_marker(true, GEN_WORLD_POS, true)
		return
	if Game.objective_active:
		var urgent := Game.objective_timer <= 10.0
		if Game.objective_kind == &"generator":
			minimap.set_objective_marker(true, GEN_WORLD_POS, urgent)
			return
		if Game.objective_kind == &"door":
			var ppos := world.player.global_position if (world != null and world.player != null and is_instance_valid(world.player)) else Vector3(26.5, 0.0, 20.5)
			minimap.set_objective_marker(true, minimap.get_nearest_open_door_pos(ppos), urgent)
			return
	minimap.set_objective_marker(false)


func _refresh_gen_status() -> void:
	if gen_map_label == null:
		return
	if Game.generator_sabotaged:
		gen_map_label.text = "⚠ PERINGATAN: Sekring Ruang Server Barat Laut Rusak!"
		gen_map_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.25))
	elif Game.gen_cooldown > 0.0:
		gen_map_label.text = "⚡ Generator Barat Laut: Cooldown %ds" % int(ceilf(Game.gen_cooldown))
		gen_map_label.add_theme_color_override("font_color", Color(0.95, 0.85, 0.35))
	else:
		gen_map_label.text = "⚡ Generator Barat Laut: Normal  |  ➤ Cyan = Anda  |  ■ Biru = Pos Sekuriti"
		gen_map_label.add_theme_color_override("font_color", Color(0.65, 1.0, 0.72))


func _on_toggle(open: bool) -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	visible = open
	cam.current = open
	if sv:
		sv.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if open else SubViewport.UPDATE_DISABLED
	if open:
		if sv and world and world.is_inside_tree():
			sv.world_3d = world.get_world_3d()
		_update_player_tracker()
		_refresh_objective_ui()
		_select(idx, true)
		if _watching_patrol():
			_patrol_flash = 1.8
		_focus_active_btn.call_deferred()
	else:
		_patrol_flash = 0.0
		_set_cctv_flash_active(false, false)
		var f := get_viewport().gui_get_focus_owner()
		if f:
			f.release_focus()


func _set_cctv_flash_active(on: bool, play_click: bool = true) -> void:
	var prev := Game.cctv_flash_on
	Game.set_cctv_flash(on)
	var active := Game.cctv_flash_on
	if _flash_light:
		_flash_light.visible = active
	if play_click and active != prev and _flash_sfx and is_inside_tree():
		_flash_sfx.pitch_scale = 1.02 if active else 0.84
		_flash_sfx.play()


func _refresh_clock_label(h: int) -> void:
	if clock_label == null:
		return
	var hh := "12 AM" if h == 0 else "%d AM" % h
	clock_label.text = "%s  %s" % [Game.get_night_date_short(Game.night), hh]


func _focus_active_btn() -> void:
	if visible and idx >= 0 and idx < buttons.size() and buttons[idx]:
		buttons[idx].grab_focus()


func _select(i: int, burst: bool = true) -> void:
	if world == null or i < 0 or i >= world.cams.size():
		return
	idx = i
	var c: Dictionary = world.cams[i]
	if not c.is_ring:
		_patrol_flash = 0.0
	cam.global_position = c.pos
	cam.look_at(c.look, Vector3.UP)
	_track_patrol()
	name_label.text = "● REC [CRT-91]  " + String(c.name)
	_update_enemy_alert()
	if burst and visible:
		static_sfx.play()
		var sm := fx.material as ShaderMaterial
		if _burst_tween:
			_burst_tween.kill()
		sm.set_shader_parameter("burst", 1.0)
		_burst_tween = create_tween()
		_burst_tween.tween_method(func(v: float) -> void: sm.set_shader_parameter("burst", v), 1.0, 0.0, 0.32)


func _update_enemy_alert() -> void:
	if alert_label == null or world == null or world.enemy == null or idx < 0 or idx >= world.cams.size():
		return
	var ep := world.enemy.global_position
	var c: Dictionary = world.cams[idx]
	var in_feed := false
	if bool(c.get("is_ring", false)):
		var r_radial := Vector2(ep.x, ep.z).length()
		in_feed = maxf(absf(ep.x), absf(ep.z)) <= 16.8 and r_radial >= 11.0
	elif idx == 0:
		# Kamera 1: Ruang Sidang Paripurna bundar (R <= 11.6m)
		in_feed = Vector2(ep.x, ep.z).length() <= 11.7
	else:
		var rc: Vector3 = c.get("room_center", Vector3.ZERO)
		var he: Vector2 = c.get("half_extents", Vector2(10.0, 10.0))
		in_feed = absf(ep.x - rc.x) <= he.x and absf(ep.z - rc.z) <= he.y
	var warning := "PRABOWO   [%s] SENTER" % Game.hint(&"flashlight") if world.siege else "⚠ ADA WOWOK!"
	alert_label.text = warning if in_feed and world.enemy.visible else ""


func _watching_patrol() -> bool:
	return is_instance_valid(world) and world.siege != null and not world.siege.boss_active and idx < world.cams.size() and world.cams[idx].is_ring


func _track_patrol() -> void:
	if not _watching_patrol():
		return
	# CAM 4 switches between ceiling mounts ahead of the patrol at each turn.
	var boss := world.enemy
	var along := Vector3.RIGHT.rotated(Vector3.UP, -PI * 0.5 * boss.ring_leg)
	var distance := (boss.patrol_corner - boss.global_position).dot(along)
	var offset := maxf(0.0, floorf((distance - 2.0) / 6.0) * 6.0)
	cam.global_position = boss.patrol_corner - along * offset + Vector3.UP * 3.0
	cam.look_at(boss.global_position + Vector3.UP * 1.15, Vector3.UP)


func _update_player_tracker() -> void:
	if minimap == null:
		return
	if world == null or world.player == null or not is_instance_valid(world.player):
		minimap.set_player_pose(Vector3.ZERO, Vector3.FORWARD, false)
		return
	var p := world.player
	var fwd := -p.cam.global_transform.basis.z if p.cam != null else -p.global_transform.basis.z
	minimap.set_player_pose(p.global_position, fwd, true)
	if player_zone_label:
		var zone := ParipurnaMinimap.get_zone_name(p.global_position)
		if zone != _last_zone_name:
			_last_zone_name = zone
			player_zone_label.text = "➤ ANDA: " + zone
	if Game.objective_active and Game.objective_kind == &"door" and not Game.generator_sabotaged:
		_refresh_objective_marker()


func _process(delta: float) -> void:
	if not visible:
		if Game.cctv_flash_on or (_flash_light and _flash_light.visible):
			_set_cctv_flash_active(false, false)
		return
	_patrol_flash = maxf(0.0, _patrol_flash - delta)
	if Input.is_action_pressed(&"flashlight"):
		_patrol_flash = 0.0
	var want_flash := Game.camera_open and not Game.power_is_out and (_patrol_flash > 0.0 or Input.is_action_pressed(&"flashlight"))
	if want_flash != Game.cctv_flash_on or (_flash_light and _flash_light.visible != want_flash):
		_set_cctv_flash_active(want_flash, true)
	_update_player_tracker()
	_track_patrol()
	_scan_t -= delta
	if _scan_t <= 0.0:
		_scan_t = 0.25
		_update_enemy_alert()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed(&"camera_toggle") or event.is_action_pressed(&"pause") or event.is_action_pressed(&"crouch"):
		Game.set_camera(false)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"cam_prev"):
		buttons[posmod(idx - 1, buttons.size())].grab_focus()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed(&"cam_next"):
		buttons[posmod(idx + 1, buttons.size())].grab_focus()
		get_viewport().set_input_as_handled()
