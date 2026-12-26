extends CharacterBody3D
class_name SiegeSoldier
## Night 5 Free-Roaming Hide & Seek soldier.
## Patrols and hides across the building, emitting periodic spatial idle voice cues
## (buss_idle / buss_idle1) so the player can hunt them down by sound, and engages
## with sloppy crotch-aim bursts on line of sight.

signal fallen(soldier: SiegeSoldier)

enum Mode { ROAM, HIDE, AIM, BURST, RECOVER, DOWN }

const MODEL := preload("res://assets/models/infantry_beret.glb")
const PISTOL := preload("res://assets/models/pistol_dinas.glb")
const HIT_VOICES: Array[AudioStream] = [
	preload("res://assets/audio/buss1.mp3"),
	preload("res://assets/audio/buss2.mp3"),
	preload("res://assets/audio/buss3.mp3"),
]
const IDLE_VOICES: Array[AudioStream] = [
	preload("res://assets/audio/buss_idle.mp3"),
	preload("res://assets/audio/buss_idle1.mp3"),
]
const ROUND_INTERVAL := 0.20
const SIGHT_RANGE := 18.0
const ROAM_SPEED := 2.85

var mode := Mode.HIDE
var remaining := 0.0
var _world: World
var _patrol_points: Array[Vector3] = []
var _path: PackedVector3Array = PackedVector3Array()
var _path_idx := 0
var _los_cd := 0.0
var _idle_cd := 4.0
var _rounds := 0
var _aim: Vector3
var _wounded := false
var _stride := 0.0
var _model: Node3D
var _pistol: Node3D
var _anim: AnimationPlayer
var _skel: Skeleton3D
var _head_bone := -1
var _shot: AudioStreamPlayer3D
var _step: AudioStreamPlayer3D
var _hit_voice: AudioStreamPlayer3D
var _idle_voice: AudioStreamPlayer3D


func _ready() -> void:
	collision_layer = 4
	collision_mask = 1
	var col := CollisionShape3D.new()
	var shape := CapsuleShape3D.new()
	shape.radius = 0.31
	shape.height = 1.85
	col.shape = shape
	col.position.y = 0.925
	add_child(col)
	_model = MODEL.instantiate()
	add_child(_model)
	_skel = _model.find_child("Skeleton3D", true, false) as Skeleton3D
	if _skel:
		_head_bone = _skel.find_bone("Head")
		var hand_attach := BoneAttachment3D.new()
		hand_attach.name = "RightHandPistol"
		hand_attach.bone_name = "Hand.R"
		_skel.add_child(hand_attach)
		_pistol = PISTOL.instantiate()
		hand_attach.add_child(_pistol)
	_anim = _model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	if _anim:
		for clip in [&"Walk", &"Aim"]:
			if _anim.has_animation(clip):
				_anim.get_animation(clip).loop_mode = Animation.LOOP_LINEAR
		for clip in [&"Shoot", &"Fall"]:
			if _anim.has_animation(clip):
				_anim.get_animation(clip).loop_mode = Animation.LOOP_NONE
		if _anim.has_animation(&"Aim"):
			_anim.play(&"Aim")
	_shot = _sound(preload("res://assets/audio/desert-eagle-cs.mp3"), -13, 10.0, 32.0)
	_shot.max_polyphony = 3
	_step = _sound(preload("res://assets/audio/footstep-1.mp3"), -7, 8.0, 26.0)
	_hit_voice = _sound(HIT_VOICES[0], -2, 12.0, 36.0)
	_hit_voice.max_polyphony = 2
	_idle_voice = _sound(IDLE_VOICES[0], -1.5, 14.0, 44.0)


func _sound(stream: AudioStream, db: float, unit_sz := 10.0, max_dist := 32.0) -> AudioStreamPlayer3D:
	var sound := AudioStreamPlayer3D.new()
	sound.bus = &"SFX"
	sound.stream = stream
	sound.unit_size = unit_sz
	sound.max_distance = max_dist
	sound.volume_db = db
	add_child(sound)
	return sound


