extends Node3D
class_name EnemyBullet
## Peluru fisik pasukan dan pistol Prabowo pada Night 5 (12 November 1991).
## Bergerak melesat di udara agar bisa di-dodge ke samping atau ditahan tembok/pilar/pintu.

const SPEED := 24.5
const DAMAGE := 34.0
const MAX_LIFE := 3.0

var dir := Vector3.FORWARD
var shooter_pos := Vector3.ZERO
var damage := DAMAGE
var source: StringName = &"wowok"
var _life := MAX_LIFE
var _exclude_rids: Array[RID] = []


func setup(start_pos: Vector3, target_dir: Vector3, shooter_rid: RID) -> void:
	global_position = start_pos
	dir = target_dir.normalized()
	shooter_pos = start_pos
	_exclude_rids = [shooter_rid]
	look_at(start_pos + dir, Vector3.UP)


func _ready() -> void:
	var tracer := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(0.035, 0.035, 0.72)
	tracer.mesh = bm
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.72, 0.24, 1.0)
	tracer.material_override = mat
	add_child(tracer)

	if Game.reduce_flashing:
		return
	var glow := OmniLight3D.new()
	glow.light_color = Color(1.0, 0.65, 0.22)
	glow.light_energy = 1.8
	glow.omni_range = 3.2
	glow.shadow_enabled = false
	add_child(glow)


func _physics_process(delta: float) -> void:
	if Game.state != Game.S.PLAYING:
		queue_free()
		return
	_life -= delta
	if _life <= 0.0:
		queue_free()
		return
	var step := dir * SPEED * delta
	var next_pos := global_position + step
	var space := get_world_3d().direct_space_state
	# Layer 1 (world/dinding/pintu tertutup = bit 1) + Layer 4 (player = bit 8)
	var q := PhysicsRayQueryParameters3D.create(global_position, next_pos, 1 | 8, _exclude_rids)
	var hit := space.intersect_ray(q)
	if hit:
		if hit.collider is Player:
			if not Game.is_hidden:
				Game.damage_player(damage, shooter_pos, source)
		else:
			Game.round_impact.emit(hit.collider, hit.position, hit.normal, true)
			if not Game.reduce_flashing:
				_spawn_impact_spark(hit.position)
		queue_free()
		return
	global_position = next_pos


func _spawn_impact_spark(pos: Vector3) -> void:
	var parent := get_parent()
	if parent == null:
		return
	var spark := OmniLight3D.new()
	spark.light_color = Color(1.0, 0.72, 0.30)
	spark.light_energy = 3.2
	spark.omni_range = 2.6
	spark.shadow_enabled = false
	parent.add_child(spark)
	spark.global_position = pos
	var tw := spark.create_tween()
	tw.tween_property(spark, "light_energy", 0.0, 0.10)
	tw.tween_callback(spark.queue_free)
