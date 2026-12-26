extends Node
## Global state + event bus (autoload "Game"). UI listens to signals, nothing polls.

signal state_changed(new_state: int)
signal night_changed(night: int)
signal hour_changed(hour: int)
signal power_changed(value: float)
signal usage_changed(bars: int)
signal battery_changed(value: float)
signal breath_changed(value: float)
signal generator_changed(cooldown: float, sabotaged: bool)
signal power_out
signal power_restored
signal toast(text: String)
signal hidden_changed(is_hidden: bool)
signal force_unhide
signal noise_made(pos: Vector3, radius: float)
signal threat_changed(level: int)
signal trauma_added(amount: float)
signal player_caught
signal ammo_changed(count: int)
signal camera_toggled(open: bool)
signal cctv_flash_changed(on: bool)
signal cam_lens_updated(zoom_amount: float, focus_blur: float)
signal door_count_changed(count: int)
signal door_state_changed(door_id: int, closed: bool)
signal graphics_changed(preset: int)
signal accessibility_changed(reduce_flashing: bool)
signal objective_changed(title: String, time_left: float, active: bool, failed: bool)
signal objective_failed(reason: String)
signal pager_beeped(urgent: bool)
signal phone_briefing_started(night_num: int)
signal phone_objective_started(time_left: float)
signal phone_answered(is_objective: bool)
signal phone_hung_up
signal phone_transcript_changed(text: String)
signal player_hp_changed(hp: float, max_hp: float, damaged: bool)
signal boss_hp_changed(hp: float, max_hp: float, active: bool)
signal hitmarker_triggered(is_kill: bool)
signal round_impact(surface: Node3D, point: Vector3, normal: Vector3, hostile: bool)
signal weapon_state_changed(mag: int, mag_max: int, reserve: int, reloading: bool)

enum S { MENU, PLAYING, DEAD, WON }
enum Gfx { LOW = 0, BALANCED = 1, HIGH = 2 }

const NIGHT_LENGTH := 330.0 # detik nyata per malam (12 AM -> 6 AM)
const MAX_MAIN_NIGHT := 5
const SECRET_NIGHT := 6
const MAX_NIGHT := 6
const GEN_COOLDOWN := 40.0
const SAVE_PATH := "user://wowok.cfg"
const PLAYER_MAX_HP := 100.0
const PISTOL_MAG_SIZE := 12
const BOSS_NIGHT5_MAX_HP := 240.0

var state: int = S.MENU
var night := 1
var unlocked_night := 1
var elapsed := 0.0
var hour := 0
var power := 100.0
var usage := 1
var battery := 100.0
var breath := 100.0
var gen_cooldown := 0.0
var generator_sabotaged := false
var closed_doors := 0
var door_states: Dictionary[int, bool] = {}
var camera_open := false
var cctv_flash_on := false
var power_is_out := false
var is_hidden := false
var flashlight_on := false
var threat := 0
var suppress_next_threat_stinger := false
var ammo := 0
var using_pad := false
var caught_killer_pos := Vector3.INF
var caught_killer_id: StringName = &"wowok"
var debug_infinite_power := false
var debug_god_mode := false

# Mode Perang FPS Malam 5 (12 November 1991) â€” CoD HP Regen + Boss Prabowo
var player_hp := PLAYER_MAX_HP
var _hp_regen_delay := 0.0
var _last_hp_q := PLAYER_MAX_HP
var boss_hp := 0.0
var boss_max_hp := BOSS_NIGHT5_MAX_HP
var boss_defeated := false
var ammo_reserve := 0
var weapon_reloading := false

var objective_active := false
var objective_failed_flag := false
var jokowi_summoned_this_night := false
var objective_kind: StringName = &""
var objective_title := ""
var objective_timer := 0.0
var _objective_next_cd := 22.0
var _last_obj_q := -1.0
var _obj_cycle := 0
var _briefing_timer := 4.2
var _briefing_sent := false
var phone_ringing := false
var phone_is_objective := false
var phone_in_call := false

