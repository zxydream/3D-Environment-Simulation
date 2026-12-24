@tool
extends StaticBody3D
## 木桥和草棚：全部由一根根木料拼成，木料大小、颜色略有出入。仅用于演示。
## 草棚用来看屋檐下淋不到雨，木桥用来看积雪和桥下的流水。

enum Kind { BRIDGE, SHED }

@export var kind := Kind.BRIDGE
## 桥：长、宽、拱高；草棚：长、进深、檐高。
@export var size := Vector3(8.6, 1.7, 0.35)
@export var material: Material

var _rng := RandomNumberGenerator.new()
var _points := PackedVector3Array()
var _normals := PackedVector3Array()
var _uv := PackedVector2Array()
var _colors := PackedColorArray()
var _index := PackedInt32Array()


func _ready() -> void:
	add_to_group(&"no_grass")
	_rng.seed = 7 + kind
	if kind == Kind.BRIDGE:
		_build_bridge()
	else:
		_build_shed()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _points
	arrays[Mesh.ARRAY_NORMAL] = _normals
	arrays[Mesh.ARRAY_TEX_UV] = _uv
	arrays[Mesh.ARRAY_COLOR] = _colors
	arrays[Mesh.ARRAY_INDEX] = _index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	add_child(node, false, Node.INTERNAL_MODE_BACK)


func _build_bridge() -> void:
	var half := size.x * 0.5
	var arch := func(x: float) -> float: return size.z * (1.0 - pow(x / half, 2.0))
	var gap := 0.205
	var count := int(size.x / gap)
	for i in count + 1:
		var x := -half + i * size.x / count
		var y: float = arch.call(x)
		var tilt := -2.0 * size.z * x / (half * half)
		var out := _rng.randf_range(-0.04, 0.04)
		_beam(Vector3(x, y, -size.y * 0.5 + out), Vector3(x, y, size.y * 0.5 + out), 0.19, 0.05, Vector3(-tilt, 1.0, _rng.randf_range(-0.01, 0.01)))
	var parts := 6
	for s: float in [-1.0, 1.0]:
		var z := s * (size.y * 0.5 - 0.16)
		var rail := s * (size.y * 0.5 - 0.05)
		for i in parts:
			var a := -half + size.x * i / parts
			var b := -half + size.x * (i + 1) / parts
			_beam(Vector3(a, arch.call(a) - 0.135, z), Vector3(b, arch.call(b) - 0.135, z), 0.15, 0.20)
			_beam(Vector3(a, arch.call(a) + 0.94, rail), Vector3(b, arch.call(b) + 0.94, rail), 0.095, 0.06)
			_beam(Vector3(a, arch.call(a) + 0.52, rail), Vector3(b, arch.call(b) + 0.52, rail), 0.05, 0.075)
		for i in parts + 1:
			var x := -half + size.x * i / parts
			_beam(Vector3(x, arch.call(x) - 0.22, rail), Vector3(x, arch.call(x) + 1.02, rail), 0.095, 0.095, Vector3.BACK)
	for i in parts:
		var a := -half + size.x * i / parts
		var b := -half + size.x * (i + 1) / parts
		_solid(Vector3(a, arch.call(a), 0.0), Vector3(b, arch.call(b), 0.0), size.y, 0.12)


