extends Node
## Alur utama: menu CRT (codWaw.mp3 + Night 6) -> malam (ambiance.mp3) -> jumpscare hibrida 3D->2D / menang.
## Semua komponen utama tampil di Scene Tree Godot Editor (`main.tscn`), lengkap opsi Debug di Inspector.

const WORLD_SCENE := preload("res://scenes/world.tscn")
const HUD_SCENE := preload("res://scenes/hud.tscn")
const CCTV_SCENE := preload("res://scenes/cctv.tscn")
const MENU_BG := "res://assets/img/wowok_menu.jpg"
const MENU_FLICKER_BG := "res://assets/img/jokowi_menu_flicker.jpg"
const KILLER_DEATH_INFO := {
	&"siege": {"name": "TEMBAKAN SILANG", "tip": "TUTUP SATU PINTU DAN BIDIK KEPALA TENTARA DI SISI LAIN.", "poster": "res://assets/img/wowok_menu.jpg"},
	&"post": {"name": "MONITOR HANCUR", "tip": "UTAMAKAN ANCAMAN BERTANDA CRT.", "poster": "res://assets/img/wowok_menu.jpg"},
	&"wowok": {"name": "PRABOWO", "tip": "JAGA JARAK.", "poster": "res://assets/img/wowok_menu.jpg"},
	&"jokowi": {"name": "JOKOWI", "tip": "SELESAIKAN OBJEKTIF.", "poster": "res://assets/img/jokowi_death_poster.jpg"},
}

@export_group("Editor Debug & Quick Test")
@export_range(0, 6, 1) var skip_menu_to_night: int = 0
@export var unlock_all_nights_debug: bool = false
@export var infinite_power_debug: bool = false
@export var god_mode_debug: bool = false

@export_group("Custom Audio Cues (.mp3 / .wav)")
@export var custom_ambience_music: AudioStream
@export var custom_chase_stinger: AudioStream
@export var custom_alert_cue: AudioStream
@export var custom_chase_loop: AudioStream
@export var custom_jumpscare_scream: AudioStream
@export var custom_power_down: AudioStream
@export var custom_power_up: AudioStream

@onready var editor_preview: Control = %EditorMenuPreview
@onready var ui: UIStack = %UI
@onready var fx_layer: CanvasLayer = %FXLayer
@onready var vignette_fx: ColorRect = %VignetteFX
@onready var menu_music: AudioStreamPlayer = %MenuMusic
@onready var music: AudioStreamPlayer = %AmbienceMusic

var world: World
var hud: HUD
var cctv: CCTV
var fx_mat: ShaderMaterial
var scare_layer: CanvasLayer
var intro_layer: CanvasLayer
var stinger_sfx: AudioStreamPlayer
var alert_sfx: AudioStreamPlayer
var power_sfx: AudioStreamPlayer
var chase_pulse_music: AudioStreamPlayer
var _fx_tween: Tween
var _chase_music_tween: Tween
var _stinger_cd := 0.0
var _alert_cd := 0.0
var _prev_threat := 0
var _death_seq := 0


