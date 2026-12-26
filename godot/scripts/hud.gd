extends CanvasLayer
class_name HUD
## HUD tampil penuh di 2D Editor (`hud.tscn`) dan digerakkan sinyal saat bermain:
## Dilengkapi bingkai tipis Viewfinder Camcorder Hi8, indikator Zoom Optik + AF, & Timecode.

@onready var bars: Control = %LockerPeekBars
@onready var safe_margin: MarginContainer = %SafeMargin
@onready var time_label: Label = %TimeLabel
@onready var night_label: Label = %NightLabel
@onready var controls_label: Label = %ControlsLabel
@onready var threat_label: Label = %ThreatLabel
@onready var gen_label: Label = %GenLabel
@onready var objective_label: Label = %ObjectiveLabel
@onready var hidden_label: Label = %HiddenLabel
@onready var breath_box: VBoxContainer = %BreathBox
@onready var breath_label: Label = %BreathLabel
@onready var breath_bar: ProgressBar = %BreathBar
@onready var ammo_label: Label = %AmmoLabel
@onready var power_label: Label = %PowerLabel
@onready var power_bar: ProgressBar = %PowerBar
@onready var usage_row: HBoxContainer = %UsageRow
@onready var doors_label: Label = %DoorsLabel
@onready var battery_label: Label = %BatteryLabel
@onready var battery_bar: ProgressBar = %BatteryBar
@onready var toast_label: Label = %ToastLabel
@onready var prompt_label: Label = %PromptLabel
@onready var cam_rec_dot: Label = %CamRecDot
@onready var cam_tape_mode: Label = %CamTapeMode
@onready var cam_zoom_label: Label = %CamZoomLabel
@onready var cam_timecode_label: Label = %CamTimecodeLabel
@onready var cam_datestamp_label: Label = %CamDateStampLabel
@onready var focus_bracket_l: Label = %FocusBracketL
@onready var focus_bracket_r: Label = %FocusBracketR

var player: Player
var usage_boxes: Array[ColorRect] = []
var _toast_tween: Tween
var _power_fill: StyleBoxFlat
var _breath_fill: StyleBoxFlat
var _cam_sec := 0.0
var _blink_t := 0.0
var _zoom_fade := 0.0
var _time_overlay: Control
var _time_big_label: Label
var _time_tween: Tween
var _holding_time := false
var _transcript_panel: PanelContainer
var _transcript_label: Label
var _transcript_tween: Tween

# Night 5 (12 Nov 1991) Call of Duty FPS HUD overlay
var _fps_layer: Control
var _crosshair_lines: Array[ColorRect] = []
var _hitmarker_root: Control
var _hitmarker_timer := 0.0
var _boss_panel: PanelContainer
var _siege: OfficeSiege
var _boss_bar: ProgressBar
var _boss_label: Label
var _weapon_panel: PanelContainer
var _weapon_ammo_label: Label
var _weapon_hint_label: Label
var _pad_hints := false
var _low_hp_label: Label
var _crosshair_spread := 0.0


func bind(p: Player) -> void:
	player = p
	if p:
		p.prompt_changed.connect(func(t: String) -> void: prompt_label.text = t)
		var world := p.get_parent() as World
		if world and world.siege:
			_siege = world.siege
			var strip := preload("res://scripts/siege_hud.gd").new()
			strip.siege = world.siege
			strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
			_fps_layer.add_child(strip)
			strip.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			# The ordinary SafeMargin group is hidden in bodycam mode.
			var messages := prompt_label.get_parent() as VBoxContainer
			messages.reparent(_fps_layer, false)
			messages.offset_bottom = -155
			messages.offset_top = -240
			prompt_label.add_theme_font_size_override("font_size", 22)
			toast_label.add_theme_font_size_override("font_size", 20)