var master_volume := 0.85
var music_volume := 0.80
var sfx_volume := 0.85
var mouse_sens := 0.0025
var shake_strength := 1.0
var reduce_flashing := false
var graphics_preset: int = Gfx.BALANCED

var _last_power_q := 100.0
var _last_battery_q := 100.0
var _last_breath_q := 100.0
var _last_gen_q := 0.0


func _ready() -> void:
	_register_inputs()
	_load()
	apply_audio()
	apply_graphics.call_deferred()


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or (event is InputEventJoypadMotion and absf(event.axis_value) > 0.5):
		using_pad = true
	elif event is InputEventKey or event is InputEventMouseButton:
		using_pad = false
		if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_J:
			if state == S.PLAYING and not get_tree().paused:
				debug_summon_jokowi()


# ---------- Input map ----------
func _ensure(a: StringName) -> void:
	if not InputMap.has_action(a):
		InputMap.add_action(a, 0.25)

func _key(a: StringName, k: Key) -> void:
	_ensure(a)
	var e := InputEventKey.new()
	e.physical_keycode = k
	InputMap.action_add_event(a, e)

func _btn(a: StringName, b: JoyButton) -> void:
	_ensure(a)
	var e := InputEventJoypadButton.new()
	e.button_index = b
	InputMap.action_add_event(a, e)

func _axis(a: StringName, ax: JoyAxis, v: float) -> void:
	_ensure(a)
	var e := InputEventJoypadMotion.new()
	e.axis = ax
	e.axis_value = v
	InputMap.action_add_event(a, e)

func _mouse(a: StringName, b: MouseButton) -> void:
	_ensure(a)
	var e := InputEventMouseButton.new()
	e.button_index = b
	InputMap.action_add_event(a, e)

func _register_inputs() -> void:
	_key(&"move_forward", KEY_W); _key(&"move_forward", KEY_UP); _axis(&"move_forward", JOY_AXIS_LEFT_Y, -1.0)
	_key(&"move_back", KEY_S); _key(&"move_back", KEY_DOWN); _axis(&"move_back", JOY_AXIS_LEFT_Y, 1.0)
	_key(&"move_left", KEY_A); _key(&"move_left", KEY_LEFT); _axis(&"move_left", JOY_AXIS_LEFT_X, -1.0)
	_key(&"move_right", KEY_D); _key(&"move_right", KEY_RIGHT); _axis(&"move_right", JOY_AXIS_LEFT_X, 1.0)
	_axis(&"look_left", JOY_AXIS_RIGHT_X, -1.0)
	_axis(&"look_right", JOY_AXIS_RIGHT_X, 1.0)
	_axis(&"look_up", JOY_AXIS_RIGHT_Y, -1.0)
	_axis(&"look_down", JOY_AXIS_RIGHT_Y, 1.0)
	_key(&"sprint", KEY_SHIFT); _btn(&"sprint", JOY_BUTTON_LEFT_STICK)
	_key(&"crouch", KEY_CTRL); _btn(&"crouch", JOY_BUTTON_B)
	_key(&"interact", KEY_E); _btn(&"interact", JOY_BUTTON_A)
	_key(&"flashlight", KEY_F); _btn(&"flashlight", JOY_BUTTON_X)
	_key(&"camera_toggle", KEY_C); _btn(&"camera_toggle", JOY_BUTTON_Y)
	_key(&"pause", KEY_ESCAPE); _btn(&"pause", JOY_BUTTON_START)
	_mouse(&"fire", MOUSE_BUTTON_LEFT); _axis(&"fire", JOY_AXIS_TRIGGER_RIGHT, 1.0)
	_mouse(&"cam_zoom", MOUSE_BUTTON_RIGHT); _axis(&"cam_zoom", JOY_AXIS_TRIGGER_LEFT, 1.0)
	_key(&"easter_egg", KEY_K)
	_key(&"cam_prev", KEY_Q); _btn(&"cam_prev", JOY_BUTTON_LEFT_SHOULDER)
	_key(&"cam_next", KEY_R); _btn(&"cam_next", JOY_BUTTON_RIGHT_SHOULDER)
	_key(&"reload", KEY_R); _btn(&"reload", JOY_BUTTON_RIGHT_STICK)
	_key(&"shutter_west", KEY_Z); _btn(&"shutter_west", JOY_BUTTON_LEFT_SHOULDER)
	_key(&"shutter_north", KEY_X); _btn(&"shutter_north", JOY_BUTTON_RIGHT_SHOULDER)
	_key(&"pager_check", KEY_TAB); _key(&"pager_check", KEY_T); _btn(&"pager_check", JOY_BUTTON_BACK)


