@tool
extends RefCounted
## 飘落的树叶和花瓣。只在镜头附近的十几棵树上有，合成一次绘制；每片叶子怎么飘全在着色器里算，
## 脚本只在镜头换了格子时重新挑树。不是落叶的季节整个隐藏，没有开销。

const SHADER := preload("shaders/tree_fall.gdshader")
const NOISE := preload("textures/tree_noise.png")
const REACH := 26.0                               # 多远以内的树会飘叶子（米）
const TREES := 20                                 # 最多同时几棵
const LEAVES: Array[int] = [16, 28, 40]           # 每棵树几片，对应低、中、高画质
const WARM_FRAMES := 8                            # 载入后先画几帧看不见的叶子，提前编译好着色器

var _node := MultiMeshInstance3D.new()
var _material := ShaderMaterial.new()
var _petals := false                              # 现在挑的是开花的树还是落叶的树
var _amount := 0.0
var _shown := true
var _warm := 0
var _eye := Vector3.INF


func _init(field: TreeField3D) -> void:
	_material.shader = SHADER
	_material.set_shader_parameter(&"noise_map", NOISE)
	_material.set_shader_parameter(&"reach", REACH)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = _mesh(LEAVES[field.quality])
	mm.instance_count = TREES
	mm.visible_instance_count = 1
	_node.multimesh = mm
	_node.material_override = _material
	_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_node.top_level = true
	# 叶子会被风带离树冠，包围盒直接给够
	_node.custom_aabb = AABB(Vector3.ONE * -4000.0, Vector3.ONE * 8000.0)
	field.add_child(_node, false, Node.INTERNAL_MODE_BACK)
	_node.global_transform = Transform3D.IDENTITY
	_warm = WARM_FRAMES
	field.get_tree().process_frame.connect(_cool)


## 着色器编译好了就收起来。
func _cool() -> void:
	_warm -= 1
	if _warm <= 0:
		(Engine.get_main_loop() as SceneTree).process_frame.disconnect(_cool)
		_refresh()


func free_all() -> void:
	if _warm > 0:
		(Engine.get_main_loop() as SceneTree).process_frame.disconnect(_cool)
		_warm = 0
	if is_instance_valid(_node):
		_node.queue_free()


func show(on: bool) -> void:
	_shown = on
	_refresh()


func _refresh() -> void:
	_node.visible = _shown and (_warm > 0 or _amount > 0.004)


## 风、雨、火的参数和树叶用同一套，由 TreeField3D 写入。
func get_material() -> ShaderMaterial:
	return _material


func set_season(field: TreeField3D, season: Dictionary) -> void:
	var petals: bool = season.petals > season.falling
	var was := _amount
	_amount = maxf(season.petals, season.falling)
	_material.set_shader_parameter(&"amount", _amount)
	_material.set_shader_parameter(&"leaf_amount", season.leaves)
	_material.set_shader_parameter(&"petals", petals)
	if _amount > 0.0 and (petals != _petals or was <= 0.0):
		_petals = petals
		_pick(field)
	_refresh()


## 镜头换了格子：重新挑最近的树。eye 是树林的局部坐标。
func gather(field: TreeField3D, eye: Vector3) -> void:
	_eye = eye
	if _amount > 0.0:
		_pick(field)


func _pick(field: TreeField3D) -> void:
	if not _eye.is_finite():
		return
	var found: Array[Vector2] = []            # (距离的平方, 编号)
	for i in field.get_trees_near(field.global_transform * _eye, REACH + TreeField3D.CELL):
		var s: TreeSpecies = field._species_of(i)
		if s.evergreen or s.leaf_clusters == 0 or (_petals and s.blossom_ratio <= 0.0):
			continue
		found.append(Vector2(Vector2(field._pos[i].x - _eye.x, field._pos[i].z - _eye.z).length_squared(), i))
	found.sort()
	var mm := _node.multimesh
	mm.visible_instance_count = mini(found.size(), TREES)
	for n in mm.visible_instance_count:
		var i := int(found[n].y)
		var s: TreeSpecies = field._species_of(i)
		var k: float = field._scale[i]
		var base: Vector3 = field.global_transform * field._pos[i]
		var up: Vector3 = field.global_basis.orthonormalized() * field._normal[i]
		var r := s.crown_radius * k
		var tall := s.height * k * (1.0 - s.crown_start)
		# 横向按树冠半径缩放，并顺着坡面倾斜；竖向按树冠高度缩放
		var tilt := Vector2(-up.x, -up.z) / maxf(up.y, 0.3)
		mm.set_instance_transform(n, Transform3D(Vector3(r, tilt.x * r, 0.0), Vector3(0.0, tall, 0.0), Vector3(0.0, tilt.y * r, r), base + Vector3.UP * (s.height * k * s.crown_start)))
		var a := s.blossom_color if _petals else s.autumn_a
		var b := s.blossom_color if _petals else s.autumn_b
		mm.set_instance_color(n, Color(a.r, a.g, a.b, s.height * k * s.crown_start))
		mm.set_instance_custom_data(n, Color(b.r, b.g, b.b, s.blossom_ratio))


## 一棵树的所有叶子：每片是沿叶脉微微对折的六边形，4 个三角形。
static func _mesh(count: int) -> ArrayMesh:
	const SHAPE: Array[Vector3] = [Vector3(0, 0, -0.5), Vector3(0.30, 0.10, -0.12), Vector3(0.22, 0.08, 0.22), Vector3(0, 0, 0.55), Vector3(-0.22, 0.08, 0.22), Vector3(-0.30, 0.10, -0.12)]
	const FACES: Array[int] = [0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 5]
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var luck := PackedVector2Array()
	var more := PackedVector2Array()
	var idx := PackedInt32Array()
	for i in count:
		var a := Vector2(rng.randf(), rng.randf())
		var b := Vector2(rng.randf(), (i + 0.5) / count)      # Y：叶子少的时候先留谁
		for p in SHAPE:
			v.append(p)
			n.append(Vector3(-signf(p.x) * 0.35, 1.0, 0.0).normalized())
			luck.append(a)
			more.append(b)
		for f in FACES:
			idx.append(i * SHAPE.size() + f)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = n
	arrays[Mesh.ARRAY_TEX_UV] = luck
	arrays[Mesh.ARRAY_TEX_UV2] = more
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