func _ready() -> void:
	layer = 10
	for ch in usage_row.get_children():
		if ch is ColorRect:
			usage_boxes.append(ch as ColorRect)

	var pf := power_bar.get_theme_stylebox("fill") as StyleBoxFlat
	if pf:
		_power_fill = pf.duplicate() as StyleBoxFlat
		power_bar.add_theme_stylebox_override("fill", _power_fill)
	var bf := breath_bar.get_theme_stylebox("fill") as StyleBoxFlat
	if bf:
		_breath_fill = bf.duplicate() as StyleBoxFlat
		breath_bar.add_theme_stylebox_override("fill", _breath_fill)

	_apply_safe(safe_margin)
	# Bodycam Horror murni: sembunyikan seluruh HUD selama gameplay (tahan [Tab]/[T] untuk mengangkat Pager/HT 3D)
	if safe_margin:
		safe_margin.visible = false
	_build_realtime_clock_overlay()
	_build_phone_transcript_bar()
	_build_night5_fps_hud()

	Game.hour_changed.connect(_on_hour)
	Game.night_changed.connect(_on_night)
	Game.power_changed.connect(_on_power)
	Game.usage_changed.connect(_on_usage)
	Game.battery_changed.connect(_on_battery)
	Game.breath_changed.connect(_on_breath)
	Game.generator_changed.connect(_on_gen)
	Game.power_out.connect(func() -> void: _on_gen(Game.gen_cooldown, Game.generator_sabotaged))
	Game.power_restored.connect(func() -> void: _on_gen(Game.gen_cooldown, Game.generator_sabotaged))
	Game.threat_changed.connect(_on_threat)
	Game.hidden_changed.connect(_on_hidden)
	Game.ammo_changed.connect(_on_ammo)
	Game.door_count_changed.connect(_on_doors)
	Game.objective_changed.connect(_on_objective)
	Game.cam_lens_updated.connect(_on_cam_lens)
	Game.toast.connect(show_toast)
	Game.phone_transcript_changed.connect(_on_phone_transcript)
	Game.boss_hp_changed.connect(_on_boss_hp_changed)
	Game.player_hp_changed.connect(_on_player_hp_changed)
	Game.weapon_state_changed.connect(_on_weapon_state_changed)
	Game.hitmarker_triggered.connect(_on_hitmarker)

	_on_night(Game.night)
	_on_hour(Game.hour)
	_on_power(Game.power)
	_on_usage(Game.usage)
	_on_battery(Game.battery)
	_on_breath(Game.breath)
	_on_gen(Game.gen_cooldown, Game.generator_sabotaged)
	_on_threat(Game.threat)
	_on_hidden(Game.is_hidden)
	_on_ammo(Game.ammo)
	_on_doors(Game.closed_doors)
	_on_objective(Game.objective_title, Game.objective_timer, Game.objective_active, Game.objective_failed_flag)
	_on_cam_lens(0.0, 0.0)
	_on_boss_hp_changed(Game.boss_hp, Game.boss_max_hp, Game.is_fps_night())
	_on_player_hp_changed(Game.player_hp, Game.PLAYER_MAX_HP, false)
	_on_weapon_state_changed(Game.ammo, Game.PISTOL_MAG_SIZE, Game.ammo_reserve, Game.weapon_reloading)


func _build_realtime_clock_overlay() -> void:
	_time_overlay = Control.new()
	_time_overlay.name = "RealtimeClockOverlay"
	_time_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_time_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_overlay.modulate.a = 0.0
	_time_overlay.visible = false

	var bg := ColorRect.new()
	bg.color = Color(0.0, 0.0, 0.0, 0.78)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_overlay.add_child(bg)

	_time_big_label = Label.new()
	_time_big_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_time_big_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_time_big_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_time_big_label.add_theme_font_size_override("font_size", 142)
	_time_big_label.add_theme_color_override("font_color", Color(0.95, 0.94, 0.91))
	_time_big_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.92))
	_time_big_label.add_theme_constant_override("outline_size", 10)
	_time_big_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_big_label.text = "12:00"
	_time_overlay.add_child(_time_big_label)

	var root_ctrl := get_node_or_null("Root")
	if root_ctrl:
		root_ctrl.add_child(_time_overlay)
	else:
		add_child(_time_overlay)


func _format_realtime_clock() -> String:
	var frac := clampf(Game.elapsed / maxf(Game.NIGHT_LENGTH, 1.0), 0.0, 1.0)
	var total_mins := int(floor(frac * 360.0)) # 0..360 menit (12:00 -> 06:00)
	var h := int(total_mins / 60)
	var m := total_mins % 60
	var display_h := 12 if h == 0 else h
	return "%02d:%02d" % [display_h, m]


