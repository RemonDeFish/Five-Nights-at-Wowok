extends Node3D
class_name OfficeSiege
## Night 5 Free-Roaming Hide & Seek controller.
## Scatters Rusdi soldiers across the building's rooms & corridors. They hide and roam freely,
## emitting periodic spatial idle voice cues (buss_idle / buss_idle1) for the player to hunt.
## Eliminating all soldiers triggers Boss Prabowo's final pursuit.

const TOTAL_TROOPS := 10

var soldiers: Array[SiegeSoldier] = []
var troops_left := TOTAL_TROOPS
var total_troops := TOTAL_TROOPS
var boss_active := false
var boss_started_at := 0.0
var post_position: Vector3
var locker_position: Vector3
var _world: World
var _patrol_points: Array[Vector3] = []
var _spawned := false


func setup(world: World) -> void:
	_world = world
	troops_left = TOTAL_TROOPS
	total_troops = TOTAL_TROOPS
	boss_active = false
	post_position = world.get_node("NavWaypoints/WP_Sekuriti_Center").global_position
	locker_position = world.get_node("NavWaypoints/WP_Sekuriti_Locker").global_position
	_collect_patrol_points()
	if not Game.noise_made.is_connected(_on_noise):
		Game.noise_made.connect(_on_noise)
	_spawn_hide_and_seek_troops.call_deferred()


func _collect_patrol_points() -> void:
	_patrol_points.clear()
	var nw := _world.get_node_or_null("NavWaypoints")
	if nw:
		for ch in nw.get_children():
			if ch is Node3D:
				var pos := (ch as Node3D).global_position
				# Skip points right inside the player's starting office so they don't spawn on top of the player.
				if pos.distance_to(_world.player.global_position) >= 8.5:
					_patrol_points.append(pos)
	if _patrol_points.is_empty():
		for pid in _world.patrol_ids:
			var p := _world.nav.get_point_position(pid)
			if p.distance_to(_world.player.global_position) >= 8.5:
				_patrol_points.append(p)


func _spawn_hide_and_seek_troops() -> void:
	if _spawned or not is_instance_valid(_world):
		return
	_spawned = true
	var candidates: Array[Vector3] = _patrol_points.duplicate()
	candidates.shuffle()
	for i in TOTAL_TROOPS:
		var pos: Vector3 = candidates[i % candidates.size()] if not candidates.is_empty() else _world.player.global_position + Vector3(-12.0, 0.0, -8.0)
		var soldier := SiegeSoldier.new()
		soldier.name = "RoamSoldier_%d" % (i + 1)
		add_child(soldier)
		# Half start hiding in corners/rooms, half start roaming corridors.
		soldier.deploy_roam(_world, pos, _patrol_points, i % 2 == 1)
		soldier.fallen.connect(_on_fallen)
		soldiers.append(soldier)


func _physics_process(delta: float) -> void:
	if Game.state != Game.S.PLAYING or boss_active:
		return
	for soldier in soldiers:
		if is_instance_valid(soldier):
			soldier.advance(delta, _world.player)


func _on_noise(pos: Vector3, radius: float) -> void:
	if Game.state != Game.S.PLAYING or boss_active or radius < 20.0:
		return
	for soldier in soldiers:
		if is_instance_valid(soldier):
			soldier.alert_to(pos)


func _on_fallen(soldier: SiegeSoldier) -> void:
	soldiers.erase(soldier)
	troops_left = maxi(0, troops_left - 1)
	if troops_left == 0 and not boss_active:
		boss_active = true
		boss_started_at = Game.elapsed
		_world.enemy.assault_office()
		_world._play_nearest_pa_siren()
		Game.toast.emit("SEMUA TENTARA TUMBANG! PRABOWO MEMBURUMU!")
