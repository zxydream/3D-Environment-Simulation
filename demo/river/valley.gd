@tool
extends StaticBody3D
## 20×14 米的河谷地块：沿 River3D 的曲线自动挖出河道，带缓坡、河滩、泥土剖面和碰撞体。
## 仅用于演示。换成你自己的地形时，River3D 会自动探测水深，GrassField3D 会自动避开水面。

@export var size := Vector2(20.0, 14.0)
@export var river: River3D
## 河道中间的深度（米）。
@export var channel_depth := 0.62
@export var thickness := 1.35
@export var low_poly := false: set = _set_low_poly
@export var top_material: Material
@export var side_material: Material
@export var water_cut_material: Material

var _cells := Vector2i(160, 112)
var _heights := PackedFloat32Array()
var _wet := PackedFloat32Array()         # 高出水面多少（米）
var _noise := FastNoiseLite.new()
var _mesh_node: MeshInstance3D
var _cut_node: MeshInstance3D
var _shape_node: CollisionShape3D


func _ready() -> void:
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.fractal_type = FastNoiseLite.FRACTAL_NONE
	_noise.frequency = 0.16
	_noise.seed = 11
	_mesh_node = MeshInstance3D.new()
	_cut_node = MeshInstance3D.new()
	_shape_node = CollisionShape3D.new()
	for n: Node in [_mesh_node, _cut_node, _shape_node]:
		add_child(n, false, Node.INTERNAL_MODE_BACK)
	build()


## 高度与"高出水面多少"。
func _shape_at(x: float, z: float) -> Vector2:
	var p := Vector3(x, 0.0, z)
	var curve := river.curve
	var to_river := river.transform.affine_inverse()
	var s := curve.get_closest_offset(to_river * p)
	var c := river.transform * curve.sample_baked(s, true)
	var d := Vector2(x - c.x, z - c.z).length()
	var side := signf((x - c.x) * 0.3 + (z - c.z))
	# 岸线不规则：左右两岸各有宽窄
	var half := river.width * 0.5 * (1.0 + 0.20 * _noise.get_noise_2d(s * 2.2, side * 30.0) + 0.09 * _noise.get_noise_2d(s * 7.0, side * 60.0))
	var hills := 0.26 * _noise.get_noise_2d(x, z) + 0.09 * _noise.get_noise_2d(x * 2.6 + 40.0, z * 2.6)
	var above: float
	if d < half:
		var k := d / half
		var bumps := 0.16 * _noise.get_noise_2d(x * 4.0, z * 4.0)
		above = -channel_depth * (1.0 - pow(k, 2.2)) * (0.86 + 0.42 * _noise.get_noise_2d(s * 1.7, 9.0) + bumps)
	else:
		var u := d - half
		# 一侧是缓缓的卵石滩，另一侧是稍陡的草岸，沿河交替
		var gentle := smoothstep(-0.25, 0.35, _noise.get_noise_2d(s * 1.1, side * 90.0))
		above = lerpf(0.30 * smoothstep(0.0, 0.75, u), 0.24 * smoothstep(0.0, 1.9, u), gentle) + 0.03 * u
		above += hills * smoothstep(0.2, 2.4, u) + 0.34 * smoothstep(1.5, 6.0, u)
	return Vector2(c.y + above, above)


func height_at(x: float, z: float) -> float:
	return _shape_at(x, z).x