func _set_time_overlay_shown(show_it: bool) -> void:
	if _time_overlay == null or show_it == _holding_time:
		return
	_holding_time = show_it
	if _time_tween:
		_time_tween.kill()
	if show_it:
		_time_big_label.text = _format_realtime_clock()
		_time_overlay.visible = true
		_time_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_time_tween.tween_property(_time_overlay, "modulate:a", 1.0, 0.22)
	else:
		_time_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		_time_tween.tween_property(_time_overlay, "modulate:a", 0.0, 0.24)
		_time_tween.tween_callback(func() -> void:
			if is_instance_valid(_time_overlay) and not _holding_time:
				_time_overlay.visible = false)


func _build_phone_transcript_bar() -> void:
	_transcript_panel = PanelContainer.new()
	_transcript_panel.name = "PhoneTranscriptBar"
	_transcript_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	_transcript_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_transcript_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_transcript_panel.offset_bottom = -38.0
	_transcript_panel.offset_top = -98.0
	_transcript_panel.offset_left = -360.0
	_transcript_panel.offset_right = 360.0
	_transcript_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_transcript_panel.modulate.a = 0.0
	_transcript_panel.visible = false

	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.04, 0.03, 0.72)
	sb.border_color = Color(0.42, 0.56, 0.34, 0.45)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(4)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 10
	sb.content_margin_bottom = 10
	_transcript_panel.add_theme_stylebox_override("panel", sb)

	_transcript_label = Label.new()
	_transcript_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_transcript_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_transcript_label.add_theme_font_size_override("font_size", 18)
	_transcript_label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.86))
	_transcript_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
	_transcript_label.add_theme_constant_override("outline_size", 3)
	_transcript_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_transcript_panel.add_child(_transcript_label)

	var root_ctrl := get_node_or_null("Root")
	if root_ctrl:
		root_ctrl.add_child(_transcript_panel)
	else:
		add_child(_transcript_panel)


func _on_phone_transcript(text: String) -> void:
	if _transcript_panel == null:
		return
	if _transcript_tween:
		_transcript_tween.kill()
	if text.is_empty():
		_transcript_tween = create_tween().set_ignore_time_scale(true)
		_transcript_tween.tween_property(_transcript_panel, "modulate:a", 0.0, 0.25)
		_transcript_tween.tween_callback(func() -> void:
			if is_instance_valid(_transcript_panel):
				_transcript_panel.visible = false)
	else:
		_transcript_label.text = text
		_transcript_panel.visible = true
		_transcript_tween = create_tween().set_ignore_time_scale(true)
		_transcript_tween.tween_property(_transcript_panel, "modulate:a", 1.0, 0.18)


func _input(_event: InputEvent) -> void:
	# [Tab] / [T] sekarang mengangkat Pager/HT 3D diegetik di tangan pemain (bukan overlay 2D).
	pass


func _on_night(n: int) -> void:
	if n >= Game.SECRET_NIGHT:
		night_label.text = "MALAM 6 • %s" % Game.get_night_date_short(n)
		night_label.add_theme_color_override("font_color", Color(1.0, 0.28, 0.28))
	elif n == Game.MAX_MAIN_NIGHT:
		night_label.text = "MALAM 5 • %s • KONTAK" % Game.get_night_date_short(n)
		night_label.add_theme_color_override("font_color", Color(1.0, 0.36, 0.28))
	else:
		night_label.text = "MALAM %d • %s" % [n, Game.get_night_date_short(n)]
		night_label.add_theme_color_override("font_color", Color(0.92, 0.92, 0.92))
	if _fps_layer:
		_fps_layer.visible = Game.is_fps_night(n)
	_on_hour(Game.hour)


func _on_objective(title: String, time_left: float, active: bool, failed: bool) -> void:
	if objective_label == null:
		return
	if failed:
		objective_label.visible = true
		objective_label.text = "⚠ OBJEKTIF GAGAL — JOKOWI MENGEJAR!"
		objective_label.add_theme_color_override("font_color", Color(1.0, 0.22, 0.22))
	elif active:
		objective_label.visible = true
		var secs := int(ceilf(time_left))
		objective_label.text = "📋 TUGAS: %s (%ds)" % [title, secs]
		if secs <= 10:
			objective_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.28))
		elif secs <= 20:
			objective_label.add_theme_color_override("font_color", Color(1.0, 0.78, 0.28))
		else:
			objective_label.add_theme_color_override("font_color", Color(0.95, 0.92, 0.55))
	else:
		objective_label.visible = false