## Teks petunjuk tombol sesuai perangkat terakhir yang dipakai.
func hint(action: StringName) -> String:
	for e in InputMap.action_get_events(action):
		if using_pad and e is InputEventJoypadButton:
			var names := {0: "A", 1: "B", 2: "X", 3: "Y", 4: "Back", 6: "Start", 7: "L3", 8: "R3", 9: "LB", 10: "RB"}
			return names.get(e.button_index, "Btn%d" % e.button_index)
		if not using_pad and e is InputEventKey:
			return OS.get_keycode_string(e.physical_keycode)
		if not using_pad and e is InputEventMouseButton:
			return "Klik"
	return "?"


# ---------- Latar 1991 & Countdown menuju 12 November 1991 ----------
func is_fps_night(n: int = -1) -> bool:
	var target := night if n < 0 else n
	return target == MAX_MAIN_NIGHT

func get_night_date_day(n: int = -1) -> int:
	var target := night if n < 0 else n
	# Countdown menuju 12 Nov 1991: Night 1=8, 2=9, 3=10, 4=11, 5=12 (Klimaks), 6=13 (Epilog)
	return clampi(7 + target, 8, 13)

func get_night_date_short(n: int = -1) -> String:
	return "NOV. %02d 1991" % get_night_date_day(n)

func get_night_date_full(n: int = -1) -> String:
	return "%d NOVEMBER 1991" % get_night_date_day(n)

func get_night_archive_code(n: int = -1) -> String:
	return "ARSIP-91/11-%02d" % get_night_date_day(n)

func get_night_tape_wear(n: int = -1) -> float:
	var target := night if n < 0 else n
	# Kerusakan pita VHS-C / Betacam 1991 makin berat mendekati 12 Nov 1991
	return clampf(0.18 + float(target - 1) * 0.17, 0.18, 0.92)

func get_night_dim_factor(n: int = -1) -> float:
	var target := night if n < 0 else n
	# Pencahayaan gedung makin redup/darurat tiap malam menuju 12 Nov 1991
	return lerpf(1.0, 0.56, clampf(float(target - 1) / 4.0, 0.0, 1.0))

func get_night_lore_tag(n: int = -1) -> String:
	var target := night if n < 0 else n
	match target:
		1: return "ARSIP SHIFT MALAM â€¢ SIAGA AWAL"
		2: return "ARSIP SHIFT MALAM â€¢ JAM MALAM BERLAKU"
		3: return "ARSIP SHIFT MALAM â€¢ SINYAL TERGANGGU"
		4: return "ARSIP SHIFT MALAM â€¢ H-1 INSIDEN"
		5: return "PENGEPUNGAN POS SEKURITI"
		_: return "EPILOG 13 NOVEMBER 1991 â€¢ PASCA-INSIDEN"


# ---------- Flow ----------
func set_state(s: int) -> void:
	state = s
	state_changed.emit(s)

