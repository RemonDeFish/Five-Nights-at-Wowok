extends Node3D
class_name SiegeDamage
## Physical cover and cosmetic battle damage, owned by one attempt.

const DESK := preload("res://assets/models/office_desk.glb")
const SCAR_LIMIT := 96

var _scars: Array[MeshInstance3D] = []
var _cracks: MeshInstance3D
var _dent: ImmediateMesh
var _metal := AudioStreamPlayer3D.new()
var _sparks := AudioStreamPlayer3D.new()
var _fractures: Array[int] = [0, 0]


func _ready() -> void:
	# Tip the desktop toward the incoming fire. The top edge stops rounds at crouch height.
	_barricade(Vector3(22.6, 0.64, 20.25), 1.42)
	_barricade(Vector3(28.7, 0.64, 17.65), -0.16)
	# Emergency lighting stays up through a building outage.
	_work_light(Vector3(20.5, 3.4, 18.4), Color("8dc8e4"), 3.2, 7.6)
	_work_light(Vector3(25.0, 2.8, 21.5), Color("edb164"), 2.3, 6.2)
	_work_light(Vector3(27.6, 2.8, 15.6), Color("79afc5"), 1.8, 5.4)
	_scatter_files()
	_metal.stream = preload("res://assets/audio/sfx/door_metal_slam.mp3")
	_sparks.stream = preload("res://assets/audio/sfx/electric_spark.mp3")
	for s in [_metal, _sparks]:
		s.bus = &"SFX"
		s.unit_size = 10
		s.max_distance = 32
		add_child(s)
	_dent = _begin_mesh()
	var center := Color("0a0704")
	for i in 13:
		var angle := TAU * i / 13.0
		var a := Vector3(cos(angle), sin(angle), 0)
		var b := a.rotated(Vector3.BACK, TAU / 13.0)
		_triangle(_dent, Vector3.ZERO, a * 0.063, b * 0.063, center)
		_triangle(_dent, a * 0.063, b * 0.063, a * randf_range(0.08, 0.145), Color("9d8265"))
	_dent.surface_end()


func _work_light(pos: Vector3, color: Color, energy: float, radius: float) -> void:
	var light := OmniLight3D.new()
	light.position = pos
	light.light_color = color
	light.light_energy = energy
	light.omni_range = radius
	light.omni_attenuation = 0.7
	light.light_specular = 0.38
	add_child(light)


func _scatter_files() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 1991
	var pages := _begin_mesh()
	for i in 37:
		var center := Vector3(22.2, 0.012 + i * 0.0003, 19.8) if i < 24 else Vector3(27.8, 0.013, 17.5)
		center += Vector3(rng.randf_range(-2.4, 2.4), 0, rng.randf_range(-1.75, 1.75))
		var width := Vector3.RIGHT.rotated(Vector3.UP, rng.randf_range(-PI, PI)) * 0.21
		var length := width.rotated(Vector3.UP, PI / 2) * 1.42
		var paper := Color("938777").darkened(rng.randf_range(0.1, 0.6))
		_triangle(pages, center, center + width, center + length, paper)
		_triangle(pages, center + width, center + length, center + width + length, paper)
	pages.surface_end()
	_place(pages, self)


func _barricade(pos: Vector3, yaw: float) -> void:
	var cover := StaticBody3D.new()
	cover.name = "Barricade"
	cover.position = pos
	cover.rotation.y = yaw
	add_child(cover, true)
	var desk := DESK.instantiate() as Node3D
	desk.rotation.x = -PI / 2
	desk.scale = Vector3(1.44, 1.0, 1.52)
	desk.position.z = 0.46
	cover.add_child(desk)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.62, 1.28, 0.92)
	col.shape = box
	cover.add_child(col)


func _begin_mesh() -> ImmediateMesh:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.vertex_color_use_as_albedo = true
	var mesh := ImmediateMesh.new()
	mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, mat)
	return mesh