func deploy_roam(world: World, spawn_pos: Vector3, patrol_points: Array[Vector3], start_roaming: bool) -> void:
	_world = world
	_patrol_points = patrol_points
	global_position = Vector3(spawn_pos.x, 0.05, spawn_pos.z)
	rotation.y = randf_range(-PI, PI)
	_idle_cd = randf_range(2.5, 9.5)
	_los_cd = randf_range(0.05, 0.25)
	if start_roaming:
		_start_roam()
	else:
		mode = Mode.HIDE
		remaining = randf_range(3.5, 8.5)


func alert_to(pos: Vector3) -> void:
	if mode == Mode.DOWN or mode == Mode.AIM or mode == Mode.BURST:
		return
	if global_position.distance_to(pos) > 22.0:
		return
	_set_destination(pos)
	mode = Mode.ROAM
	remaining = 8.0


func _start_roam() -> void:
	mode = Mode.ROAM
	remaining = randf_range(7.0, 14.0)
	if _patrol_points.is_empty():
		return
	var pick := _patrol_points[randi() % _patrol_points.size()]
	for _try in 4:
		if pick.distance_to(global_position) >= 6.0:
			break
		pick = _patrol_points[randi() % _patrol_points.size()]
	_set_destination(pick)


func _set_destination(target: Vector3) -> void:
	if _world and is_instance_valid(_world):
		_path = _world.find_smooth_path(global_position, target)
	else:
		_path = PackedVector3Array([target])
	_path_idx = 0


func advance(delta: float, player: Player) -> void:
	if mode == Mode.DOWN:
		return
	remaining -= delta
	_tick_idle_voice(delta)

	var sees_player := false
	_los_cd -= delta
	if _los_cd <= 0.0 or mode == Mode.AIM or mode == Mode.BURST:
		_los_cd = 0.16
		sees_player = _can_see_player(player)

	if sees_player:
		_aim = player.global_position + Vector3.UP * (0.82 if player.crouching else 1.22)

	var walking := false
	match mode:
		Mode.HIDE:
			velocity = Vector3.DOWN * 2.0
			move_and_slide()
			if sees_player:
				mode = Mode.AIM
				remaining = 0.72
			elif remaining <= 0.0:
				_start_roam()
		Mode.ROAM:
			if sees_player:
				velocity = Vector3.ZERO
				mode = Mode.AIM
				remaining = 0.65
			else:
				walking = _follow_path(delta)
				if not walking or remaining <= 0.0:
					mode = Mode.HIDE
					remaining = randf_range(3.5, 8.5)
		Mode.AIM:
			velocity = Vector3.DOWN * 2.0
			move_and_slide()
			if not sees_player and remaining < 0.35:
				_set_destination(player.global_position)
				mode = Mode.ROAM
				remaining = 6.0
			elif remaining <= 0.0:
				mode = Mode.BURST
				_rounds = 3
		Mode.BURST:
			velocity = Vector3.DOWN * 2.0
			move_and_slide()
			if remaining <= 0.0:
				_fire()
				_rounds -= 1
				remaining += ROUND_INTERVAL
				if _rounds <= 0:
					mode = Mode.RECOVER
					remaining = 1.25
		Mode.RECOVER:
			velocity = Vector3.DOWN * 2.0
			move_and_slide()
			if remaining <= 0.0:
				if sees_player:
					mode = Mode.AIM
					remaining = 0.75
				else:
					_start_roam()

	_pose(delta, walking, sees_player or mode == Mode.AIM or mode == Mode.BURST)


func _tick_idle_voice(delta: float) -> void:
	if not _idle_voice or IDLE_VOICES.is_empty():
		return
	if mode == Mode.AIM or mode == Mode.BURST:
		return
	_idle_cd -= delta
	if _idle_cd <= 0.0:
		_idle_cd = randf_range(6.5, 14.0)
		if not _idle_voice.playing and (not _hit_voice or not _hit_voice.playing):
			_idle_voice.stream = IDLE_VOICES[randi() % IDLE_VOICES.size()]
			_idle_voice.pitch_scale = randf_range(0.94, 1.06)
			_idle_voice.play()