func start_night(n: int) -> void:
	night = clampi(n, 1, MAX_NIGHT)
	elapsed = 0.0
	hour = 0
	power = 100.0
	usage = 1
	battery = 100.0
	breath = 100.0
	gen_cooldown = 0.0
	generator_sabotaged = false
	closed_doors = 0
	door_states.clear()
	camera_open = false
	cctv_flash_on = false
	power_is_out = false
	is_hidden = false
	flashlight_on = false
	threat = 0
	suppress_next_threat_stinger = false
	ammo = PISTOL_MAG_SIZE if is_fps_night(night) else 0
	ammo_reserve = 36 if is_fps_night(night) else 0
	weapon_reloading = false
	player_hp = PLAYER_MAX_HP
	_hp_regen_delay = 0.0
	_last_hp_q = PLAYER_MAX_HP
	boss_max_hp = BOSS_NIGHT5_MAX_HP
	boss_hp = boss_max_hp if is_fps_night(night) else 0.0
	boss_defeated = false
	caught_killer_pos = Vector3.INF
	caught_killer_id = &"wowok"
	objective_active = false
	objective_failed_flag = false
	jokowi_summoned_this_night = false
	objective_kind = &""
	objective_title = ""
	objective_timer = 0.0
	_objective_next_cd = maxf(14.0, 26.0 - float(night) * 2.0)
	_last_obj_q = -1.0
	_obj_cycle = 0
	_briefing_timer = 4.0
	_briefing_sent = is_fps_night() # Night 5 opens with the siege briefing.
	phone_ringing = false
	phone_is_objective = false
	phone_in_call = false
	_last_power_q = 100.0
	_last_battery_q = 100.0
	_last_breath_q = 100.0
	_last_gen_q = 0.0
	night_changed.emit(night)
	hour_changed.emit(0)
	power_changed.emit(power)
	usage_changed.emit(usage)
	battery_changed.emit(battery)
	breath_changed.emit(breath)
	generator_changed.emit(0.0, false)
	hidden_changed.emit(false)
	threat_changed.emit(0)
	ammo_changed.emit(ammo)
	weapon_state_changed.emit(ammo, PISTOL_MAG_SIZE, ammo_reserve, false)
	player_hp_changed.emit(player_hp, PLAYER_MAX_HP, false)
	boss_hp_changed.emit(boss_hp, boss_max_hp, is_fps_night(night))
	camera_toggled.emit(false)
	cctv_flash_changed.emit(false)
	cam_lens_updated.emit(0.0, 0.0)
	door_count_changed.emit(0)
	objective_changed.emit("", 0.0, false, false)
	phone_transcript_changed.emit("")
	set_state(S.PLAYING)

func die(killer_pos: Vector3 = Vector3.INF) -> void:
	if state != S.PLAYING or debug_god_mode:
		return
	caught_killer_pos = killer_pos
	set_state(S.DEAD)
	player_caught.emit()

func win() -> void:
	if state != S.PLAYING:
		return
	unlocked_night = maxi(unlocked_night, mini(night + 1, MAX_NIGHT))
	_save()
	set_state(S.WON)

func _recalc_usage() -> void:
	var u := 1 + mini(closed_doors, 3) + (1 if camera_open else 0) + (1 if cctv_flash_on else 0) + (1 if generator_sabotaged else 0)
	u = clampi(u, 1, 5)
	if u != usage:
		usage = u
		usage_changed.emit(usage)

