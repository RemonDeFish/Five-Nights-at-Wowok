extends Node
## godot --headless --path godot --fixed-fps 60 res://tests/test_office_siege.tscn

var failures := 0
var main: Node


func _ready() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if ok:
		print("  PASS ", message)
	else:
		failures += 1
		push_error("FAIL " + message)


func _ticks(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _run() -> void:
	var game := Game
	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	main.start_night(5)
	await _ticks(6)
	var world: World = main.world
	var siege := world.siege
	var p := world.player
	var boss := world.enemy

	_check(siege != null and siege.soldiers.size() == OfficeSiege.TOTAL_TROOPS, "all free-roaming hide-and-seek soldiers spawned")
	_check(siege.troops_left == OfficeSiege.TOTAL_TROOPS, "troops_left matches spawned squad")
	_check(boss.visible and boss.st == Enemy.St.PERIMETER and not boss.get_collision_layer_value(3), "boss patrols until all roaming troops are down")

	# Verify soldiers are spread out away from the player's starting office
	var min_dist := INF
	for s in siege.soldiers:
		min_dist = minf(min_dist, s.global_position.distance_to(p.global_position))
	_check(min_dist >= 8.0, "soldiers spawn spread across building away from player start")

	# Verify skeletal rig, animations, pistol BoneAttachment3D, and idle/hit voice streams
	var first := siege.soldiers[0]
	_check(first._skel != null and first._head_bone >= 0, "infantry head follows the skeleton for hit detection")
	_check(first._pistol != null and first._pistol.get_parent() is BoneAttachment3D, "pistol_dinas attached to Hand.R BoneAttachment3D")
	for clip in [&"Walk", &"Aim", &"Shoot", &"Fall"]:
		_check(first._anim != null and first._anim.has_animation(clip), "infantry animation imported: %s" % clip)

	# Verify idle voice cues (buss_idle / buss_idle1) trigger periodically
	first._idle_cd = 0.05
	await _ticks(8)
	_check(first._idle_voice != null and first._idle_voice.playing, "roaming soldier emits spatial buss_idle cue")

	# Verify roaming movement actually moves a roaming soldier across the building
	var roamer: SiegeSoldier = null
	for s in siege.soldiers:
		if s.mode == SiegeSoldier.Mode.ROAM:
			roamer = s
			break
	_check(roamer != null, "at least one soldier starts in free-roam mode")
	if roamer:
		var start_pos := roamer.global_position
		await _ticks(35)
		_check(roamer.global_position.distance_to(start_pos) > 0.3, "roaming soldier navigates freely across corridors")

	# Verify body shot stagger + buss1/2/3 hit SFX + second body shot down
	var target := siege.soldiers[0]
	target.take_shot(target.global_position + Vector3.UP * 1.15)
	_check(target._wounded and target.mode == SiegeSoldier.Mode.RECOVER, "first body shot staggers soldier")
	_check(target._hit_voice != null and target._hit_voice.playing, "soldier plays buss1-3 voice cue when shot")
	target.take_shot(target.global_position + Vector3.UP * 1.15)
	_check(target.mode == SiegeSoldier.Mode.DOWN and siege.troops_left == OfficeSiege.TOTAL_TROOPS - 1, "second body shot downs soldier")

	# Verify single headshot kills remaining soldiers and triggers Boss Prabowo pursuit
	while not siege.soldiers.is_empty():
		var s := siege.soldiers[0]
		s.take_shot(Vector3(s.global_position.x, s._head_world_y() + 0.08, s.global_position.z))
	_check(siege.troops_left == 0 and siege.boss_active, "clearing all roaming troops activates boss pursuit")
	await _ticks(2)
	_check(boss.get_collision_layer_value(3) and main.hud._boss_panel.visible, "boss target and HP bar enabled after hide-and-seek clear")

	# Verify Night 6 resets cleanly without siege
	main.start_night(6)
	await _ticks(4)
	_check(main.world.siege == null and not main.hud._fps_layer.visible, "no hide-and-seek siege or FPS HUD on Night 6")

	_finish()


func _finish() -> void:
	print("Office siege failures = ", failures)
	if is_instance_valid(main):
		main.queue_free()
	get_tree().quit(0 if failures == 0 else 1)
