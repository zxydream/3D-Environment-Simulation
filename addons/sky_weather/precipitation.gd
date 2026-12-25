@tool
extends Node3D
## 雨丝、雪花和水花。由 SkyWeather3D 自动创建和驱动。

const Probe := preload("ground_probe.gd")
const RAIN := preload("shaders/rain.gdshader")
const SPLASH := preload("shaders/splash.gdshader")
const SNOW := preload("shaders/snow.gdshader")
const SHEET := preload("shaders/rain_sheet.gdshader")
const FALL := preload("textures/fall_map.png")
const LIMIT := {rain = 14000, splash = 3200, snow = 18000}
const LOOP := 8.0                # 位移每 8 个盒子循环一次，与着色器里的八分之几对应

var probe := Probe.new()
var _parts := {}                 # 名称 -> MultiMeshInstance3D
var _boxes := {rain = Vector3(20.0, 14.0, 20.0), splash = Vector3(15.0, 14.0, 15.0), snow = Vector3(15.0, 9.0, 15.0)}
var _sheet: MeshInstance3D
var _fallen := {rain = Vector3.ZERO, snow = Vector3.ZERO}
var _clock := 0.0
var _sky_maps := {}


func _make(id: StringName, shader: Shader) -> MultiMeshInstance3D:
	var quad := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, 1, 0), Vector3(1, 1, 0), Vector3(1, -1, 0), Vector3(-1, -1, 0)])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
	quad.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.render_priority = 30              # 雨雪画在水面、玻璃等半透明物体之后，不会被它们盖掉
	mat.set_shader_parameter(&"box", _boxes[id])
	mat.set_shader_parameter(&"ground_map", probe.texture)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = quad
	mm.instance_count = LIMIT[id]
	var one := PackedFloat32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0])
	while one.size() < mm.instance_count * 12:
		one.append_array(one)
	one.resize(mm.instance_count * 12)
	mm.buffer = one
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	node.material_override = mat
	node.top_level = true
	node.custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5)    # 位置由着色器决定，永远不剔除
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(node, false, INTERNAL_MODE_BACK)
	_parts[id] = node
	return node


func _show(id: StringName, shader: Shader, amount: float) -> ShaderMaterial:
	var node: MultiMeshInstance3D = _parts.get(id)
	if amount <= 0.002:
		if node:
			node.visible = false
		return null
	if node == null:
		node = _make(id, shader)
	node.visible = true
	node.multimesh.visible_instance_count = clampi(int(LIMIT[id] * amount), 1, LIMIT[id])
	return node.material_override


## 提前建好第 part 样东西，并在画面上不可见地画一帧，让显卡把着色器编译好。
func prepare(part: int) -> void:
	if part == 3:
		if _sheet == null:
			_sheet = _make_sheet()
			(_sheet.material_override as ShaderMaterial).set_shader_parameter(&"opacity", 0.0)
		return
	var id: StringName = [&"rain", &"splash", &"snow"][part]
	if not _parts.has(id):
		# 只画一个，下一帧 advance() 会把它藏起来
		_make(id, [RAIN, SPLASH, SNOW][part]).multimesh.visible_instance_count = 1


## 每帧推进。amount 是用户定的数量倍率，share 是这一档画质画其中的几成，collide = false 时不检测地面。
func advance(delta: float, rain: float, snow: float, wind: Vector3, amount: float, share: float, collide: bool, flash: Vector3, layers: int) -> void:
	_clock = fposmod(_clock + delta, 1000.0)
	var far := smoothstep(0.0, 0.6, amount)
	amount *= share
	var window := probe.window if collide else Vector4.ZERO
	var fall := Vector3(wind.x * 0.75, -8.2, wind.z * 0.75)
	_step(&"rain", fall, delta)
	var mat := _show(&"rain", RAIN, clampf((0.15 + 0.85 * rain) * amount, 0.0, 1.0) if rain > 0.0 else 0.0)
	if mat:
		mat.set_shader_parameter(&"fallen", _fallen.rain)
		mat.set_shader_parameter(&"velocity", fall)
		mat.set_shader_parameter(&"opacity", 0.30 + 0.22 * rain)
		mat.set_shader_parameter(&"thickness", 0.0022 + 0.0016 * rain)
		mat.set_shader_parameter(&"ground_window", window)
		mat.set_shader_parameter(&"flash", flash)
	mat = _show(&"splash", SPLASH, clampf(rain * amount, 0.0, 1.0) if collide else 0.0)
	if mat:
		mat.set_shader_parameter(&"clock", _clock)
		mat.set_shader_parameter(&"opacity", 0.55)
		mat.set_shader_parameter(&"ground_window", window)
		mat.set_shader_parameter(&"flash", flash)
	var drift := Vector3(wind.x * 0.85, -1.15, wind.z * 0.85)
	_step(&"snow", drift, delta)
	if snow > rain:
		_show_sheet(smoothstep(0.0, 1.0, snow) * 0.75 * far, &"snow", drift, flash, layers, window)
	else:
		_show_sheet(smoothstep(0.1, 1.0, rain) * 0.42 * far, &"rain", fall, flash, layers, window)
	mat = _show(&"snow", SNOW, clampf((0.1 + 0.9 * snow) * amount, 0.0, 1.0) if snow > 0.0 else 0.0)
	if mat:
		mat.set_shader_parameter(&"fallen", _fallen.snow)
		mat.set_shader_parameter(&"velocity", drift)
		mat.set_shader_parameter(&"clock", _clock)
		mat.set_shader_parameter(&"ground_window", window)
		mat.set_shader_parameter(&"flash", flash)