func build() -> void:
	if river == null or river.curve == null or not is_node_ready():
		return
	_cells = Vector2i(26, 18) if low_poly else Vector2i(160, 112)
	var w := _cells.x + 1
	var h := _cells.y + 1
	var v := PackedVector3Array()
	_heights.resize(w * h)
	_wet.resize(w * h)
	for z in h:
		for x in w:
			var px := (float(x) / _cells.x - 0.5) * size.x
			var pz := (float(z) / _cells.y - 0.5) * size.y
			if low_poly and x > 0 and z > 0 and x < _cells.x and z < _cells.y:
				px += _noise.get_noise_2d(x * 31.0, z * 17.0) * size.x / _cells.x * 0.5
				pz += _noise.get_noise_2d(x * 13.0 + 90.0, z * 29.0) * size.y / _cells.y * 0.5
			var at := _shape_at(px, pz)
			_heights[z * w + x] = at.x
			_wet[z * w + x] = at.y
			v.append(Vector3(px, at.x, pz))
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	normals.resize(v.size())
	colors.resize(v.size())
	for z in h:
		for x in w:
			var l := v[z * w + maxi(x - 1, 0)]
			var r := v[z * w + mini(x + 1, w - 1)]
			var t := v[maxi(z - 1, 0) * w + x]
			var b := v[mini(z + 1, h - 1) * w + x]
			var i := z * w + x
			normals[i] = (b - t).cross(r - l).normalized()
			# 顶点色：R 河滩卵石，G 湿润，B 在水下（grass_ground.gdshader 的第二层地表）
			var ragged := 0.05 * _noise.get_noise_2d(v[i].x * 5.0, v[i].z * 5.0) + 0.03 * _noise.get_noise_2d(v[i].x * 14.0, v[i].z * 14.0)
			colors[i] = Color(1.0 - smoothstep(0.03, 0.15, _wet[i] + ragged), 1.0 - smoothstep(0.0, 0.07, _wet[i] + ragged * 0.4), 1.0 - smoothstep(-0.07, -0.01, _wet[i]))
	var idx := PackedInt32Array()
	for z in _cells.y:
		for x in _cells.x:
			var a := z * w + x
			if low_poly and (x + z) % 2 == 0:
				idx.append_array([a, a + w + 1, a + w, a, a + 1, a + w + 1])
			else:
				idx.append_array([a, a + 1, a + w, a + 1, a + w + 1, a + w])
	var mesh := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = idx
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_add_sides(mesh, v, w, h)
	mesh.surface_set_material(0, top_material)
	mesh.surface_set_material(1, side_material)
	_mesh_node.mesh = mesh
	var faces := PackedVector3Array()
	faces.resize(idx.size())
	for i in idx.size():
		faces[i] = v[idx[i]]
	var shape := ConcavePolygonShape3D.new()
	shape.set_faces(faces)
	_shape_node.shape = shape
	_build_cuts()


func _add_sides(mesh: ArrayMesh, v: PackedVector3Array, w: int, h: int) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var loops: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
	for x in w:
		loops[0].append((h - 1) * w + x)
		loops[2].append(w - 1 - x)
	for z in h:
		loops[1].append((h - 1 - z) * w + w - 1)
		loops[3].append(z * w)
	var rows := 3 if low_poly else 10
	var base := 0
	for s in 4:
		var line := loops[s]
		var a := v[line[0]]
		var b := v[line[line.size() - 1]]
		var out := Vector3(b.z - a.z, 0.0, a.x - b.x).normalized() * -1.0
		st.set_smooth_group(s)
		for r in rows + 1:
			var f := float(r) / rows
			for i in line:
				var p := v[i]
				var y := lerpf(p.y, -thickness, f)
				# 剖面向内凹凸，外轮廓保持方正
				var bump := _noise.get_noise_3d(p.x * 6.0, y * 9.0, p.z * 6.0) * 0.5 + 0.5
				var edge := minf(Vector2(p.x - a.x, p.z - a.z).length(), Vector2(p.x - b.x, p.z - b.z).length())
				var inset := bump * 0.09 * smoothstep(0.0, 0.18, f) * smoothstep(0.0, 0.12, edge)
				st.add_vertex(Vector3(p.x - out.x * inset, y, p.z - out.z * inset))
		var n := line.size()
		for r in rows:
			for c in n - 1:
				var i := base + r * n + c
				for k: int in [i, i + 1, i + n, i + 1, i + n + 1, i + n]:
					st.add_index(k)
		base += (rows + 1) * n
	st.generate_normals()
	st.commit(mesh)


## 河流在地块两端被切开，补上水的剖面。
func _build_cuts() -> void:
	var mesh := ArrayMesh.new()
	var length := river.curve.get_baked_length()
	for end in 2:
		var s := 0.0 if end == 0 else length
		var c := river.transform * river.curve.sample_baked(s, true)
		var x := c.x
		var points := PackedVector3Array()
		var uv := PackedVector2Array()
		var n := 48
		for i in n + 1:
			var z := c.z + (float(i) / n * 2.0 - 1.0) * (river.width * 0.5 + 0.8)
			var bed := height_at(x, z)
			if bed > c.y:
				bed = c.y
			points.append(Vector3(x, c.y, z))
			points.append(Vector3(x, bed, z))
			uv.append(Vector2(z, 0.0))
			uv.append(Vector2(z, c.y - bed))
		var idx := PackedInt32Array()
		for i in n:
			var a := i * 2
			idx.append_array([a, a + 1, a + 2, a + 2, a + 1, a + 3])
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = points
		arrays[Mesh.ARRAY_TEX_UV] = uv
		arrays[Mesh.ARRAY_INDEX] = idx
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_material(end, water_cut_material)
	_cut_node.mesh = mesh
	_cut_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _set_low_poly(v: bool) -> void:
	low_poly = v
	build()
