extends Node3D
## 顺水漂流的落叶。没有物理，只用 River3D 的查询接口：
## get_flow_at() 决定往哪漂，get_surface_height_at() 决定浮多高。

@export var river: River3D
@export var count := 22

var _leaves: Array[Dictionary] = []
var _colors: Array[Color] = [Color(0.72, 0.36, 0.10), Color(0.80, 0.56, 0.14), Color(0.60, 0.24, 0.10), Color(0.52, 0.52, 0.16)]
var _tick := 0


func _ready() -> void:
	var mesh := _leaf_mesh()
	for i in count:
		var node := MeshInstance3D.new()
		node.mesh = mesh
		var mat := StandardMaterial3D.new()
		mat.albedo_color = _colors[i % _colors.size()] * randf_range(0.8, 1.15)
		mat.roughness = 0.55
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		node.material_override = mat
		node.scale = Vector3.ONE * randf_range(0.75, 1.25)
		node.visible = false
		add_child(node)
		_leaves.append({node = node, spin = randf_range(-0.8, 0.8), yaw = randf() * TAU, stuck = 0.0})
	await river.rebuilt
	for leaf in _leaves:
		_drop(leaf, randf())


## 叶子放到河道的某个位置：0 = 源头，1 = 末端。
func _drop(leaf: Dictionary, along: float) -> void:
	var c := river.curve
	var s := c.get_baked_length() * lerpf(0.02, 0.96, along)
	var p := c.sample_baked(s)
	var d := (c.sample_baked(s + 0.1) - p).normalized()
	var node: Node3D = leaf.node
	node.global_position = river.to_global(p + d.cross(Vector3.UP) * randf_range(-0.32, 0.32) * river.width)
	node.visible = river.get_depth_at(node.global_position) > 0.03
	leaf.stuck = 0.0 if node.visible else 9.0


func _process(delta: float) -> void:
	_tick += 1
	var end := river.curve.get_baked_length() - 0.35
	for i in _leaves.size():
		if (i + _tick) % 2:
			continue    # 每帧只更新一半，叶子漂得慢，看不出区别
		var leaf := _leaves[i]
		var node: Node3D = leaf.node
		var step := delta * 2.0
		var flow := river.get_flow_at(node.global_position)
		var at := river.locate(node.global_position)
		leaf.stuck += step if flow.length() < 0.06 else -minf(step, leaf.stuck)
		if leaf.stuck > 2.5 or at == River3D.NOWHERE or at.y > end:
			_drop(leaf, randf_range(0.0, 0.05))
			continue
		var p := node.global_position + flow * step
		if river.get_depth_at(p) < 0.02:
			p = node.global_position + Vector3(flow.x, 0.0, flow.z).rotated(Vector3.UP, 0.9 * signf(at.x)) * step * 0.5
		var top := river.get_surface_height_at(p)
		if top == -INF:    # 漂出了河道范围
			_drop(leaf, randf_range(0.0, 0.05))
			continue
		p.y = top + 0.006
		leaf.yaw += leaf.spin * step * (0.3 + flow.length())
		node.global_transform = Transform3D(Basis(Vector3.UP, leaf.yaw).scaled(node.scale), p)


## 一片微微翘起的叶子，约 12 厘米长。
func _leaf_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const N := 7
	for i in N:
		var t0 := float(i) / N
		var t1 := float(i + 1) / N
		for side: float in [-1.0, 1.0]:
			var a := Vector3(0.0, 0.0, t0 * 0.12 - 0.06)
			var b := Vector3(0.0, 0.0, t1 * 0.12 - 0.06)
			var c := a + Vector3(side * 0.034 * sin(PI * pow(t0, 0.8)), 0.007 * sin(PI * t0), 0.0)
			var d := b + Vector3(side * 0.034 * sin(PI * pow(t1, 0.8)), 0.007 * sin(PI * t1), 0.0)
			for p: Vector3 in ([a, b, c, c, b, d] if side > 0.0 else [a, c, b, c, d, b]):
				st.add_vertex(p + Vector3(0.0, 0.012 * pow(absf(p.z) / 0.06, 2.0), 0.0))
	st.generate_normals()
	return st.commit()
