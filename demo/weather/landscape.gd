@tool
extends StaticBody3D
## 高山草甸：中间一条河谷，四周是缓坡，再往外是远山。地形全部由噪声生成，载入时用多个线程计算。
## 仅用于演示；四个插件都不依赖它。

@export var river: River3D
## 河道中间的深度（米）。
@export var channel_depth := 1.0
@export var ground_material: Material
@export var mountain_material: Material

const CORE := 44.0           # 中间这么大的范围（±米）用细网格，再往外格子逐渐变大
const CELL := 0.4
const EDGE := 330.0
const FALL := -0.0138        # 整条河谷的平均坡度，与河道曲线一致

var _axis := PackedFloat32Array()
var _curve: Curve3D
var _low := FastNoiseLite.new()     # 山坡
var _fine := FastNoiseLite.new()    # 小起伏
var _season := -1.0


func _ready() -> void:
	add_to_group(&"weather_listener")
	_low.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_low.frequency = 0.0085
	_low.fractal_octaves = 4
	_low.seed = 23
	_fine.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_fine.fractal_type = FastNoiseLite.FRACTAL_NONE
	_fine.frequency = 0.16
	_fine.seed = 11
	build()


## 高度，以及比水面高出多少。
func _shape_at(x: float, z: float) -> Vector2:
	var s := _curve.get_closest_offset(Vector3(x, 0.0, z))
	var c := _curve.sample_baked(s)
	var d := Vector2(x - c.x, z - c.z).length()
	var side := signf(z - c.z)
	var half := river.width * 0.5 * (1.0 + 0.16 * _fine.get_noise_2d(s * 1.3, side * 30.0) + 0.08 * _fine.get_noise_2d(s * 5.0, side * 60.0))
	if d < half:
		var k := d / half
		var bumps := 0.14 * _fine.get_noise_2d(x * 3.0, z * 3.0) + 0.36 * _fine.get_noise_2d(s * 0.9, 9.0)
		var below := -channel_depth * (1.0 - pow(k, 2.2)) * (0.86 + bumps)
		return Vector2(c.y + below, below)
	var u := d - half
	# 一侧是缓缓的卵石滩，另一侧是稍陡的草岸，沿河交替
	var gentle := smoothstep(-0.25, 0.35, _fine.get_noise_2d(s * 0.6, side * 90.0))
	var above := lerpf(0.42 * smoothstep(0.0, 0.9, u), 0.34 * smoothstep(0.0, 2.6, u), gentle) + 0.035 * minf(u, 60.0)
	above += (0.24 * _fine.get_noise_2d(x, z) + 0.08 * _fine.get_noise_2d(x * 2.6 + 40.0, z * 2.6)) * smoothstep(0.2, 2.6, u)
	above += 0.9 * _fine.get_noise_2d(x * 0.28 + 70.0, z * 0.28) * smoothstep(3.0, 14.0, u)
	above += (13.0 * _low.get_noise_2d(x, z) + 6.0) * smoothstep(10.0, 110.0, u) + 16.0 * smoothstep(90.0, 300.0, u)
	# 离河远的地方改用河谷的平均坡度：那里最近的河段会突然从一处跳到另一处，照着它算会出现一道断层
	return Vector2(lerpf(c.y, x * FALL, smoothstep(8.0, 60.0, u)) + above, above)


## 天气插件每次有变化都会调用：远山跟着变湿、积雪，草坡和树林跟着四季换颜色。
func _on_weather(weather: Dictionary) -> void:
	_tint_mountains(weather.get("season", 1.0))
	for key: StringName in [&"wetness", &"snow_cover"]:
		(mountain_material as ShaderMaterial).set_shader_parameter(key, weather.get(key, 0.0))


func _tint_mountains(season: float) -> void:
	if absf(season - _season) < 0.01:
		return
	_season = season
	var mountain := mountain_material as ShaderMaterial
	mountain.set_shader_parameter(&"grass_color", Color(0.30, 0.38, 0.15).lerp(Color(0.45, 0.38, 0.23), GrassProfile.season_dormancy(season)))
	# 远处的树林一半是松树：秋天只有另一半变黄，叶子落光后露出灰褐色的枝条
	var golden := smoothstep(2.1, 2.6, season) * (1.0 - smoothstep(2.75, 3.05, season))
	var bare := smoothstep(2.6, 3.0, season) if season >= 2.0 else 1.0 - smoothstep(0.2, 0.7, season)
	mountain.set_shader_parameter(&"forest_color", Color(0.13, 0.19, 0.10).lerp(Color(0.21, 0.19, 0.15), bare * 0.7).lerp(Color(0.42, 0.27, 0.09), golden * 0.7))
	# 冬天雪线降到半山腰，夏天只剩山顶
	var cold := smoothstep(2.5, 3.3, season) if season >= 2.0 else 1.0 - smoothstep(0.0, 0.8, season)
	mountain.set_shader_parameter(&"snow_line", lerpf(430.0, 270.0, cold))


func height_at(x: float, z: float) -> float:
	return _shape_at(x, z).x if _curve else 0.0


func build() -> void:
	if river == null or river.curve == null or not is_node_ready():
		return
	for child in get_children(true):
		if child.owner == null:
			child.queue_free()
	# 河道曲线换算到地形的坐标里，并预先烘焙好，多个线程才能同时查询
	_curve = Curve3D.new()
	_curve.bake_interval = 0.5
	var to_here := transform.affine_inverse() * river.transform
	for i in river.curve.point_count:
		_curve.add_point(to_here * river.curve.get_point_position(i), to_here.basis * river.curve.get_point_in(i), to_here.basis * river.curve.get_point_out(i))
	_curve.get_baked_length()
	_axis = PackedFloat32Array()
	var steps := roundi(CORE / CELL)
	for i in range(-steps, steps + 1):
		_axis.append(i * CELL)
	var outer := PackedFloat32Array()
	var at := CORE
	var gap := CELL
	while at < EDGE:
		gap *= 1.12
		at += gap
		outer.append(at)
	for v in outer:
		_axis.append(v)
		_axis.insert(0, -v)
	_build_ground()
	_build_mountains()