func _process(delta: float) -> void:
	if state != S.PLAYING:
		return
	elapsed += delta
	if not _briefing_sent:
		_briefing_timer -= delta
		if _briefing_timer <= 0.0:
			_briefing_sent = true
			if not phone_ringing and not phone_in_call:
				phone_ringing = true
				phone_is_objective = false
				phone_briefing_started.emit(night)
	var h := int(elapsed / NIGHT_LENGTH * 6.0)
	if h != hour:
		hour = h
		hour_changed.emit(hour)
	if hour >= 6:
		win()
		return

	# Regenerasi HP ala Call of Duty khusus Night 5 (12 Nov 1991)
	if is_fps_night() and player_hp < PLAYER_MAX_HP:
		if _hp_regen_delay > 0.0:
			_hp_regen_delay = maxf(0.0, _hp_regen_delay - delta)
		else:
			player_hp = minf(PLAYER_MAX_HP, player_hp + 24.0 * delta)
			var hq := snappedf(player_hp, 1.0)
			if hq != _last_hp_q:
				_last_hp_q = hq
				player_hp_changed.emit(player_hp, PLAYER_MAX_HP, false)

	# Cooldown generator: gunakan ceilf agar transisi 1s -> 0s (Siap) tidak pernah macet di 1s!
	if gen_cooldown > 0.0:
		gen_cooldown = maxf(0.0, gen_cooldown - delta)
		var gq := ceilf(gen_cooldown)
		if gq != _last_gen_q:
			_last_gen_q = gq
			generator_changed.emit(gen_cooldown, generator_sabotaged)

	# Objektif malam berkala (jika gagal dipenuhi sebelum countdown habis -> entitas Jokowi berlari mengejar!)
	if not is_fps_night() and not objective_failed_flag:
		if objective_active:
			objective_timer = maxf(0.0, objective_timer - delta)
			var oq := ceilf(objective_timer)
			if oq != _last_obj_q:
				_last_obj_q = oq
				objective_changed.emit(objective_title, objective_timer, true, false)
			if objective_timer <= 0.0:
				objective_active = false
				objective_failed_flag = true
				jokowi_summoned_this_night = true
				objective_changed.emit(objective_title, 0.0, false, true)
				objective_failed.emit(objective_title)
				add_trauma(0.32)
				toast.emit("OBJEKTIF GAGAL! Suara asing mulai terdengar...")
		else:
			_objective_next_cd = maxf(0.0, _objective_next_cd - delta)
			if _objective_next_cd <= 0.0:
				_start_next_objective()

	# Napas / ketenangan di loker (anti-camping)
	if is_hidden:
		var b_rate := 7.2 + float(night) * 0.8 + (3.2 if threat >= 2 else 0.0)
		breath = maxf(0.0, breath - b_rate * delta)
		if breath <= 0.0:
			toast.emit("Napas habis! Kamu panik keluar dari loker!")
			force_unhide.emit()
	elif breath < 100.0:
		breath = minf(100.0, breath + 18.0 * delta)
	var bq := snappedf(breath, 0.5)
	if bq != _last_breath_q:
		_last_breath_q = bq
		breath_changed.emit(breath)

	if power_is_out or debug_infinite_power:
		return

	var night_mult := 1.25 if night >= SECRET_NIGHT else 1.0
	var rate := (0.042 + 0.012 * float(night) + 0.095 * float(closed_doors)
			+ (0.10 if camera_open else 0.0)
			+ (0.14 if cctv_flash_on else 0.0)
			+ (0.22 if generator_sabotaged else 0.0)) * night_mult
	power = maxf(0.0, power - rate * delta)
	var q := snappedf(power, 0.1)
	if q != _last_power_q:
		_last_power_q = q
		power_changed.emit(power)
	if power <= 0.0:
		power_is_out = true
		if cctv_flash_on:
			set_cctv_flash(false)
		if camera_open:
			set_camera(false)
		_recalc_usage()
		power_out.emit()
		add_trauma(0.45)
		toast.emit("DAYA HABIS! Cari Generator Darurat di Ruang Server Barat Laut!")


# ---------- Helpers used by gameplay ----------
func add_noise(pos: Vector3, radius: float) -> void:
	noise_made.emit(pos, radius)

func add_trauma(amount: float) -> void:
	if amount > 0.0:
		trauma_added.emit(amount)

func set_threat(level: int, suppress_stinger: bool = false) -> void:
	if level != threat:
		suppress_next_threat_stinger = suppress_stinger
		threat = level
		threat_changed.emit(level)
		suppress_next_threat_stinger = false

