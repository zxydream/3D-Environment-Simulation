@tool
extends StaticBody3D
## 溪石：由噪声把球体捏成石头，碰撞体与外形一致，River3D 会自动绕开它。

@export var radius := 0.4: set = _set_radius
@export var shape_seed := 1: set = _set_seed
## 上下压扁的程度。
@export_range(0.3, 1.2, 0.01) var flat := 0.68: set = _set_flat
@export var low_poly := false: set = _set_low_poly
@export var material: Material: set = _set_material

var _mesh_node: MeshInstance3D
var _shape_node: CollisionShape3D
var _dirty := false


func _ready() -> void:
	add_to_group(&"no_grass")    # 草地插件：石头上不长草
	_mesh_node = MeshInstance3D.new()
	_shape_node = CollisionShape3D.new()
	add_child(_mesh_node, false, Node.INTERNAL_MODE_BACK)
	add_child(_shape_node, false, Node.INTERNAL_MODE_BACK)
	build()


func build() -> void:
	_dirty = false
	var noise := FastNoiseLite.new()
	noise.seed = shape_seed * 13 + 3
	noise.frequency = 0.9
	noise.fractal_octaves = 3
	var sphere := SphereMesh.new()
	sphere.radius = 1.0
	sphere.height = 2.0
	sphere.radial_segments = 9 if low_poly else 44
	sphere.rings = 5 if low_poly else 24
	var arrays := sphere.get_mesh_arrays()
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var rng := RandomNumberGenerator.new()
	rng.seed = shape_seed
	# 用几个平面把球切出石头的棱面，再加噪声
	var planes: Array[Plane] = []
	for i in 11:
		var n := Vector3(rng.randfn(), rng.randfn() * 0.8, rng.randfn()).normalized()
		planes.append(Plane(n, rng.randf_range(0.66, 0.90)))
	var stretch := Vector3(rng.randf_range(0.9, 1.25), flat, rng.randf_range(0.8, 1.05))
	for i in v.size():
		var p := v[i].normalized()
		var r := 1.0
		for plane in planes:
			var k := p.dot(plane.normal)
			if k > 0.01:
				r = minf(r, lerpf(plane.d / k, r, 0.12))
		r += noise.get_noise_3dv(p * 1.2) * 0.16
		v[i] = p * r * stretch * radius
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = null
	arrays[Mesh.ARRAY_TANGENT] = null
	arrays[Mesh.ARRAY_TEX_UV] = null
	var st := SurfaceTool.new()
	st.create_from_arrays(arrays)
	st.index()
	st.generate_normals()
	var mesh := st.commit()
	mesh.surface_set_material(0, material)
	_mesh_node.mesh = mesh
	_shape_node.shape = mesh.create_convex_shape(true, false)


func _queue() -> void:
	if is_node_ready() and not _dirty:
		_dirty = true
		build.call_deferred()


func _set_radius(v: float) -> void: radius = v; _queue()
func _set_seed(v: int) -> void: shape_seed = v; _queue()
func _set_flat(v: float) -> void: flat = v; _queue()
func _set_low_poly(v: bool) -> void: low_poly = v; _queue()
func _set_material(v: Material) -> void: material = v; _queue()