## 远处的雨幕或雪幕。
func _show_sheet(strength: float, id: StringName, fall: Vector3, flash: Vector3, layers: int, window: Vector4) -> void:
	if strength <= 0.0:
		if _sheet:
			_sheet.visible = false
		return
	if _sheet == null:
		_sheet = _make_sheet()
	_sheet.visible = true
	var mat := _sheet.material_override as ShaderMaterial
	mat.set_shader_parameter(&"fallen", _fallen[id].y)
	mat.set_shader_parameter(&"period", _boxes[id].y * LOOP)
	mat.set_shader_parameter(&"velocity", fall)
	mat.set_shader_parameter(&"flakes", 1.0 if id == &"snow" else 0.0)
	mat.set_shader_parameter(&"opacity", strength)
	mat.set_shader_parameter(&"clock", _clock)
	mat.set_shader_parameter(&"flash", flash)
	mat.set_shader_parameter(&"layers", float(layers))
	mat.set_shader_parameter(&"ground_window", window)


## 雨幕的颜色取自天空，与天空共用几张贴图。
func share_sky(id: StringName, texture: Texture2D) -> void:
	_sky_maps[id] = texture
	if _sheet:
		(_sheet.material_override as ShaderMaterial).set_shader_parameter(id, texture)


func _make_sheet() -> MeshInstance3D:
	const AROUND := 48
	const ROWS: Array[Vector2] = [Vector2(-0.14, 0.0), Vector2(-0.01, 1.0), Vector2(0.55, 1.0), Vector2(1.15, 0.0)]    # 高度、浓度
	var points := PackedVector3Array()
	var uv := PackedVector2Array()
	var layer := PackedVector2Array()
	var index := PackedInt32Array()
	for ring in 2:
		for i in AROUND + 1:
			var d := Vector2.from_angle(TAU * i / AROUND)
			for r in ROWS.size():
				points.append(Vector3(d.x, ROWS[r].x, d.y))
				uv.append(Vector2(float(i) / AROUND, ROWS[r].y))
				layer.append(Vector2(1 - ring, 0.0))     # 先画远的
			if i < AROUND:
				for r in ROWS.size() - 1:
					var q := (ring * (AROUND + 1) + i) * ROWS.size() + r
					index.append_array(PackedInt32Array([q, q + ROWS.size(), q + 1, q + 1, q + ROWS.size(), q + ROWS.size() + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = layer
	arrays[Mesh.ARRAY_INDEX] = index
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var node := MeshInstance3D.new()
	node.mesh = mesh
	var mat := ShaderMaterial.new()
	mat.shader = SHEET
	mat.render_priority = 20
	mat.set_shader_parameter(&"fall_map", FALL)
	mat.set_shader_parameter(&"ground_map", probe.texture)
	for id: StringName in _sky_maps:
		mat.set_shader_parameter(id, _sky_maps[id])
	node.material_override = mat
	node.top_level = true
	node.custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(node, false, INTERNAL_MODE_BACK)
	return node


func _step(id: StringName, v: Vector3, delta: float) -> void:
	var p: Vector3 = _fallen[id] + v * delta
	var b: Vector3 = _boxes[id] * LOOP
	_fallen[id] = Vector3(fposmod(p.x, b.x), fposmod(p.y, b.y), fposmod(p.z, b.z))
