@tool
extends StaticBody3D
## 10×10 米的方形地块：微微起伏的表面 + 四周露出的泥土剖面 + 碰撞体。
## 仅用于演示。换成你自己的地形时，GrassField3D 会自动贴合碰撞体。

@export var size := Vector2(10.0, 10.0): set = _set_size
## 地面起伏幅度（米）。0 = 完全平整。
@export_range(0.0, 1.0, 0.01, "suffix:m") var relief := 0.24: set = _set_relief
## 泥土厚度（米）。
@export_range(0.1, 3.0, 0.05, "suffix:m") var thickness := 0.85: set = _set_thickness
@export var noise_seed := 7: set = _set_seed
## 低多边形：用很少的大三角面拼出地形，每个面单独受光。
@export var low_poly := false: set = _set_low_poly
@export var top_material: Material: set = _set_top
@export var side_material: Material: set = _set_side


var _cells := 72
var _side_rows := 9
var _noise := FastNoiseLite.new()
var _mesh_node: MeshInstance3D
var _shape_node: CollisionShape3D
var _dirty := false


func _ready() -> void:
	_build()


func height_at(x: float, z: float) -> float:
	var h := _noise.get_noise_2d(x, z) * 0.72 + _noise.get_noise_2d(x * 2.3 + 40.0, z * 2.3) * 0.22
	return h * relief * (1.5 if low_poly else 1.0)


func _queue_build() -> void:
	if is_node_ready() and not _dirty:
		_dirty = true
		_build.call_deferred()


func _build() -> void:
	_dirty = false
	_cells = 12 if low_poly else 72
	_side_rows = 3 if low_poly else 9
	_noise.seed = noise_seed
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 0.16
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	if _mesh_node == null:
		_mesh_node = MeshInstance3D.new()
		_mesh_node.name = "Mesh"
		add_child(_mesh_node, false, Node.INTERNAL_MODE_BACK)
		_shape_node = CollisionShape3D.new()
		_shape_node.name = "Shape"
		add_child(_shape_node, false, Node.INTERNAL_MODE_BACK)

	var mesh := ArrayMesh.new()
	_add_top(mesh)
	_add_sides(mesh)
	mesh.surface_set_material(0, top_material)
	mesh.surface_set_material(1, side_material)
	_mesh_node.mesh = mesh

	# 碰撞：表面三角网
	var faces := PackedVector3Array()
	var arrays := mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i: int in arrays[Mesh.ARRAY_INDEX]:
		faces.append(verts[i])
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	_shape_node.shape = shape


func _add_top(mesh: ArrayMesh) -> void:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var idx := PackedInt32Array()
	var e := 0.02
	for z in _cells + 1:
		for x in _cells + 1:
			var px := (float(x) / _cells - 0.5) * size.x
			var pz := (float(z) / _cells - 0.5) * size.y
			if low_poly and x > 0 and z > 0 and x < _cells and z < _cells:
				# 顶点随机错开，三角面才不会排成整齐的方格
				px += _noise.get_noise_2d(x * 31.0, z * 17.0) * size.x / _cells * 0.55
				pz += _noise.get_noise_2d(x * 13.0 + 90.0, z * 29.0) * size.y / _cells * 0.55
			v.append(Vector3(px, height_at(px, pz), pz))
			n.append(Vector3(
					height_at(px - e, pz) - height_at(px + e, pz), 2.0 * e,
					height_at(px, pz - e) - height_at(px, pz + e)).normalized())
	for z in _cells:
		for x in _cells:
			var a := z * (_cells + 1) + x
			idx.append_array([a, a + 1, a + _cells + 1, a + 1, a + _cells + 2, a + _cells + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_INDEX] = idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)


func _add_sides(mesh: ArrayMesh) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := size * 0.5
	var corners: Array[Vector2] = [Vector2(-h.x, h.y), Vector2(h.x, h.y), Vector2(h.x, -h.y), Vector2(-h.x, -h.y)]
	var base := 0
	for s in 4:
		var a := corners[s]
		var b := corners[(s + 1) % 4]
		var out := (b - a).normalized().orthogonal() * -1.0
		st.set_smooth_group(s)
		for r in _side_rows + 1:
			var f := float(r) / _side_rows
			for c in _cells + 1:
				var p := a.lerp(b, float(c) / _cells)
				var top := height_at(p.x, p.y)
				var y := lerpf(top, -thickness, f)
				# 剖面向内凹凸，保证外轮廓始终是标准的 10×10 米
				var bump := _noise.get_noise_3d(p.x * 6.0, y * 9.0, p.y * 6.0) * 0.5 + 0.5
				var fine := _noise.get_noise_3d(p.x * 21.0, y * 26.0, p.y * 21.0) * 0.5 + 0.5
				var edge := minf(p.distance_to(a), p.distance_to(b))
				var inset := (bump * 0.075 + fine * 0.03) * smoothstep(0.0, 0.18, f) * smoothstep(0.0, 0.12, edge)
				st.add_vertex(Vector3(p.x - out.x * inset, y, p.y - out.y * inset))
		for r in _side_rows:
			for c in _cells:
				var i := base + r * (_cells + 1) + c
				for k: int in [i, i + 1, i + _cells + 1, i + 1, i + _cells + 2, i + _cells + 1]:
					st.add_index(k)
		base += (_side_rows + 1) * (_cells + 1)
	for p: Vector2 in corners:
		st.add_vertex(Vector3(p.x, -thickness, p.y))
	for k: int in [0, 2, 1, 0, 3, 2]:
		st.add_index(base + k)
	st.generate_normals()
	st.commit(mesh)


func _set_size(v: Vector2) -> void: size = v; _queue_build()
func _set_relief(v: float) -> void: relief = v; _queue_build()
func _set_thickness(v: float) -> void: thickness = v; _queue_build()
func _set_seed(v: int) -> void: noise_seed = v; _queue_build()
func _set_low_poly(v: bool) -> void: low_poly = v; _queue_build()
func _set_top(v: Material) -> void: top_material = v; _queue_build()
func _set_side(v: Material) -> void: side_material = v; _queue_build()
