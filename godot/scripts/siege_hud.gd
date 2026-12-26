extends Control
## Night 5 Free-Roaming Hide & Seek HUD.

const INK := Color("091013e6")
const PALE := Color("d3e2d8")
const READY := Color("84e6bd")
const ALERT := Color("ffb348")
const DANGER := Color("ff6042")

var siege: OfficeSiege
var _refresh := 0.0


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_refresh -= delta
	if _refresh <= 0.0:
		_refresh = 0.05
		queue_redraw()


func _draw() -> void:
	if not is_instance_valid(siege) or Game.state != Game.S.PLAYING:
		return
	var font := get_theme_default_font()

	if not siege.boss_active:
		var center := Vector2(size.x * 0.5 - 260, 34)
		var line := "HIDE & SEEK MALAM 5   /   SISA %d/%d TENTARA" % [siege.troops_left, siege.total_troops]
		draw_rect(Rect2(center, Vector2(520, 62)), INK)
		draw_rect(Rect2(center, Vector2(4, 62)), ALERT)
		draw_string(font, center + Vector2(0, 26), line, HORIZONTAL_ALIGNMENT_CENTER, 520, 20, ALERT)
		draw_string(font, center + Vector2(0, 50), "IKUTI SUARA MEREKA DI GEDUNG   /   [%s] CCTV" % Game.hint(&"camera_toggle"), HORIZONTAL_ALIGNMENT_CENTER, 520, 15, PALE)

	var pos := Vector2(36, size.y - 114)
	draw_rect(Rect2(pos, Vector2(332, 68)), INK)
	var minutes := int(Game.elapsed * 360.0 / Game.NIGHT_LENGTH)
	var clock := "%02d:%02d" % [12 if minutes < 60 else minutes / 60, minutes % 60]
	draw_string(font, pos + Vector2(16, 25), "MALAM 5  %s   DAYA %3d%%" % [clock, ceili(Game.power)], HORIZONTAL_ALIGNMENT_LEFT, -1, 19, PALE)
	var hp := ceili(Game.player_hp)
	var hp_col := DANGER if hp <= 35 else READY
	draw_string(font, pos + Vector2(16, 52), "HP %3d" % hp, HORIZONTAL_ALIGNMENT_LEFT, -1, 18, hp_col)
	draw_rect(Rect2(pos + Vector2(112, 40), Vector2(200, 9)), Color("343b3b"))
	draw_rect(Rect2(pos + Vector2(112, 40), Vector2(hp * 2, 9)), hp_col)

	var hint := ""
	if Game.elapsed < 10.0 and not siege.boss_active:
		hint = "Jelajahi gedung dan cari semua tentara dari suara mereka."
	elif siege.boss_active and Game.elapsed - siege.boss_started_at < 5.0:
		hint = "SEMUA TENTARA HABIS  /  PRABOWO MEMBURUMU!"
	if not hint.is_empty():
		draw_string_outline(font, Vector2(0, size.y - 80), hint, HORIZONTAL_ALIGNMENT_CENTER, size.x, 23, 7, Color.BLACK)
		draw_string(font, Vector2(0, size.y - 80), hint, HORIZONTAL_ALIGNMENT_CENTER, size.x, 23, ALERT)