func _ready() -> void:
	if is_instance_valid(editor_preview):
		editor_preview.queue_free()

	fx_mat = vignette_fx.material as ShaderMaterial
	if custom_ambience_music != null:
		music.stream = custom_ambience_music
	var mms := menu_music.stream as AudioStreamMP3
	if mms:
		mms.loop = true
	var ms := music.stream as AudioStreamMP3
	if ms:
		ms.loop = true

	stinger_sfx = AudioStreamPlayer.new()
	stinger_sfx.bus = &"SFX"
	stinger_sfx.stream = custom_chase_stinger if custom_chase_stinger != null else (load("res://assets/audio/sfx/chase_stinger.mp3") as AudioStream)
	stinger_sfx.volume_db = -3.0
	add_child(stinger_sfx)

	alert_sfx = AudioStreamPlayer.new()
	alert_sfx.bus = &"SFX"
	alert_sfx.stream = custom_alert_cue if custom_alert_cue != null else (load("res://assets/audio/sfx/alert_cue.mp3") as AudioStream)
	alert_sfx.volume_db = -6.5
	add_child(alert_sfx)

	power_sfx = AudioStreamPlayer.new()
	power_sfx.bus = &"SFX"
	power_sfx.volume_db = -3.5
	add_child(power_sfx)

	chase_pulse_music = AudioStreamPlayer.new()
	chase_pulse_music.bus = &"Music"
	chase_pulse_music.stream = custom_chase_loop if custom_chase_loop != null else (load("res://assets/audio/sfx/chase_pulse.mp3") as AudioStream)
	if chase_pulse_music.stream is AudioStreamMP3:
		(chase_pulse_music.stream as AudioStreamMP3).loop = true
	chase_pulse_music.volume_db = -28.0
	add_child(chase_pulse_music)

	if unlock_all_nights_debug:
		Game.unlocked_night = Game.MAX_NIGHT
	Game.debug_infinite_power = infinite_power_debug
	Game.debug_god_mode = god_mode_debug

	ui.changed.connect(_update_mouse)
	Game.player_caught.connect(_on_caught)
	Game.state_changed.connect(_on_state)
	Game.power_out.connect(func() -> void:
		if music.playing:
			music.stop()
		power_sfx.stream = custom_power_down if custom_power_down != null else (load("res://assets/audio/sfx/power_down.mp3") as AudioStream)
		power_sfx.play())
	Game.power_restored.connect(func() -> void:
		if Game.state == Game.S.PLAYING and not music.playing:
			music.play()
		power_sfx.stream = custom_power_up if custom_power_up != null else (load("res://assets/audio/sfx/power_up.mp3") as AudioStream)
		power_sfx.play())
	Game.camera_toggled.connect(func(o: bool) -> void:
		if fx_layer:
			fx_layer.visible = (Game.state == Game.S.PLAYING) and not o
		_update_mouse())
	Game.threat_changed.connect(_on_threat_audio_and_fx)
	Game.cam_lens_updated.connect(func(z: float, fb: float) -> void:
		if fx_mat:
			fx_mat.set_shader_parameter("zoom_amount", z)
			fx_mat.set_shader_parameter("focus_blur", fb))
	Game.player_hp_changed.connect(_on_player_hp_changed)
	Game.night_changed.connect(_on_night_fx)

	if skip_menu_to_night > 0:
		start_night(skip_menu_to_night)
	else:
		show_main_menu()


func _process(delta: float) -> void:
	_stinger_cd = maxf(0.0, _stinger_cd - delta)
	_alert_cd = maxf(0.0, _alert_cd - delta)


func _on_threat_audio_and_fx(l: int) -> void:
	if _fx_tween:
		_fx_tween.kill()
	_fx_tween = create_tween()
	_fx_tween.tween_method(func(v: float) -> void: fx_mat.set_shader_parameter("intensity", v), float(fx_mat.get_shader_parameter("intensity")), l * 0.5, 0.5)

	if Game.state == Game.S.PLAYING:
		if l == 2 and _prev_threat < 2:
			if not Game.suppress_next_threat_stinger and _stinger_cd <= 0.0:
				_stinger_cd = 7.0
				stinger_sfx.pitch_scale = randf_range(0.95, 1.06)
				stinger_sfx.play()
			_fade_chase_pulse(true)
		elif l == 1 and _prev_threat == 0:
			if _alert_cd <= 0.0:
				_alert_cd = 6.5
				alert_sfx.pitch_scale = randf_range(0.94, 1.05)
				alert_sfx.play()
			_fade_chase_pulse(false)
		elif l < 2:
			_fade_chase_pulse(false)
	_prev_threat = l


func _fade_chase_pulse(active: bool) -> void:
	if chase_pulse_music == null:
		return
	if _chase_music_tween:
		_chase_music_tween.kill()
	if active:
		if not chase_pulse_music.playing:
			chase_pulse_music.volume_db = -26.0
			chase_pulse_music.play()
		_chase_music_tween = create_tween()
		_chase_music_tween.tween_property(chase_pulse_music, "volume_db", -5.5, 0.45)
	elif chase_pulse_music.playing:
		_chase_music_tween = create_tween()
		_chase_music_tween.tween_property(chase_pulse_music, "volume_db", -30.0, 0.85)
		_chase_music_tween.tween_callback(func() -> void:
			if chase_pulse_music:
				chase_pulse_music.stop())


# ---------- Mouse ----------
func _update_mouse() -> void:
	var play := Game.state == Game.S.PLAYING and ui.is_empty() and not Game.camera_open
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if play else Input.MOUSE_MODE_VISIBLE