func _can_see_player(player: Player) -> bool:
	if not is_instance_valid(player) or Game.is_hidden or Game.state != Game.S.PLAYING:
		return false
	var eye := global_position + Vector3.UP * 1.55
	var target := player.global_position + Vector3.UP * (0.95 if player.crouching else 1.45)
	if eye.distance_to(target) > SIGHT_RANGE:
		return false
	var space := get_world_3d().direct_space_state
	if space == null:
		return false
	var q := PhysicsRayQueryParameters3D.create(eye, target, 1, [get_rid()])
	return space.intersect_ray(q).is_empty()


func _follow_path(delta: float) -> bool:
	if _path.is_empty() or _path_idx >= _path.size():
		return false
	while _path_idx < _path.size():
		var wp := _path[_path_idx]
		var to_wp := Vector3(wp.x - global_position.x, 0.0, wp.z - global_position.z)
		if to_wp.length() <= 0.55:
			_path_idx += 1
			continue
		var speed := minf(ROAM_SPEED, to_wp.length() / maxf(delta, 0.001))
		velocity = to_wp.normalized() * speed + Vector3.DOWN * 2.0
		move_and_slide()
		return true
	return false


func _pose(delta: float, walking: bool, face_target: bool) -> void:
	var heading := Vector3.ZERO
	if walking:
		heading = Vector3(velocity.x, 0.0, velocity.z)
	elif face_target:
		heading = _aim - (global_position + Vector3.UP * 1.2)
		heading.y = 0.0
	if heading.length_squared() > 0.001:
		rotation.y = lerp_angle(rotation.y, atan2(-heading.x, -heading.z), minf(1.0, delta * 12.0))
	if walking:
		var prev := _stride
		_stride += get_position_delta().length() * 4.2
		if floori(prev / PI) != floori(_stride / PI):
			_step.pitch_scale = randf_range(0.95, 1.2)
			_step.play()
	if _anim:
		if walking:
			if _anim.current_animation != &"Walk":
				_anim.play(&"Walk", 0.14)
		else:
			if _anim.current_animation != &"Shoot" and _anim.current_animation != &"Aim":
				_anim.play(&"Aim", 0.14)


func _fire() -> void:
	var bullet := EnemyBullet.new()
	get_parent().add_child(bullet)
	bullet.damage = 20.0
	bullet.source = &"siege"
	var start := to_global(Vector3(0.06, 1.18, -0.22))
	var spread := Vector3(randf_range(-0.16, 0.16), randf_range(-0.12, 0.12), randf_range(-0.16, 0.16))
	bullet.setup(start, _aim + spread - start, get_rid())
	_shot.pitch_scale = randf_range(1.19, 1.32)
	_shot.play()
	if _anim and _anim.has_animation(&"Shoot"):
		_anim.play(&"Shoot", 0.04)
		_anim.seek(0.0, true)


func _head_world_y() -> float:
	if _skel and _head_bone >= 0:
		return (_skel.global_transform * _skel.get_bone_global_pose(_head_bone).origin).y
	return global_position.y + 1.50


func take_shot(point: Vector3) -> void:
	if mode == Mode.DOWN:
		return
	if _idle_voice and _idle_voice.playing:
		_idle_voice.stop()
	if _hit_voice and not HIT_VOICES.is_empty():
		_hit_voice.stream = HIT_VOICES[randi() % HIT_VOICES.size()]
		_hit_voice.pitch_scale = randf_range(0.95, 1.06)
		_hit_voice.play()
	var headshot := point.y >= _head_world_y() + 0.03
	Game.hitmarker_triggered.emit(headshot or _wounded)
	if not headshot and not _wounded:
		_wounded = true
		mode = Mode.RECOVER
		remaining = 0.55
		return
	mode = Mode.DOWN
	collision_layer = 0
	velocity = Vector3.ZERO
	fallen.emit(self)
	if _anim and _anim.has_animation(&"Fall"):
		_anim.play(&"Fall", 0.08)
	var cleanup := create_tween()
	cleanup.tween_interval(3.48)
	cleanup.tween_callback(queue_free)