func _on_hour(h: int) -> void:
	var h_txt := "12 AM" if h == 0 else "%d AM" % h
	time_label.text = h_txt
	if cam_datestamp_label:
		var hh := 12 if h == 0 else h
		cam_datestamp_label.text = "%s  %02d:00 AM  [%s]" % [Game.get_night_date_short(Game.night), hh, Game.get_night_archive_code(Game.night)]


func _on_cam_lens(zoom_amount: float, focus_blur: float) -> void:
	if cam_zoom_label:
		var mult := lerpf(1.0, 1.8, zoom_amount)
		var slots := 7
		var knob := clampi(int(roundf(zoom_amount * float(slots - 1))), 0, slots - 1)
		var bar := ""
		for i in slots:
			bar += "●" if i == knob else "━"
		var af_tag := "  AF.." if focus_blur > 0.16 else "  AF"
		cam_zoom_label.text = "W %s T  %.1fx%s" % [bar, mult, af_tag]
		if zoom_amount > 0.02:
			_zoom_fade = 1.35
			cam_zoom_label.modulate.a = 0.95
	if focus_bracket_l and focus_bracket_r:
		var span := lerpf(36.0, 20.0, zoom_amount) + focus_blur * 7.0
		var alpha := lerpf(0.22, 0.58, zoom_amount)
		focus_bracket_l.offset_left = -span - 10.0
		focus_bracket_l.offset_right = -span + 10.0
		focus_bracket_r.offset_left = span - 10.0
		focus_bracket_r.offset_right = span + 10.0
		focus_bracket_l.modulate.a = alpha
		focus_bracket_r.modulate.a = alpha


func _process(delta: float) -> void:
	if _holding_time:
		if Game.state != Game.S.PLAYING or Game.camera_open or get_tree().paused:
			_set_time_overlay_shown(false)
		elif _time_big_label:
			_time_big_label.text = _format_realtime_clock()
	_cam_sec += delta
	_blink_t += delta
	if _zoom_fade > 0.0 and cam_zoom_label:
		if not (player and player.zoom_amount > 0.02):
			_zoom_fade = maxf(0.0, _zoom_fade - delta)
			cam_zoom_label.modulate.a = clampf(_zoom_fade * 1.4, 0.0, 0.95)
	if cam_rec_dot:
		var period := 0.28 if Game.threat >= 2 else 0.78
		cam_rec_dot.modulate.a = 0.92 if fmod(_blink_t, period * 2.0) < period else 0.16
	if cam_timecode_label:
		var total_s := int(_cam_sec)
		var mm := (total_s / 60) % 60
		var ss := total_s % 60
		var ff := int(fmod(_cam_sec, 1.0) * 25.0)
		var prefix := "ERR ▌▌" if Game.threat >= 2 else "REC ►"
		cam_timecode_label.text = "%s  TC 00:%02d:%02d:%02d" % [prefix, mm, ss, ff]
	_update_fps_hud(delta)

func _on_power(v: float) -> void:
	power_label.text = "DAYA %d%%" % int(ceilf(v))
	power_bar.value = v
	var col := Color(0.32, 0.85, 0.42)
	if v <= 20.0:
		col = Color(0.95, 0.25, 0.22)
	elif v <= 50.0:
		col = Color(0.95, 0.78, 0.2)
	if _power_fill:
		_power_fill.bg_color = col
	power_label.add_theme_color_override("font_color", Color(1.0, 0.35, 0.3) if v < 20.0 else Color(0.92, 0.92, 0.92))

func _on_usage(u: int) -> void:
	var cols := [
		Color(0.3, 0.85, 0.4),
		Color(0.55, 0.85, 0.3),
		Color(0.95, 0.8, 0.2),
		Color(0.95, 0.5, 0.18),
		Color(0.95, 0.2, 0.2),
	]
	for i in usage_boxes.size():
		usage_boxes[i].color = cols[i] if i < u else Color(0.15, 0.16, 0.18, 0.8)