# ---------- Layar ----------
func show_main_menu() -> void:
	_teardown_world()
	get_tree().paused = false
	ui.clear()
	if music.playing:
		music.stop()
	if not menu_music.playing:
		menu_music.play()
	Game.set_state(Game.S.MENU)
	var cont_night := mini(Game.unlocked_night, Game.MAX_MAIN_NIGHT)
	var items := [
		{"text": "MALAM BARU (8 NOV 1991)", "cb": func() -> void: start_night(1)},
		{"text": "LANJUTKAN (MALAM %d • %s)" % [cont_night, Game.get_night_date_short(cont_night)], "cb": func() -> void: start_night(cont_night), "disabled": Game.unlocked_night <= 1},
		{"text": "MALAM 6 (13 NOV 1991 • EPILOG)", "cb": func() -> void: start_night(Game.SECRET_NIGHT), "disabled": Game.unlocked_night < Game.SECRET_NIGHT, "danger": true},
		{"text": "PENGATURAN", "cb": _open_settings},
		{"text": "KELUAR", "cb": func() -> void: get_tree().quit()},
	]
	var bg: Texture2D = load(MENU_BG)
	var bg_alt: Texture2D = load(MENU_FLICKER_BG)
	ui.push(ui.make_title_menu("FIVE NIGHTS", "AT WOWOK", "ARSIP RAHASIA • 8–12 NOVEMBER 1991 • Bertahan sampai 06:00 pagi", items, bg, bg_alt))

func _open_settings() -> void:
	ui.push(ui.make_settings(func() -> void: ui.pop()))

func _show_pause() -> void:
	get_tree().paused = true
	var items := [
		{"text": "LANJUT", "cb": _resume},
		{"text": "PENGATURAN", "cb": _open_settings},
		{"text": "MENU UTAMA", "cb": show_main_menu},
	]
	ui.push(ui.make_menu("JEDA", "Malam %d • %s" % [Game.night, Game.get_night_date_full(Game.night)], items, null, _resume))

func _resume() -> void:
	ui.clear()
	get_tree().paused = false

func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause") and Game.state == Game.S.PLAYING and ui.is_empty() and not Game.camera_open:
		_show_pause()
		get_viewport().set_input_as_handled()


# ---------- Malam ----------
func _teardown_world() -> void:
	_prev_threat = 0
	if _chase_music_tween:
		_chase_music_tween.kill()
	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	for n in [world, hud, cctv, scare_layer, intro_layer]:
		if is_instance_valid(n):
			n.process_mode = Node.PROCESS_MODE_DISABLED
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
	world = null
	hud = null
	cctv = null
	scare_layer = null
	intro_layer = null
	if fx_mat:
		fx_mat.set_shader_parameter("intensity", 0.0)
		fx_mat.set_shader_parameter("zoom_amount", 0.0)
		fx_mat.set_shader_parameter("focus_blur", 0.0)
		fx_mat.set_shader_parameter("blood_damage", 0.0)
		fx_mat.set_shader_parameter("tape_wear", 0.25)

func start_night(n: int) -> void:
	_death_seq += 1
	_teardown_world()
	get_tree().paused = false
	ui.clear()
	if menu_music.playing:
		menu_music.stop()
	if not music.playing:
		music.play()

	Game.night = clampi(n, 1, Game.MAX_NIGHT)
	world = WORLD_SCENE.instantiate() as World
	world.managed_by_main = true
	if Game.is_fps_night():
		world.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(world)
	world.build(Game.night)

	cctv = CCTV_SCENE.instantiate() as CCTV
	cctv.bind(world)
	add_child(cctv)

	hud = HUD_SCENE.instantiate() as HUD
	add_child(hud)

	Game.start_night(Game.night)
	hud.bind(world.player)
	_night_intro(Game.night)
	_update_mouse()

func _night_intro(n: int) -> void:
	intro_layer = CanvasLayer.new()
	intro_layer.layer = 35
	add_child(intro_layer)
	var bg := ColorRect.new()
	bg.color = Color.BLACK
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	intro_layer.add_child(bg)
	var l := Label.new()
	var date_line := Game.get_night_date_full(n)
	var lore_line := Game.get_night_lore_tag(n)
	if n == Game.MAX_MAIN_NIGHT:
		l.text = "MALAM 5   /   %s\n%s\n\nLindungi monitor CRT sampai 06.00 atau kalahkan Prabowo.\n[%s] Pintu barat     [%s] Pintu utara\nPrabowo masuk setelah tentara terakhir tumbang." % [
			date_line, lore_line, Game.hint(&"shutter_west"), Game.hint(&"shutter_north")]
	elif n >= Game.SECRET_NIGHT:
		l.text = "MALAM 6 • %s\n12:00 AM\n%s" % [date_line, lore_line]
	else:
		l.text = "MALAM %d • %s\n12:00 AM\n%s" % [n, date_line, lore_line]
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	l.add_theme_font_size_override("font_size", 39 if n == Game.MAX_MAIN_NIGHT else 68)
	if n >= Game.MAX_MAIN_NIGHT:
		l.add_theme_color_override("font_color", Color(1.0, 0.28, 0.24))
	l.theme = ui.ui_theme
	bg.add_child(l)
	var t := create_tween()
	t.tween_interval(3.6 if n == Game.MAX_MAIN_NIGHT else 2.1)
	t.tween_property(bg, "modulate:a", 0.0, 0.9)
	t.tween_callback(func() -> void:
		if is_instance_valid(intro_layer):
			intro_layer.queue_free())