func _triangle(mesh: ImmediateMesh, a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	mesh.surface_set_color(color)
	mesh.surface_add_vertex(a)
	mesh.surface_add_vertex(b)
	mesh.surface_add_vertex(c)


func _place(mesh: ImmediateMesh, parent: Node3D) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi


func scar(surface: Node3D, point: Vector3, normal: Vector3) -> void:
	if normal.is_zero_approx():
		return
	if _scars.size() >= SCAR_LIMIT:
		var old: MeshInstance3D = _scars.pop_front()
		if is_instance_valid(old):
			old.queue_free()
	var mi := _place(_dent, surface)
	mi.global_position = point + normal * randf_range(0.005, 0.012)
	mi.look_at(point, Vector3.RIGHT if absf(normal.y) > 0.95 else Vector3.UP)
	mi.rotate_object_local(Vector3.BACK, randf() * TAU)
	mi.scale = Vector3.ONE * randf_range(0.55, 1.15)
	_scars.append(mi)


func chip_frame(door: Interactable, inward: Vector3) -> void:
	# Each sustained burst knocks a little more plaster off the inside of the jamb.
	var lane := door.door_id
	if _fractures[lane] >= 7:
		return
	var along_wall := Vector3.FORWARD if lane == 0 else Vector3.RIGHT
	var offset := 1.65 + randf_range(0.0, 0.85)
	var center := door.global_position + along_wall * offset + Vector3.UP * (0.25 + 0.21 * _fractures[lane])
	var ray := PhysicsRayQueryParameters3D.create(center + inward, center, 1)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	if hit.is_empty():
		return
	_fractures[lane] += 1
	var point: Vector3 = hit.position + inward * 0.008
	var cracks := _begin_mesh()
	for i in 9:
		var direction := Vector3.UP.rotated(inward, TAU * i / 9.0)
		var next := direction.rotated(inward, TAU / 9.0)
		var tip := direction * randf_range(0.14, 0.36)
		_triangle(cracks, Vector3.ZERO, direction * 0.105, next * 0.105, Color("090706"))
		_triangle(cracks, direction * 0.105, next * 0.105, tip, Color("3e3125").darkened(randf() * 0.72))
		_triangle(cracks, direction * 0.11, direction * 0.11 + next * 0.018, tip * 1.55, Color("0b0908"))
	cracks.surface_end()
	_place(cracks, self).global_position = point
	_burst(point, 10, Color("968778"), Vector3(0.06, 0.04, 0.04))


func sparks(point: Vector3) -> void:
	_sparks.global_position = point
	_sparks.pitch_scale = randf_range(0.72, 1.18)
	_sparks.play()
	if not Game.reduce_flashing:
		_burst(point, 12, Color("ffb95a"), Vector3(0.022, 0.07, 0.022))


func _burst(point: Vector3, count: int, color: Color, size: Vector3) -> void:
	var fx := CPUParticles3D.new()
	fx.emitting = false
	fx.one_shot = true
	fx.amount = count
	fx.lifetime = 0.65
	fx.explosiveness = 1
	fx.direction = Vector3.UP
	fx.spread = 95
	fx.gravity = Vector3.DOWN * 14.0
	fx.initial_velocity_min = 1
	fx.initial_velocity_max = 4
	fx.angular_velocity_max = 560
	fx.scale_amount_min = 0.35
	var chip := BoxMesh.new()
	chip.size = size
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	chip.material = mat
	fx.mesh = chip
	add_child(fx)
	fx.global_position = point
	fx.finished.connect(fx.queue_free)
	fx.emitting = true


func crack_glass(glass: StaticBody3D) -> void:
	_metal.global_position = glass.global_position
	_metal.pitch_scale = 1.4
	_metal.play()
	Game.add_trauma(0.22)
	var web := _begin_mesh()
	for i in 15:
		var angle := float(i) * TAU / 15.0
		var a := Vector3.ZERO
		for j in 5:
			var b := a + Vector3(cos(angle) * 0.29, sin(angle) * 0.18, 0)
			_triangle(web, a, b, a + Vector3(-sin(angle), cos(angle), 0) * 0.019, Color("c6dee0"))
			a = b
			angle += randf_range(-0.4, 0.4)
	web.surface_end()
	_cracks = _place(web, glass)
	_cracks.position.z = 0.055


func break_glass(glass: StaticBody3D) -> void:
	glass.get_node("Glass").hide()
	glass.collision_layer = 0
	_cracks.queue_free()
	_metal.pitch_scale = 0.72
	_metal.play()
	Game.add_trauma(0.46)
	_burst(glass.global_position, 48, Color("a2c7cc"), Vector3(0.09, 0.14, 0.018))
	# Keep jagged edges and fallen shards in one mesh.
	var pieces := _begin_mesh()
	for edge in [-1.0, 1.0]:
		var x := -1.7
		while x < 1.7:
			var width := minf(1.7 - x, randf_range(0.05, 0.36))
			var a := Vector3(x, edge * 0.975, 0)
			var tip := a + Vector3(width * randf_range(-0.5, 1.5), -edge * randf_range(0.02, 0.32), 0)
			_triangle(pieces, a, a + Vector3.RIGHT * width, tip, Color("7198a5").darkened(randf() * 0.6))
			x += width + randf_range(0.02, 0.12)
			var p := Vector3(randf_range(-1.8, 1.8), -2.11, randf_range(0.24, 2.4))
			_triangle(pieces, p, p + Vector3.RIGHT * 0.08, p + Vector3.BACK * randf_range(0.08, 0.31), Color("8da9b5"))
	pieces.surface_end()
	_place(pieces, glass)