func set_hidden(h: bool) -> void:
	if h != is_hidden:
		is_hidden = h
		if h and camera_open:
			set_camera(false)
		hidden_changed.emit(h)

func set_camera(open: bool) -> void:
	if open and (power_is_out or is_hidden or state != S.PLAYING):
		if power_is_out and open:
			toast.emit("Tablet CCTV mati â€” daya gedung habis!")
		return
	if open != camera_open:
		camera_open = open
		if not open and cctv_flash_on:
			cctv_flash_on = false
			cctv_flash_changed.emit(false)
		_recalc_usage()
		camera_toggled.emit(open)
		if open:
			complete_objective(&"cctv")


func set_cctv_flash(on: bool) -> void:
	var want := on and camera_open and not power_is_out and state == S.PLAYING
	if want != cctv_flash_on:
		cctv_flash_on = want
		_recalc_usage()
		cctv_flash_changed.emit(want)

func toggle_camera() -> void:
	set_camera(not camera_open)

func set_cam_lens(zoom_amount: float, focus_blur: float) -> void:
	cam_lens_updated.emit(clampf(zoom_amount, 0.0, 1.0), clampf(focus_blur, 0.0, 1.0))

func change_doors(delta: int, door_id: int = -1, closed_val: bool = false) -> void:
	closed_doors = maxi(0, closed_doors + delta)
	if door_id >= 0:
		door_states[door_id] = closed_val
		door_state_changed.emit(door_id, closed_val)
	_recalc_usage()
	door_count_changed.emit(closed_doors)
	if closed_val:
		complete_objective(&"door")


func _start_next_objective() -> void:
	var pool := [
		{"kind": &"cctv", "title": "Cek Monitor CCTV CRT [C]"},
		{"kind": &"phone", "title": "Angkat Telepon Pos [E]"},
		{"kind": &"door", "title": "Uji Tutup Pintu Sekuriti [E]"},
		{"kind": &"generator", "title": "Periksa Generator Barat Laut [E]"},
	]
	var pick: Dictionary = pool[_obj_cycle % pool.size()]
	_obj_cycle += 1
	objective_kind = pick.kind
	objective_title = pick.title
	objective_timer = clampf(44.0 - float(night) * 2.5, 28.0, 44.0)
	objective_active = true
	_last_obj_q = ceilf(objective_timer)
	objective_changed.emit(objective_title, objective_timer, true, false)
	if objective_kind == &"phone":
		phone_ringing = true
		phone_is_objective = true
		phone_objective_started.emit(objective_timer)
	toast.emit("TUGAS BARU: %s (%ds)" % [objective_title, int(_last_obj_q)])


func answer_phone() -> bool:
	if not phone_ringing:
		return false
	var was_obj := phone_is_objective
	phone_ringing = false
	phone_is_objective = false
	phone_in_call = true
	if was_obj:
		complete_objective(&"phone")
	phone_answered.emit(was_obj)
	return true


func hang_up_phone() -> void:
	var changed := phone_in_call or (phone_ringing and not phone_is_objective)
	phone_in_call = false
	if not phone_is_objective:
		phone_ringing = false
	if changed:
		phone_transcript_changed.emit("")
		phone_hung_up.emit()


func set_reduce_flashing(enabled: bool) -> void:
	reduce_flashing = enabled
	accessibility_changed.emit(reduce_flashing)
	_save()


func complete_objective(kind: StringName) -> void:
	if not objective_active or objective_kind != kind:
		return
	objective_active = false
	objective_kind = &""
	objective_title = ""
	objective_timer = 0.0
	_objective_next_cd = clampf(42.0 - float(night) * 3.0, 24.0, 42.0)
	_last_obj_q = -1.0
	objective_changed.emit("", 0.0, false, false)
	toast.emit("Tugas malam selesai! Tetap waspada.")