func _on_night_fx(n: int) -> void:
	if fx_mat:
		fx_mat.set_shader_parameter("tape_wear", Game.get_night_tape_wear(n))
		fx_mat.set_shader_parameter("blood_damage", 0.0)


func _on_player_hp_changed(hp: float, max_hp: float, _damaged: bool) -> void:
	if fx_mat:
		var blood := clampf(1.0 - (hp / maxf(1.0, max_hp)), 0.0, 1.0)
		fx_mat.set_shader_parameter("blood_damage", blood)


# ---------- Hasil ----------
func _on_state(s: int) -> void:
	if fx_layer:
		fx_layer.visible = (s == Game.S.PLAYING) and not Game.camera_open
	if is_instance_valid(hud):
		hud.visible = (s == Game.S.PLAYING)
	_update_mouse()
	if s == Game.S.WON:
		_show_win()

func _show_win() -> void:
	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	if music.playing:
		music.stop()
	if not menu_music.playing:
		menu_music.play()
	var items: Array = []
	if Game.night < Game.MAX_MAIN_NIGHT:
		items.append({"text": "MALAM BERIKUTNYA", "cb": func() -> void: start_night(Game.night + 1)})
	elif Game.night == Game.MAX_MAIN_NIGHT:
		items.append({"text": "MASUK MALAM 6 (MIMPI BURUK)", "cb": func() -> void: start_night(Game.SECRET_NIGHT), "danger": true})
	items.append({"text": "MENU UTAMA", "cb": show_main_menu})
	var sub := "Arsip %s selesai — kamu selamat sampai 06:00 pagi!" % Game.get_night_date_full(Game.night)
	var heading := "06:00 AM"
	if Game.night == Game.MAX_MAIN_NIGHT:
		heading = "12 NOV 1991 • SELESAI" if Game.boss_defeated else "06:00 AM • 12 NOV 1991"
		sub = ("Prabowo dilumpuhkan di malam 12 November 1991! Epilog 13 Nov (Malam 6) kini terbuka."
				if Game.boss_defeated else "Kamu bertahan melewati kontak senjata 12 November 1991! Epilog Malam 6 terbuka.")
	elif Game.night >= Game.SECRET_NIGHT:
		sub = "Arsip 13 November 1991 ditutup."
	ui.push(ui.make_menu(heading, sub, items))

