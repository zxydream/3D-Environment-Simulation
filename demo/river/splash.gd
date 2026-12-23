extends Node3D
## 水花粒子：监听 River3D.splashed 信号，在落点喷出一簇水珠。

@export var river: River3D

var _pool: Array[GPUParticles3D] = []
var _next := 0


func _ready() -> void:
	var drop := SphereMesh.new()
	drop.radius = 0.012
	drop.height = 0.034
	drop.radial_segments = 8
	drop.rings = 4
	var water := StandardMaterial3D.new()
	water.albedo_color = Color(0.86, 0.94, 0.97, 0.75)
	water.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water.roughness = 0.08
	water.billboard_mode = BaseMaterial3D.BILLBOARD_DISABLED
	drop.material = water
	for i in 5:
		var p := GPUParticles3D.new()
		p.amount = 42
		p.lifetime = 0.75
		p.one_shot = true
		p.explosiveness = 0.92
		p.emitting = false
		p.draw_pass_1 = drop
		p.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Y_TO_VELOCITY
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.visibility_aabb = AABB(Vector3(-1.2, -0.5, -1.2), Vector3(2.4, 2.0, 2.4))
		var m := ParticleProcessMaterial.new()
		m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
		m.emission_ring_axis = Vector3.UP
		m.emission_ring_height = 0.01
		m.emission_ring_radius = 0.17
		m.emission_ring_inner_radius = 0.10
		m.direction = Vector3.UP
		m.spread = 30.0
		m.gravity = Vector3(0.0, -9.8, 0.0)
		m.scale_min = 0.45
		m.scale_max = 1.3
		p.process_material = m
		add_child(p)
		_pool.append(p)
	river.splashed.connect(burst)


func burst(at: Vector3, speed: float) -> void:
	var p := _pool[_next]
	_next = (_next + 1) % _pool.size()
	var m: ParticleProcessMaterial = p.process_material
	m.initial_velocity_min = clampf(speed * 0.28, 0.4, 2.2)
	m.initial_velocity_max = clampf(speed * 0.62, 0.9, 3.6)
	p.global_position = at
	p.amount_ratio = clampf(speed / 4.0, 0.25, 1.0)
	p.restart()
