extends RefCounted
## 一池火焰、烟、火星面片：一个 MultiMesh，一次绘制。
## 新的面片写进环形缓冲里的下一格，只上传这一格；烧完的由着色器自己收起，不需要逐个删除。

const SHADER := preload("shaders/fire_cards.gdshader")
const NOISE := preload("textures/fire_noise.png")
enum Kind { FLAME, SMOKE, SPARK }

static var _quad: ArrayMesh

var material: ShaderMaterial
var _multimesh: RID
var _instance: RID
var _size := 0
var _next := 0
var _used := 0
var _box := AABB()
var _data: Array[Vector4] = []      # 每格的 (时刻, 寿命, 随机数, 种类)，换算时间起点时用


## shared：和另一池共用同一份材质，参数只需设置一次。
func _init(size: int, scenario: RID, shared: ShaderMaterial = null) -> void:
	_size = size
	material = shared
	if material == null:
		material = ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter(&"noise_map", NOISE)
	if _quad == null:
		# 竖着分四段，火焰才能弯
		var v := PackedVector3Array()
		var uv := PackedVector2Array()
		var idx := PackedInt32Array()
		for i in 5:
			var y := i / 4.0
			v.append_array([Vector3(-0.5, y, 0.0), Vector3(0.5, y, 0.0)])
			uv.append_array([Vector2(0.0, 1.0 - y), Vector2(1.0, 1.0 - y)])
			if i < 4:
				idx.append_array([i * 2, i * 2 + 2, i * 2 + 1, i * 2 + 1, i * 2 + 2, i * 2 + 3])
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_INDEX] = idx
		_quad = ArrayMesh.new()
		_quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	_data.resize(size)
	_multimesh = RenderingServer.multimesh_create()
	RenderingServer.multimesh_set_mesh(_multimesh, _quad.get_rid())
	RenderingServer.multimesh_allocate_data(_multimesh, size, RenderingServer.MULTIMESH_TRANSFORM_3D, false, true)
	RenderingServer.multimesh_set_visible_instances(_multimesh, 0)
	_instance = RenderingServer.instance_create2(_multimesh, scenario)
	RenderingServer.instance_geometry_set_material_override(_instance, material.get_rid())
	RenderingServer.instance_geometry_set_cast_shadows_setting(_instance, RenderingServer.SHADOW_CASTING_SETTING_OFF)
	RenderingServer.instance_set_visible(_instance, false)


func add(kind: Kind, at: Vector3, wide: float, tall: float, start: float, life: float, seed: float) -> void:
	var i := _next
	_next = (_next + 1) % _size
	_data[i] = Vector4(start, life, seed, kind)
	RenderingServer.multimesh_instance_set_transform(_multimesh, i, Transform3D(Basis.from_scale(Vector3(wide, tall, wide)), at))
	RenderingServer.multimesh_instance_set_custom_data(_multimesh, i, Color(start, life, seed, kind))
	var box := AABB(at - Vector3(wide, 0.2, wide), Vector3(wide * 2.0, tall + 0.4, wide * 2.0)).grow(tall * 0.5)
	if _used == 0:
		RenderingServer.instance_set_visible(_instance, true)
		_box = box
	elif not _box.encloses(box):
		_box = _box.merge(box)
	else:
		box = _box      # 没有变大，不必通知引擎
	if box != _box or _used == 0:
		RenderingServer.instance_set_custom_aabb(_instance, _box)
	if i >= _used:
		_used = i + 1
		RenderingServer.multimesh_set_visible_instances(_multimesh, _used)


## 时间起点往后挪了 by 秒。
func rebase(by: float) -> void:
	for i in _used:
		_data[i].x -= by
		var d := _data[i]
		RenderingServer.multimesh_instance_set_custom_data(_multimesh, i, Color(maxf(d.x, -500.0), d.y, d.z, d.w))


## 全部收起，之后不再有绘制。
func clear() -> void:
	if _used == 0:
		return
	_used = 0
	_next = 0
	RenderingServer.multimesh_set_visible_instances(_multimesh, 0)
	RenderingServer.instance_set_visible(_instance, false)


func set_visible(on: bool) -> void:
	RenderingServer.instance_set_visible(_instance, on and _used > 0)


func count() -> int:
	return _used


func free_rids() -> void:
	if _instance.is_valid():
		RenderingServer.free_rid(_instance)
		RenderingServer.free_rid(_multimesh)
		_instance = RID()
		_multimesh = RID()