func _on_battery(v: float) -> void:
	battery_label.text = "SENTER %d%%" % int(ceilf(v))
	battery_bar.value = v

func _on_breath(v: float) -> void:
	breath_label.text = "NAPAS %d%%" % int(ceilf(v))
	breath_bar.value = v
	breath_box.visible = Game.is_hidden or v < 98.5
	if _breath_fill:
		_breath_fill.bg_color = Color(0.95, 0.28, 0.25) if v < 30.0 else Color(0.35, 0.82, 0.95)

func _on_gen(cd: float, sab: bool) -> void:
	if Game.power_is_out:
		gen_label.text = "⚡ LISTRIK PADAM — Nyalakan Generator Barat Laut!"
		gen_label.add_theme_color_override("font_color", Color(1.0, 0.28, 0.25))
	elif sab:
		gen_label.text = "⚠ SEKRING BARAT LAUT DISABOTASE — Daya Bocor!"
		gen_label.add_theme_color_override("font_color", Color(1.0, 0.45, 0.2))
	elif cd > 0.0:
		gen_label.text = "⚡ Generator Barat Laut: Dingin (%ds)" % int(ceilf(cd))
		gen_label.add_theme_color_override("font_color", Color(0.9, 0.78, 0.35))
	else:
		gen_label.text = "⚡ Generator Barat Laut: Siap"
		gen_label.add_theme_color_override("font_color", Color(0.62, 0.88, 0.72))

func _on_doors(n: int) -> void:
	doors_label.text = "Pintu tertutup: %d / 8" % n

func _on_threat(level: int) -> void:
	match level:
		0:
			threat_label.text = "● AMAN"
			threat_label.add_theme_color_override("font_color", Color(0.6, 0.9, 0.6))
			if cam_tape_mode:
				cam_tape_mode.text = "[SP] VHS-C 91"
				cam_tape_mode.add_theme_color_override("font_color", Color(0.86, 0.94, 0.84, 0.78))
		1:
			threat_label.text = "▲ WASPADA"
			threat_label.add_theme_color_override("font_color", Color(1.0, 0.85, 0.3))
			if cam_tape_mode:
				cam_tape_mode.text = "[SP] BETACAM TRK"
				cam_tape_mode.add_theme_color_override("font_color", Color(1.0, 0.85, 0.35, 0.92))
		_:
			threat_label.text = "■ DIKEJAR!"
			threat_label.add_theme_color_override("font_color", Color(1.0, 0.3, 0.3))
			if cam_tape_mode:
				cam_tape_mode.text = "[LP] SYNC ERR 91!"
				cam_tape_mode.add_theme_color_override("font_color", Color(1.0, 0.32, 0.28, 1.0))

func _on_hidden(h: bool) -> void:
	hidden_label.text = "◐ BERSEMBUNYI DI LOKER" if h else ""
	bars.visible = h
	breath_box.visible = h or Game.breath < 98.5

func _on_ammo(n: int) -> void:
	ammo_label.text = "" if (n == 0 and not (player and player.has_gun)) else "PELURU: %d" % n

func show_toast(t: String) -> void:
	if t == "":
		return
	toast_label.text = t
	toast_label.modulate.a = 1.0
	if _toast_tween:
		_toast_tween.kill()
	_toast_tween = create_tween()
	_toast_tween.tween_interval(2.8)
	_toast_tween.tween_property(toast_label, "modulate:a", 0.0, 0.6)

func _apply_safe(m: MarginContainer) -> void:
	var apply := func() -> void:
		var safe := Rect2(DisplayServer.get_display_safe_area())
		var win := Rect2(Rect2i(DisplayServer.window_get_position(), DisplayServer.window_get_size()))
		var inner := safe.intersection(win)
		var l := 0
		var t := 0
		var r := 0
		var b := 0
		if win.size.x > 0.0 and win.size.y > 0.0 and inner.size.x > 0.0:
			var k := get_viewport().get_visible_rect().size / win.size
			l = int(maxf(0.0, inner.position.x - win.position.x) * k.x)
			t = int(maxf(0.0, inner.position.y - win.position.y) * k.y)
			r = int(maxf(0.0, win.end.x - inner.end.x) * k.x)
			b = int(maxf(0.0, win.end.y - inner.end.y) * k.y)
		m.add_theme_constant_override("margin_left", 44 + l)
		m.add_theme_constant_override("margin_top", 32 + t)
		m.add_theme_constant_override("margin_right", 44 + r)
		m.add_theme_constant_override("margin_bottom", 32 + b)
	apply.call()
	get_viewport().size_changed.connect(apply)