func _build_ground() -> void:
	var n := _axis.size()
	var rows := []
	rows.resize(n)
	var job := WorkerThreadPool.add_group_task(func(j: int) -> void:
		var row := PackedVector2Array()
		row.resize(n)
		for i in n:
			row[i] = _shape_at(_axis[i], _axis[j])
		rows[j] = row, n, -1, true)
	WorkerThreadPool.wait_for_group_task_completion(job)
	var parts := []
	parts.resize(n)
	job = WorkerThreadPool.add_group_task(func(j: int) -> void:
		var here: PackedVector2Array = rows[j]
		var back: PackedVector2Array = rows[maxi(j - 1, 0)]
		var front: PackedVector2Array = rows[mini(j + 1, n - 1)]
		var dz := _axis[mini(j + 1, n - 1)] - _axis[maxi(j - 1, 0)]
		var points := PackedVector3Array()
		var normals := PackedVector3Array()
		var colors := PackedColorArray()
		var index := PackedInt32Array()
		points.resize(n)
		normals.resize(n)
		colors.resize(n)
		for i in n:
			var a := maxi(i - 1, 0)
			var b := mini(i + 1, n - 1)
			var x := _axis[i]
			var z := _axis[j]
			var above := here[i].y
			points[i] = Vector3(x, here[i].x, z)
			normals[i] = Vector3(-(here[b].x - here[a].x) / (_axis[b] - _axis[a]), 1.0, -(front[i].x - back[i].x) / dz).normalized()
			# 顶点色：R 河滩卵石，G 湿润，B 在水下（grass_ground.gdshader 的第二层地表）
			var ragged := 0.05 * _fine.get_noise_2d(x * 5.0, z * 5.0) + 0.03 * _fine.get_noise_2d(x * 14.0, z * 14.0)
			colors[i] = Color(1.0 - smoothstep(0.05, 0.20, above + ragged), 1.0 - smoothstep(0.0, 0.07, above + ragged * 0.4), 1.0 - smoothstep(-0.07, -0.01, above))
		if j < n - 1:
			index.resize((n - 1) * 6)
			for i in n - 1:
				var q := j * n + i
				var k := i * 6
				index[k] = q
				index[k + 1] = q + 1
				index[k + 2] = q + n
				index[k + 3] = q + 1
				index[k + 4] = q + n + 1
				index[k + 5] = q + n
		parts[j] = [points, normals, colors, index], n, -1, true)
	WorkerThreadPool.wait_for_group_task_completion(job)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var kinds := [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_COLOR, Mesh.ARRAY_INDEX]
	for k in kinds.size():
		var whole: Variant = parts[0][k]
		for j in range(1, n):
			whole.append_array(parts[j][k])
		arrays[kinds[k]] = whole
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, ground_material)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF    # 起伏平缓，省下它在阴影里的绘制
	add_child(node, false, Node.INTERNAL_MODE_BACK)
	var shape := CollisionShape3D.new()
	shape.shape = mesh.create_trimesh_shape()
	add_child(shape, false, Node.INTERNAL_MODE_BACK)


## 远山：一圈脊状噪声。东西两侧留得低一些，看得见日出日落。
func _build_mountains() -> void:
	const AROUND := 480
	const RINGS := 52
	var ridge := FastNoiseLite.new()
	ridge.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	ridge.fractal_type = FastNoiseLite.FRACTAL_RIDGED
	ridge.fractal_octaves = 5
	ridge.frequency = 0.00085
	ridge.seed = 5
	var rows := []
	rows.resize(RINGS + 1)
	var job := WorkerThreadPool.add_group_task(func(r: int) -> void:
		var row := PackedVector3Array()
		row.resize(AROUND + 1)
		var f := float(r) / RINGS
		var far := 255.0 * pow(13.5, f)
		for i in AROUND + 1:
			var a := TAU * (i % AROUND) / AROUND
			var x := cos(a) * far
			var z := sin(a) * far
			var open := 0.42 + 0.58 * pow(absf(sin(a + 0.25)), 1.3)
			var k := ridge.get_noise_2d(x, z) * 0.5 + 0.5
			var h := (90.0 + 560.0 * k * k) * smoothstep(300.0, 1900.0, far) * open + 34.0 * _low.get_noise_2d(x * 0.35, z * 0.35) * smoothstep(255.0, 500.0, far)
			row[i] = Vector3(x, h + 10.0 * smoothstep(255.0, 420.0, far) - 14.0 * (1.0 - smoothstep(255.0, 330.0, far)), z)
		rows[r] = row, RINGS + 1, -1, true)
	WorkerThreadPool.wait_for_group_task_completion(job)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row: PackedVector3Array in rows:
		for p in row:
			st.add_vertex(p)
	for r in RINGS:
		for i in AROUND:
			var q := r * (AROUND + 1) + i
			for k: int in [q, q + AROUND + 1, q + 1, q + 1, q + AROUND + 1, q + AROUND + 2]:
				st.add_index(k)
	st.generate_normals()
	var node := MeshInstance3D.new()
	node.mesh = st.commit()
	node.material_override = mountain_material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node, false, Node.INTERNAL_MODE_BACK)