func debug_summon_jokowi() -> void:
	if state != S.PLAYING:
		return
	if jokowi_summoned_this_night:
		toast.emit("[DEBUG] Jokowi sudah muncul di malam ini (maks 1/malam).")
		return
	jokowi_summoned_this_night = true
	objective_active = false
	objective_failed_flag = true
	objective_changed.emit("DEBUG SUMMON", 0.0, false, true)
	objective_failed.emit("DEBUG")
	add_trauma(0.32)
	toast.emit("[DEBUG] Memanggil Jokowi... dengarkan suaranya!")

func sabotage_generator() -> void:
	if generator_sabotaged or power_is_out:
		return
	generator_sabotaged = true
	_recalc_usage()
	generator_changed.emit(gen_cooldown, true)
	add_trauma(0.35)
	toast.emit("PERINGATAN: Panel Sekring di Ruang Server Barat Laut disabotase! Daya bocor deras!")

func use_generator(world_pos: Vector3) -> bool:
	if gen_cooldown > 0.0 and not power_is_out and not generator_sabotaged:
		toast.emit("Generator masih dingin (%ds)" % int(ceilf(gen_cooldown)))
		return false
	if power >= 95.0 and not power_is_out and not generator_sabotaged:
		toast.emit("Daya gedung masih penuh")
		return false
	var was_out := power_is_out
	power_is_out = false
	generator_sabotaged = false
	power = clampf((35.0 if was_out else power + 35.0), 0.0, 100.0)
	_last_power_q = snappedf(power, 0.1)
	gen_cooldown = GEN_COOLDOWN
	_last_gen_q = ceilf(gen_cooldown)
	_recalc_usage()
	power_changed.emit(power)
	generator_changed.emit(gen_cooldown, false)
	if was_out:
		power_restored.emit()
	add_noise(world_pos, 42.0)
	add_trauma(0.45)
	toast.emit("Generator dinyalakan (+35% daya) â€” suara mesin memancing Wowok!")
	return true

func add_battery(v: float) -> void:
	battery = clampf(battery + v, 0.0, 100.0)
	_last_battery_q = snappedf(battery, 0.5)
	battery_changed.emit(battery)

func drain_battery(v: float) -> void:
	battery = maxf(0.0, battery - v)
	var q := snappedf(battery, 0.5)
	if q != _last_battery_q:
		_last_battery_q = q
		battery_changed.emit(battery)

func set_ammo(n: int) -> void:
	ammo = maxi(0, n)
	ammo_changed.emit(ammo)
	weapon_state_changed.emit(ammo, PISTOL_MAG_SIZE, ammo_reserve, weapon_reloading)

func set_weapon_state(mag: int, reserve: int, reloading: bool) -> void:
	ammo = maxi(0, mag)
	ammo_reserve = maxi(0, reserve)
	weapon_reloading = reloading
	ammo_changed.emit(ammo)
	weapon_state_changed.emit(ammo, PISTOL_MAG_SIZE, ammo_reserve, weapon_reloading)

func add_ammo_reserve(amount: int) -> void:
	if amount <= 0:
		return
	ammo_reserve = mini(ammo_reserve + amount, 96)
	weapon_state_changed.emit(ammo, PISTOL_MAG_SIZE, ammo_reserve, weapon_reloading)
	toast.emit("Amunisi 9mm diambil (+%d peluru cadangan)" % amount)

func damage_player(amount: float, attacker_pos: Vector3 = Vector3.INF, killer_id: StringName = &"wowok") -> void:
	if state != S.PLAYING or debug_god_mode:
		return
	if not is_fps_night():
		caught_killer_id = killer_id
		die(attacker_pos)
		return
	player_hp = maxf(0.0, player_hp - amount)
	_hp_regen_delay = 4.2
	_last_hp_q = snappedf(player_hp, 1.0)
	player_hp_changed.emit(player_hp, PLAYER_MAX_HP, true)
	add_trauma(clampf(amount / 45.0, 0.22, 0.65))
	if player_hp <= 0.0:
		caught_killer_id = killer_id
		die(attacker_pos)