# ---------- Night 5 (12 Nov 1991) Call of Duty FPS HUD ----------
func _build_night5_fps_hud() -> void:
	_fps_layer = Control.new()
	_fps_layer.name = "Night5FPSHud"
	_fps_layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_fps_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_layer.visible = Game.is_fps_night()
	add_child(_fps_layer)

	# 1. Dynamic Crosshair (4 batang tipis yang menyempit saat ADS / melebar saat tembak)
	var ch_root := Control.new()
	ch_root.name = "Crosshair"
	ch_root.anchor_left = 0.5
	ch_root.anchor_top = 0.5
	ch_root.anchor_right = 0.5
	ch_root.anchor_bottom = 0.5
	ch_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fps_layer.add_child(ch_root)
	_crosshair_lines.clear()
	for i in 4:
		var r := ColorRect.new()
		r.color = Color(0.95, 0.98, 0.90, 0.85)
		r.mouse_filter = Control.MOUSE_FILTER_IGNORE
		ch_root.add_child(r)
		_crosshair_lines.append(r)

	# 2. CoD Hitmarker (X di tengah layar)
	_hitmarker_root = Control.new()
	_hitmarker_root.name = "Hitmarker"
	_hitmarker_root.anchor_left = 0.5
	_hitmarker_root.anchor_top = 0.5
	_hitmarker_root.anchor_right = 0.5
	_hitmarker_root.anchor_bottom = 0.5
	_hitmarker_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hitmarker_root.visible = false
	_fps_layer.add_child(_hitmarker_root)
	var hm_lbl := Label.new()
	hm_lbl.name = "HMText"
	hm_lbl.text = "✕"
	hm_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	hm_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hm_lbl.offset_left = -24.0
	hm_lbl.offset_top = -24.0
	hm_lbl.offset_right = 24.0
	hm_lbl.offset_bottom = 24.0
	hm_lbl.add_theme_font_size_override("font_size", 34)
	hm_lbl.add_theme_color_override("font_color", Color(1.0, 1.0, 1.0, 0.96))
	hm_lbl.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.95))
	hm_lbl.add_theme_constant_override("outline_size", 3)
	_hitmarker_root.add_child(hm_lbl)

	# 3. Boss HP Bar (Atas Tengah)
	_boss_panel = PanelContainer.new()
	_boss_panel.name = "BossHPPanel"
	_boss_panel.anchor_left = 0.5
	_boss_panel.anchor_right = 0.5
	_boss_panel.anchor_top = 0.0
	_boss_panel.anchor_bottom = 0.0
	_boss_panel.offset_left = -260.0
	_boss_panel.offset_right = 260.0
	_boss_panel.offset_top = 126.0
	_boss_panel.offset_bottom = 184.0
	_boss_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bs := StyleBoxFlat.new()
	bs.bg_color = Color(0.05, 0.02, 0.02, 0.78)
	bs.border_color = Color(0.85, 0.22, 0.18, 0.9)
	bs.set_border_width_all(2)
	bs.set_corner_radius_all(4)
	bs.content_margin_left = 14.0
	bs.content_margin_right = 14.0
	bs.content_margin_top = 6.0
	bs.content_margin_bottom = 8.0
	_boss_panel.add_theme_stylebox_override("panel", bs)
	_fps_layer.add_child(_boss_panel)

	var bv := VBoxContainer.new()
	bv.add_theme_constant_override("separation", 4)
	_boss_panel.add_child(bv)

	_boss_label = Label.new()
	_boss_label.text = "PRABOWO • 12 NOVEMBER 1991"
	_boss_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_label.add_theme_font_size_override("font_size", 16)
	_boss_label.add_theme_color_override("font_color", Color(1.0, 0.86, 0.80))
	bv.add_child(_boss_label)

	_boss_bar = ProgressBar.new()
	_boss_bar.custom_minimum_size = Vector2(0.0, 14.0)
	_boss_bar.show_percentage = false
	var bf_bg := StyleBoxFlat.new()
	bf_bg.bg_color = Color(0.14, 0.06, 0.06, 0.9)
	var bf_fill := StyleBoxFlat.new()
	bf_fill.bg_color = Color(0.88, 0.16, 0.14, 0.98)
	_boss_bar.add_theme_stylebox_override("background", bf_bg)
	_boss_bar.add_theme_stylebox_override("fill", bf_fill)
	bv.add_child(_boss_bar)

	# 4. Panel Amunisi Pistol Dinas 1991 (Kanan Bawah)
	_weapon_panel = PanelContainer.new()
	_weapon_panel.name = "WeaponAmmoPanel"
	_weapon_panel.anchor_left = 1.0
	_weapon_panel.anchor_right = 1.0
	_weapon_panel.anchor_top = 1.0
	_weapon_panel.anchor_bottom = 1.0
	_weapon_panel.offset_left = -368.0
	_weapon_panel.offset_right = -36.0
	_weapon_panel.offset_top = -124.0
	_weapon_panel.offset_bottom = -46.0
	_weapon_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var ws := StyleBoxFlat.new()
	ws.bg_color = Color(0.03, 0.04, 0.03, 0.72)
	ws.border_color = Color(0.75, 0.82, 0.65, 0.65)
	ws.set_border_width_all(1)
	ws.set_corner_radius_all(4)
	ws.content_margin_left = 14.0
	ws.content_margin_right = 14.0
	ws.content_margin_top = 8.0
	ws.content_margin_bottom = 8.0
	_weapon_panel.add_theme_stylebox_override("panel", ws)
	_fps_layer.add_child(_weapon_panel)

	var wv := VBoxContainer.new()
	wv.add_theme_constant_override("separation", 2)
	_weapon_panel.add_child(wv)

	_weapon_ammo_label = Label.new()
	_weapon_ammo_label.text = "12 / 36"
	_weapon_ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weapon_ammo_label.add_theme_font_size_override("font_size", 32)
	_weapon_ammo_label.add_theme_color_override("font_color", Color(0.95, 0.96, 0.86))
	wv.add_child(_weapon_ammo_label)

	_weapon_hint_label = Label.new()
	_weapon_hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weapon_hint_label.add_theme_font_size_override("font_size", 15)
	_weapon_hint_label.add_theme_color_override("font_color", Color(0.76, 0.82, 0.72, 0.9))
	wv.add_child(_weapon_hint_label)

	# 5. Peringatan Berlindung ala CoD saat HP kritis
	_low_hp_label = Label.new()
	_low_hp_label.name = "LowHPWarning"
	_low_hp_label.anchor_left = 0.5
	_low_hp_label.anchor_right = 0.5
	_low_hp_label.anchor_top = 0.68
	_low_hp_label.anchor_bottom = 0.68
	_low_hp_label.offset_left = -240.0
	_low_hp_label.offset_right = 240.0
	_low_hp_label.offset_top = -18.0
	_low_hp_label.offset_bottom = 18.0
	_low_hp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_low_hp_label.text = "⚠ TERLUKA PARAH — CARI PERLINDUNGAN UNTUK PULIH!"
	_low_hp_label.add_theme_font_size_override("font_size", 18)
	_low_hp_label.add_theme_color_override("font_color", Color(1.0, 0.25, 0.22))
	_low_hp_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.95))
	_low_hp_label.add_theme_constant_override("outline_size", 3)
	_low_hp_label.visible = false
	_fps_layer.add_child(_low_hp_label)


