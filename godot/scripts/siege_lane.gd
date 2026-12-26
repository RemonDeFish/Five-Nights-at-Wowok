extends Node3D
class_name SiegeLane
## A shutter sign is shared by every soldier on this approach.

const TARGET_COLOR := Color(1.0, 0.06, 0.025)

var inward: Vector3
var _alarm := OmniLight3D.new()
var _lens := StandardMaterial3D.new()
var _cue := AudioStreamPlayer3D.new()
var _sign := Node3D.new()
var _hits := 0


func setup(title: String, direction: Vector3, top: float) -> void:
	inward = direction
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color("363d41")
	steel.metallic = 0.68
	steel.roughness = 0.48
	_lens.emission_enabled = true
	_lens.emission = TARGET_COLOR
	_lens.albedo_color = Color("661711")
	var rise := top - position.y
	# Local alarm and stencilled sign on the office side of the shutter.
	add_child(_sign)
	_sign.global_position = global_position + inward * 0.36 + Vector3.UP * (rise + 0.45)
	_sign.look_at(_sign.global_position - inward)
	_box(_sign, Vector3.ZERO, Vector3(2.04, 0.39, 0.08), steel)
	_box(_sign, Vector3(0, -0.18, 0.055), Vector3(2.04, 0.045, 0.04), _lens)
	var label := Label3D.new()
	label.text = title
	label.font_size = 60
	label.pixel_size = 0.0038
	label.position.z = 0.05
	label.modulate = Color("ffe3a0")
	_sign.add_child(label)
	_sign.add_child(_alarm)
	_alarm.position = Vector3(0, -0.46, 0.28)
	_alarm.omni_range = 4.8
	_alarm.light_color = TARGET_COLOR
	_alarm.light_energy = 0.0
	_cue.bus = &"SFX"
	_cue.stream = preload("res://assets/audio/sfx/alert_cue.mp3")
	_cue.unit_size = 10
	_cue.volume_db = -7
	_cue.max_distance = 32
	add_child(_cue)
	set_alert(false)


func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)


func set_alert(active: bool, targets_post := false) -> void:
	_lens.emission_energy_multiplier = 3.4 if active else 0.1
	_alarm.light_color = TARGET_COLOR if active else Color("87baca")
	_alarm.light_energy = 3.0 if active else 0.85
	if active:
		_cue.pitch_scale = 0.82 if targets_post else 1.25
		_cue.play()


func rattle_mount() -> void:
	_hits += 1
	var side := 1.0 if position.x < 17 else -1.0
	var tilt := side * minf(0.21, _hits * 0.034)
	var tw := create_tween().set_trans(Tween.TRANS_SINE)
	tw.tween_property(_sign, "rotation:z", tilt + side * 0.055, 0.085)
	tw.tween_property(_sign, "rotation:z", tilt, 0.34)
