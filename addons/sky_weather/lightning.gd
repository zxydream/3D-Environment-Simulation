@tool
extends MeshInstance3D
## 一道闪电：随机生成主干和分叉，闪几下就消失。由 SkyWeather3D 自动创建和驱动。

const SHADER := preload("shaders/lightning.gdshader")

var level := 0.0                 # 此刻的亮度，0–1
var direction := Vector3.UP      # 从镜头指向闪电
var distance := 1000.0           # 假想的距离（米），决定亮度和雷声的延迟
var _strokes := PackedVector2Array()    # (时刻, 强度)
var _age := 100.0
var _bolt := false
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	_rng.randomize()
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	top_level = true
	visible = false
	custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5)
	var m := ShaderMaterial.new()
	m.shader = SHADER
	material_override = m


func is_active() -> bool:
	return _age < 1.2


## eye 是镜头位置，toward 是水平方向，far 是镜头的远裁剪面。bolt = false 时只有云里闪光。
func strike(eye: Vector3, toward: Vector2, away: float, cloud_base: float, bolt: bool, far: float) -> void:
	_age = 0.0
	_bolt = bolt
	distance = away
	_strokes.clear()
	var t := 0.0
	for i in _rng.randi_range(2, 4):
		_strokes.append(Vector2(t, 1.0 if i == 0 else _rng.randf_range(0.35, 0.95)))
		t += _rng.randf_range(0.06, 0.16)
	# 远裁剪面不够远时按比例缩小、挪近，看上去大小不变
	var shown := minf(away, far * 0.85)
	var k := shown / away
	var foot := eye + Vector3(toward.x, 0.0, toward.y) * shown - Vector3.UP * minf(eye.y, 60.0)
	var top := foot + Vector3(_rng.randf_range(-0.25, 0.25) * cloud_base, cloud_base, _rng.randf_range(-0.25, 0.25) * cloud_base) * k
	direction = (top.lerp(foot, 0.25) - eye).normalized()
	if bolt:
		mesh = _build(top, foot, cloud_base * k)
	visible = bolt


## 提前画一帧不发光的闪电，让显卡把着色器编译好。下一次 advance() 会把它藏起来。
func prepare() -> void:
	mesh = _build(Vector3.UP * 1000.0, Vector3.ZERO, 1000.0)
	(material_override as ShaderMaterial).set_shader_parameter(&"power", 0.0)
	_bolt = true
	visible = true


func advance(delta: float) -> void:
	_age += delta
	level = 0.0
	for s in _strokes:
		var dt := _age - s.x
		if dt >= 0.0:
			level += s.y * exp(-dt / 0.055)
	level = minf(level, 1.3)
	if _bolt:
		visible = _age < 0.7 and level > 0.01
		(material_override as ShaderMaterial).set_shader_parameter(&"power", level * 26.0)


func _build(top: Vector3, foot: Vector3, height: float) -> ArrayMesh:
	var lines: Array[Dictionary] = []
	var trunk := _jag(top, foot, 6, height * 0.11)
	lines.append({points = trunk, wide = 1.0, bright = 1.0})
	for i in _rng.randi_range(5, 8):
		var at := _rng.randi_range(4, trunk.size() - 12)
		var from := trunk[at]
		var down := (foot - top).normalized()
		var out := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.2, 0.2), _rng.randf_range(-1, 1)).normalized()
		var length := height * _rng.randf_range(0.10, 0.36) * (1.0 - float(at) / trunk.size() * 0.5)
		var branch := _jag(from, from + (down * 0.75 + out * 0.75).normalized() * length, 4, length * 0.16)
		lines.append({points = branch, wide = 0.45, bright = 0.42})
		if _rng.randf() < 0.6:
			var b := branch[_rng.randi_range(4, branch.size() - 4)]
			lines.append({points = _jag(b, b + (down * 0.6 - out * 0.5).normalized() * length * 0.5, 3, length * 0.07), wide = 0.25, bright = 0.24})
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var index := PackedInt32Array()
	for line in lines:
		var p: PackedVector3Array = line.points
		var first := points.size()
		for i in p.size():
			var along := (p[mini(i + 1, p.size() - 1)] - p[maxi(i - 1, 0)]).normalized()
			var t := float(i) / (p.size() - 1)
			var fade: float = line.bright * (smoothstep(0.0, 0.12, t) if line.wide == 1.0 else 1.0 - t * 0.8)
			for side in [-1.0, 1.0]:
				points.append(p[i])
				normals.append(along)
				uv.append(Vector2(side, line.wide * (1.0 - t * 0.35)))
				uv2.append(Vector2(fade, 0.0))
			if i > 0:
				var q := first + i * 2
				index.append_array(PackedInt32Array([q - 2, q - 1, q, q, q - 1, q + 1]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	arrays[Mesh.ARRAY_INDEX] = index
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


## 反复取中点并随机偏移，得到一条锯齿线。
func _jag(a: Vector3, b: Vector3, rounds: int, amount: float) -> PackedVector3Array:
	var line := PackedVector3Array([a, b])
	for r in rounds:
		var next := PackedVector3Array()
		for i in line.size() - 1:
			next.append(line[i])
			var d := Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-0.35, 0.35), _rng.randf_range(-1, 1))
			next.append((line[i] + line[i + 1]) * 0.5 + d * amount)
		next.append(line[-1])
		line = next
		amount *= 0.52
	return line