func _build_shed() -> void:
	var w := size.x
	var d := size.y
	var low := size.z
	var high := low + d * 0.32
	for x: float in [-1.0, 0.0, 1.0]:
		_beam(Vector3(x * w * 0.5, -0.5, d * 0.5), Vector3(x * w * 0.5, low, d * 0.5), 0.12, 0.12, Vector3.BACK)
		_beam(Vector3(x * w * 0.5, -0.5, -d * 0.5), Vector3(x * w * 0.5, high, -d * 0.5), 0.12, 0.12, Vector3.BACK)
		_beam(Vector3(x * w * 0.5, low + 0.02, d * 0.5 + 0.28), Vector3(x * w * 0.5, high + 0.02, -d * 0.5 - 0.10), 0.10, 0.12)
	for s: float in [-1.0, 1.0]:
		var y := low if s > 0.0 else high
		_beam(Vector3(-w * 0.5 - 0.3, y - 0.02, s * d * 0.5), Vector3(w * 0.5 + 0.3, y - 0.02, s * d * 0.5), 0.10, 0.13)
	# 屋面板顺着坡铺，一块压一块
	var slope := (high - low) / d
	var front := d * 0.5 + 0.55
	var back := -d * 0.5 - 0.35
	var roof := func(z: float) -> float: return low + (d * 0.5 - z) * slope + 0.11
	var count := int((w + 0.9) / 0.235)
	for i in count:
		var x := -w * 0.5 - 0.45 + (i + 0.5) * (w + 0.9) / count
		var lift := 0.02 * (i % 2)
		var end := front + _rng.randf_range(-0.05, 0.05)
		_beam(Vector3(x, roof.call(end) + lift, end), Vector3(x, roof.call(back) + lift, back), 0.27, 0.03, Vector3(_rng.randf_range(-0.02, 0.02), 1.0, slope))
	# 后墙和一条长凳
	for i in 7:
		var y := 0.12 + i * 0.26
		_beam(Vector3(-w * 0.5 - 0.05, y, -d * 0.5 - 0.075), Vector3(w * 0.5 + 0.05, y, -d * 0.5 - 0.075), 0.235, 0.03, Vector3.FORWARD)
	for i in 2:
		_beam(Vector3(-w * 0.32, 0.46, -d * 0.5 + 0.22 + i * 0.2), Vector3(w * 0.32, 0.46, -d * 0.5 + 0.22 + i * 0.2), 0.18, 0.05)
	for x: float in [-0.25, 0.25]:
		_beam(Vector3(x * w, -0.2, -d * 0.5 + 0.32), Vector3(x * w, 0.44, -d * 0.5 + 0.32), 0.30, 0.07, Vector3.RIGHT)
	_solid(Vector3(0.0, roof.call(front), front), Vector3(0.0, roof.call(back), back), w + 0.9, 0.08)
	_solid(Vector3(-w * 0.5, 0.95, -d * 0.5 - 0.07), Vector3(w * 0.5, 0.95, -d * 0.5 - 0.07), 0.05, 1.9)
	_solid(Vector3(-w * 0.32, 0.44, -d * 0.5 + 0.32), Vector3(w * 0.32, 0.44, -d * 0.5 + 0.32), 0.4, 0.1)
	for x: float in [-1.0, 0.0, 1.0]:
		_solid(Vector3(x * w * 0.5, -0.3, d * 0.5), Vector3(x * w * 0.5, low, d * 0.5), 0.12, 0.12)


## 一根木料：截面是切掉四角的长方形，棱上能看到一道高光。
func _beam(from: Vector3, to: Vector3, wide: float, thick: float, up := Vector3.UP) -> void:
	var along := (to - from).normalized()
	var side := along.cross(up).normalized()
	var top := side.cross(along).normalized()
	wide *= _rng.randf_range(0.95, 1.04)
	thick *= _rng.randf_range(0.94, 1.05)
	var c := minf(minf(wide, thick) * 0.18, 0.012)
	var w := wide * 0.5
	var t := thick * 0.5
	var ring: Array[Vector2] = [Vector2(-w + c, t), Vector2(w - c, t), Vector2(w, t - c), Vector2(w, -t + c), Vector2(w - c, -t), Vector2(-w + c, -t), Vector2(-w, -t + c), Vector2(-w, t - c)]
	var tone := Color(_rng.randf(), _rng.randf(), 0.0)
	var length := from.distance_to(to)
	var shift := Vector2(_rng.randf() * 7.0, _rng.randf() * 7.0)
	var ends: Array[Vector3] = []
	for e in 2:
		ends.append((from if e == 0 else to) + side * _rng.randf_range(-0.006, 0.006) + top * _rng.randf_range(-0.004, 0.004))
	for i in 8:
		var a := ring[i]
		var b := ring[(i + 1) % 8]
		var n2 := Vector2(b.y - a.y, a.x - b.x).normalized() * -1.0
		var n := side * n2.x + top * n2.y
		var base := _points.size()
		for e in 2:
			for p: Vector2 in [a, b]:
				_points.append(ends[e] + side * p.x + top * p.y)
				_normals.append(n)
				_uv.append(Vector2(length * e, p.x + p.y * 0.7) + shift)
				_colors.append(tone)
		_index.append_array([base, base + 2, base + 1, base + 1, base + 2, base + 3])
	for e in 2:
		var base := _points.size()
		for p in ring:
			_points.append(ends[e] + side * p.x + top * p.y)
			_normals.append(along if e == 1 else -along)
			_uv.append(Vector2(p.x * 0.3, p.y) + shift)
			_colors.append(Color(tone.r, tone.g, 1.0))
		for i in range(1, 7):
			_index.append_array([base, base + i + 1, base + i] if e == 0 else [base, base + i, base + i + 1])


## 碰撞用的方块。
func _solid(from: Vector3, to: Vector3, wide: float, thick: float) -> void:
	var box := BoxShape3D.new()
	box.size = Vector3(wide, thick, from.distance_to(to) + 0.04)
	var node := CollisionShape3D.new()
	node.shape = box
	var along := (to - from).normalized()
	node.transform = Transform3D(Basis.looking_at(along, Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT), (from + to) * 0.5)
	add_child(node, false, Node.INTERNAL_MODE_BACK)
