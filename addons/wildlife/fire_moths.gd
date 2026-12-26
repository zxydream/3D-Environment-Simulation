extends RefCounted
## 暖和的夜里绕着火打转的飞蛾。没有火、不是夜里就没有。

const PER_FIRE := 7
const FIRES := 3

var node := MultiMeshInstance3D.new()
var material := ShaderMaterial.new()
var level := 0.0
var goal := 0.0

var _host: Wildlife3D
var _used := 0


func _init(host: Wildlife3D, mesh: Mesh, shader: Shader) -> void:
	_host = host
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.custom_aabb = AABB(Vector3.ONE * -1.0, Vector3.ONE * 2.0)
	mm.instance_count = PER_FIRE * FIRES
	mm.set_instance_transform(0, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO))
	mm.visible_instance_count = 1
	material.shader = shader
	material.set_shader_parameter(&"moth", true)
	material.set_shader_parameter(&"reach", 34.0)
	host.adopt(node, mm, material)


func update(delta: float) -> bool:
	level = move_toward(level, goal if _used > 0 else 0.0, delta * 0.2)
	if level > 0.0:
		material.set_shader_parameter(&"activity", level)
	return level > 0.0


## 每隔一会儿看一次附近有哪些火。
func gather() -> void:
	if goal <= 0.0 and level <= 0.0:
		return
	var mm := node.multimesh
	_used = mini(_host.fires.size(), FIRES)
	for n in _used:
		var fire: Dictionary = _host.fires[n]
		var rng := RandomNumberGenerator.new()
		rng.seed = fire.id
		var at: Vector3 = fire.position
		at.y -= 0.4
		for i in PER_FIRE:
			mm.set_instance_transform(n * PER_FIRE + i, Transform3D(Basis(Vector3(clampf(fire.size, 1.0, 3.0) * 0.75, 0.0, 0.0),
					Vector3(float(i) / PER_FIRE, rng.randf(), rng.randf()), Vector3(i % 2, rng.randf_range(0.85, 1.2), 0.0)), at))
	mm.visible_instance_count = maxi(_used * PER_FIRE, 1)