func damage_boss(amount: float) -> bool:
	if state != S.PLAYING or not is_fps_night() or boss_defeated:
		return false
	boss_hp = maxf(0.0, boss_hp - amount)
	var killed := boss_hp <= 0.0
	hitmarker_triggered.emit(killed)
	boss_hp_changed.emit(boss_hp, boss_max_hp, not killed)
	if killed:
		boss_defeated = true
		toast.emit("TARGET DILUMPUHKAN! Insiden 12 November 1991 berakhir!")
		win()
	return killed


# ---------- Settings & save ----------
func _set_bus_gain(bus_name: StringName, slider01: float) -> void:
	var idx := AudioServer.get_bus_index(bus_name)
	if idx == -1:
		return
	var g := clampf(slider01, 0.0, 1.0)
	AudioServer.set_bus_mute(idx, g <= 0.0001)
	if g > 0.0001:
		AudioServer.set_bus_volume_linear(idx, g * g)

func apply_audio() -> void:
	_set_bus_gain(&"Master", master_volume)
	_set_bus_gain(&"Music", music_volume)
	_set_bus_gain(&"SFX", sfx_volume)
	_set_bus_gain(&"Ambience", sfx_volume)
	_set_bus_gain(&"Voice", clampf(sfx_volume * 1.05, 0.0, 1.0))

func set_graphics_preset(p: int) -> void:
	graphics_preset = clampi(p, Gfx.LOW, Gfx.HIGH)
	apply_graphics()
	_save()

func apply_graphics() -> void:
	var vp := get_viewport()
	if vp:
		match graphics_preset:
			Gfx.LOW:
				vp.scaling_3d_scale = 0.75
				vp.msaa_3d = Viewport.MSAA_DISABLED
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			Gfx.BALANCED:
				vp.scaling_3d_scale = 0.90
				vp.msaa_3d = Viewport.MSAA_DISABLED
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
			Gfx.HIGH:
				vp.scaling_3d_scale = 1.0
				vp.msaa_3d = Viewport.MSAA_2X
				vp.screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA
	graphics_changed.emit(graphics_preset)

func save_settings() -> void:
	_save()

func _save() -> void:
	var c := ConfigFile.new()
	c.set_value("progress", "unlocked_night", unlocked_night)
	c.set_value("settings", "volume", master_volume)
	c.set_value("settings", "music_volume", music_volume)
	c.set_value("settings", "sfx_volume", sfx_volume)
	c.set_value("settings", "sens", mouse_sens)
	c.set_value("settings", "shake", shake_strength)
	c.set_value("settings", "reduce_flashing", reduce_flashing)
	c.set_value("settings", "graphics_preset", graphics_preset)
	c.save(SAVE_PATH)

func _load() -> void:
	var c := ConfigFile.new()
	if c.load(SAVE_PATH) != OK:
		return
	unlocked_night = clampi(int(c.get_value("progress", "unlocked_night", 1)), 1, MAX_NIGHT)
	master_volume = clampf(float(c.get_value("settings", "volume", 0.85)), 0.0, 1.0)
	music_volume = clampf(float(c.get_value("settings", "music_volume", 0.80)), 0.0, 1.0)
	sfx_volume = clampf(float(c.get_value("settings", "sfx_volume", 0.85)), 0.0, 1.0)
	mouse_sens = clampf(float(c.get_value("settings", "sens", 0.0025)), 0.0005, 0.006)
	shake_strength = clampf(float(c.get_value("settings", "shake", 1.0)), 0.0, 1.5)
	reduce_flashing = bool(c.get_value("settings", "reduce_flashing", false))
	graphics_preset = clampi(int(c.get_value("settings", "graphics_preset", Gfx.BALANCED)), Gfx.LOW, Gfx.HIGH)