func _update_fps_hud(delta: float) -> void:
	if _fps_layer == null:
		return
	var show_fps := Game.is_fps_night() and Game.state == Game.S.PLAYING and not Game.camera_open
	_fps_layer.visible = show_fps
	if not show_fps:
		return
	_boss_panel.visible = is_instance_valid(_siege) and _siege.boss_active
	if _pad_hints != Game.using_pad:
		_update_weapon_hint()

	if _hitmarker_timer > 0.0:
		_hitmarker_timer = maxf(0.0, _hitmarker_timer - delta)
		if _hitmarker_root:
			_hitmarker_root.visible = _hitmarker_timer > 0.0
			_hitmarker_root.modulate.a = clampf(_hitmarker_timer / 0.16, 0.0, 1.0)

	_crosshair_spread = maxf(0.0, _crosshair_spread - delta * 26.0)
	var ads := player.zoom_amount if player else 0.0
	var gap := lerpf(10.0, 3.0, ads) + _crosshair_spread
	var len_px := lerpf(10.0, 6.0, ads)
	var thick := 2.0
	if _crosshair_lines.size() == 4:
		var ch_alpha := lerpf(0.85, 0.35, ads)
		for ln in _crosshair_lines:
			ln.modulate.a = 0.0 if Game.is_hidden else ch_alpha
		# Top, Bottom, Left, Right
		_crosshair_lines[0].position = Vector2(-thick * 0.5, -gap - len_px)
		_crosshair_lines[0].size = Vector2(thick, len_px)
		_crosshair_lines[1].position = Vector2(-thick * 0.5, gap)
		_crosshair_lines[1].size = Vector2(thick, len_px)
		_crosshair_lines[2].position = Vector2(-gap - len_px, -thick * 0.5)
		_crosshair_lines[2].size = Vector2(len_px, thick)
		_crosshair_lines[3].position = Vector2(gap, -thick * 0.5)
		_crosshair_lines[3].size = Vector2(len_px, thick)

	if _low_hp_label and _low_hp_label.visible:
		_low_hp_label.modulate.a = 1.0 if Game.reduce_flashing else 0.55 + 0.45 * sin(_blink_t * 7.5)