func _on_caught() -> void:
	_death_seq += 1
	var my := _death_seq
	if chase_pulse_music and chase_pulse_music.playing:
		chase_pulse_music.stop()
	if music.playing:
		music.stop()
	if menu_music.playing:
		menu_music.stop()
	if Game.camera_open:
		Game.camera_open = false
		Game.camera_toggled.emit(false)

	fx_mat.set_shader_parameter("intensity", 1.0)
	scare_layer = CanvasLayer.new()
	scare_layer.layer = 40
	add_child(scare_layer)

	if Game.caught_killer_id in [&"post", &"siege"]:
		# A short loss cue keeps repeated attempts quick.
		power_sfx.stream = preload("res://assets/audio/sfx/power_down.mp3")
		power_sfx.play()
		await get_tree().create_timer(0.75).timeout
		if my == _death_seq and is_inside_tree():
			_show_retry()
		return

	var is_jokowi := (Game.caught_killer_id == &"jokowi")
	if is_jokowi:
		# Hentikan SELURUH audio lain di game agar hanya 2 audio jumpscare Jokowi yang terdengar!
		_stop_all_audio_except(scare_layer)
		# 2 audio jumpscare Jokowi diputar bersamaan!
		var a_line := AudioStreamPlayer.new()
		a_line.bus = &"Voice"
		a_line.stream = load("res://assets/audio/jokowi-jumpscare-line.mp3")
		a_line.volume_db = 2.5
		scare_layer.add_child(a_line)
		a_line.play()

		var a_scare := AudioStreamPlayer.new()
		a_scare.bus = &"SFX"
		a_scare.stream = load("res://assets/audio/frickbears-3-jumpscare-normal.mp3")
		a_scare.volume_db = 2.0
		scare_layer.add_child(a_scare)
		a_scare.play()
	else:
		var a := AudioStreamPlayer.new()
		a.bus = &"Voice"
		a.stream = custom_jumpscare_scream if custom_jumpscare_scream != null else load("res://assets/audio/antek-antek.mp3")
		a.volume_db = 2.0
		scare_layer.add_child(a)
		a.play()

	# Tahap 1: Kamera 3D pemain terkunci menatap sosok musuh dengan trauma shake
	await get_tree().create_timer(0.18 if is_jokowi else 0.45).timeout
	if my != _death_seq or not is_inside_tree():
		return

	# Tahap 2: Smash-cut jumpscare (Wowok tetap utuh prabowo.jpg; Jokowi animasi 2-frame ancang-ancang -> tinju!)
	var tr := TextureRect.new()
	var t: Tween
	if is_jokowi:
		var dark_bg := ColorRect.new()
		dark_bg.color = Color(0.05, 0.0, 0.0, 0.92)
		dark_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		dark_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(dark_bg)

		var f1 := load("res://assets/img/jokowi_jumpscare_1.png") as Texture2D
		var f2 := load("res://assets/img/jokowi_jumpscare_2.png") as Texture2D
		tr.texture = f1
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tr.pivot_offset = get_viewport().get_visible_rect().size * 0.5
		tr.scale = Vector2(0.80, 0.80)
		scare_layer.add_child(tr)

		var red_flash := ColorRect.new()
		red_flash.color = Color(0.9, 0.0, 0.0, 0.24)
		red_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		red_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(red_flash)

		var shake_amp := 36.0 * maxf(0.25, Game.shake_strength)
		var scale_tw := create_tween()
		scale_tw.tween_property(tr, "scale", Vector2(1.06, 1.06), 0.22).set_trans(Tween.TRANS_EXPO).set_ease(Tween.EASE_IN)
		scale_tw.tween_callback(func() -> void:
			if is_instance_valid(tr) and f2 != null:
				tr.texture = f2
				tr.scale = Vector2(1.08, 1.08)
			if is_instance_valid(red_flash):
				red_flash.color = Color(1.0, 0.05, 0.0, 0.44))
		scale_tw.tween_property(tr, "scale", Vector2(1.32, 1.32), 0.16).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		scale_tw.parallel().tween_property(red_flash, "color:a", 0.22, 0.35)

		t = create_tween().set_loops(20)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.035)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.035)

		await get_tree().create_timer(1.45).timeout
		if scale_tw:
			scale_tw.kill()
	else:
		tr.texture = load("res://assets/img/prabowo.jpg")
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		scare_layer.add_child(tr)

		var red_flash := ColorRect.new()
		red_flash.color = Color(0.85, 0.0, 0.0, 0.28)
		red_flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		red_flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
		scare_layer.add_child(red_flash)

		var shake_amp := 32.0 * maxf(0.25, Game.shake_strength)
		t = create_tween().set_loops(18)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.038)
		t.tween_property(tr, "position", Vector2(randf_range(-shake_amp, shake_amp), randf_range(-shake_amp, shake_amp)), 0.038)

		await get_tree().create_timer(1.35).timeout
	if my != _death_seq or not is_inside_tree():
		return
	t.kill()
	_show_retry()


func _show_retry() -> void:
	if is_instance_valid(scare_layer):
		scare_layer.queue_free()
	var items := [
		{"text": "COBA LAGI", "cb": func() -> void: start_night(Game.night)},
		{"text": "MENU UTAMA", "cb": show_main_menu},
	]
	var info: Dictionary = KILLER_DEATH_INFO.get(Game.caught_killer_id, KILLER_DEATH_INFO[&"wowok"])
	var poster: Texture2D = load(String(info.poster)) as Texture2D
	var sub := "Malam %d (%s), jam %s" % [Game.night, Game.get_night_date_short(Game.night), "12 AM" if Game.hour == 0 else "%d AM" % Game.hour]
	ui.push(ui.make_death_screen(String(info.name), String(info.tip), sub, items, poster))


func _stop_all_audio_except(keep_root: Node) -> void:
	_stop_audio_walk(get_tree().root, keep_root)


func _stop_audio_walk(n: Node, keep_root: Node) -> void:
	if n == keep_root:
		return
	if n is AudioStreamPlayer:
		var ap := n as AudioStreamPlayer
		if ap.playing:
			ap.stop()
	elif n is AudioStreamPlayer3D:
		var ap3 := n as AudioStreamPlayer3D
		if ap3.playing:
			ap3.stop()
	for ch in n.get_children():
		_stop_audio_walk(ch, keep_root)