func _on_boss_hp_changed(hp: float, max_hp: float, active: bool) -> void:
	if _boss_panel:
		_boss_panel.visible = active and is_instance_valid(_siege) and _siege.boss_active
	if _boss_bar:
		_boss_bar.max_value = maxf(1.0, max_hp)
		_boss_bar.value = hp
	if _boss_label:
		_boss_label.text = "PRABOWO • 12 NOV 1991  (%d / %d)" % [int(ceilf(hp)), int(ceilf(max_hp))]


func _on_player_hp_changed(hp: float, _max_hp: float, _damaged: bool) -> void:
	if _low_hp_label:
		_low_hp_label.visible = Game.is_fps_night() and hp > 0.0 and hp < 55.0


func _on_weapon_state_changed(mag: int, _mag_max: int, reserve: int, reloading: bool) -> void:
	if _weapon_ammo_label == null:
		return
	if reloading:
		_weapon_ammo_label.text = "RELOAD..."
		_weapon_ammo_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.30))
	else:
		_weapon_ammo_label.text = "%02d / %02d" % [mag, reserve]
		var col := Color(1.0, 0.28, 0.24) if mag <= 3 else Color(0.95, 0.96, 0.86)
		_weapon_ammo_label.add_theme_color_override("font_color", col)
	_update_weapon_hint()


func _update_weapon_hint() -> void:
	_pad_hints = Game.using_pad
	var reload_key := Game.hint(&"reload")
	if Game.ammo == 0 and Game.ammo_reserve > 0 and not Game.weapon_reloading:
		_weapon_hint_label.text = "MAGAZIN KOSONG  [%s] ISI" % reload_key
	else:
		var controls := "[RT] TEMBAK  [LT] BIDIK" if _pad_hints else "[LMB] TEMBAK  [RMB] BIDIK"
		_weapon_hint_label.text = "%s  [%s] ISI" % [controls, reload_key]


func _on_hitmarker(is_kill: bool) -> void:
	_hitmarker_timer = 0.24 if is_kill else 0.16
	_crosshair_spread = minf(_crosshair_spread + 6.0, 14.0)
	if _hitmarker_root:
		_hitmarker_root.visible = true
		var hm := _hitmarker_root.get_node_or_null("HMText") as Label
		if hm:
			hm.add_theme_color_override("font_color", Color(1.0, 0.22, 0.20) if is_kill else Color(1.0, 1.0, 1.0))
