@tool
@icon("icons/campfire.svg")
class_name Campfire3D
extends Node3D
## 篝火：一圈石头、几根木柴、火焰和火光。点着以后，HeatField3D 会让周围的雪和冰慢慢融化。
## 单独使用也可以，只是不会融雪。不会引燃旁边的草。

signal lit_changed(lit: bool)

const Cards := preload("fire_cards.gd")

@export var lit := true: set = _set_lit
## 融雪的范围（米）。
@export_range(0.5, 15.0, 0.1, "suffix:m") var heat_radius := 4.0
@export_range(0.3, 3.0, 0.05) var fire_size := 1.0: set = _set_fire_size
## 大雨能不能浇灭它。屋檐下的篝火请关掉。
@export var rain_puts_out := true
@export_group("画面")
@export_range(0.0, 10.0, 0.05) var light_energy := 2.6
@export_range(1.0, 30.0, 0.5, "suffix:m") var light_range := 11.0: set = _set_light_range
## 火光投影。效果好，但开销明显，默认关闭。
@export var light_shadow := false: set = _set_light_shadow
@export_enum("写实", "卡通") var look := 0: set = _set_look

static var _mesh: ArrayMesh

var _cards: Cards
var _lamp: OmniLight3D
var _body: MeshInstance3D
var _power := 0.0
var _soaked := 0.0
var _rain := 0.0
var _wind := Vector2.ZERO
var _daylight := 0.8
var _time := 0.0


## HeatField3D 用它知道哪里热、多热。
func get_heat() -> Dictionary:
	return {position = global_position, radius = heat_radius, power = _power if is_visible_in_tree() else 0.0}


## 声音插件用它知道这里有火声。
func get_sounds(_listener: Vector3) -> Array[Dictionary]:
	if _power < 0.02 or not is_visible_in_tree():
		return []
	return [{kind = &"fire", id = get_instance_id(), position = global_position + Vector3.UP * 0.4, strength = 0.9 * _power * sqrt(fire_size), size = 2.2 * fire_size, reach = 32.0 * fire_size}]


## 草地插件会问：火堆底下不长草。
func blocks_grass_at(world_position: Vector3) -> bool:
	return Vector2(world_position.x - global_position.x, world_position.z - global_position.z).length() < 0.95 * fire_size


func get_bounds() -> AABB:
	return AABB(global_position - Vector3.ONE * 2.0 * fire_size, Vector3.ONE * 4.0 * fire_size)


## 交出会变化的状态：点没点着、火烧得多旺。存档用。
func save_state() -> Dictionary:
	return {lit = lit, power = _power, soaked = _soaked, time = _time}


## 恢复 save_state() 交出的状态，立刻到位。
func load_state(from: Dictionary) -> void:
	lit = from.get("lit", lit)
	_power = from.get("power", 1.0 if lit else 0.0)
	_soaked = from.get("soaked", 0.0)
	_time = from.get("time", _time)
	_push()
	_process(0.0)      # 火光也立刻跟上


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_ENTER_WORLD:
			add_to_group(&"saveable")
			add_to_group(&"heat_source")
			add_to_group(&"sound_source")
			add_to_group(&"grass_blocker")
			add_to_group(&"weather_listener")
			set_notify_transform(true)
			_build()
		NOTIFICATION_EXIT_WORLD, NOTIFICATION_PREDELETE:
			if _cards:
				_cards.free_rids()
				_cards = null
		NOTIFICATION_TRANSFORM_CHANGED, NOTIFICATION_VISIBILITY_CHANGED:
			if is_inside_tree() and _cards:
				_place_cards()


func _build() -> void:
	if _mesh == null:
		_mesh = _make_mesh()
	if _body == null:
		_body = MeshInstance3D.new()
		_body.mesh = _mesh
		add_child(_body, false, INTERNAL_MODE_BACK)
		_lamp = OmniLight3D.new()
		_lamp.light_color = Color(1.0, 0.56, 0.22)
		_lamp.omni_attenuation = 1.3
		_lamp.light_energy = 0.0
		add_child(_lamp, false, INTERNAL_MODE_BACK)
	_body.scale = Vector3.ONE * fire_size
	_lamp.position = Vector3.UP * 0.75 * fire_size
	_lamp.omni_range = light_range
	_lamp.shadow_enabled = light_shadow
	_cards = Cards.new(20, get_world_3d().scenario)
	_cards.material.set_shader_parameter(&"look", look)
	_cards.material.set_shader_parameter(&"thin_out", Vector2(25.0, 90.0))
	_power = 1.0 if lit else 0.0
	_place_cards()
	_push()


func _place_cards() -> void:
	_cards.clear()
	if not is_visible_in_tree():
		return
	var p := global_position
	for i in 7:
		var a := i * 2.4
		var r := (0.05 + 0.21 * (i % 3) * 0.5) * fire_size
		var s := (0.62 if i < 3 else 0.44) * fire_size
		_cards.add(Cards.Kind.FLAME, p + Vector3(cos(a) * r, -0.06 * fire_size, sin(a) * r), s, s * 2.0, 0.0, 0.0, 0.1 + i * 0.131)
	for i in 2:
		_cards.add(Cards.Kind.SMOKE, p + Vector3.UP * 0.9 * fire_size, 0.55 * fire_size, 4.5 * fire_size, 0.0, 0.0, 0.07 + i * 0.013)
	for i in 6:
		_cards.add(Cards.Kind.SPARK, p + Vector3.UP * 0.3 * fire_size, 1.0, 2.2 * fire_size, 0.0, 0.0, 0.02 + i * 0.019)


func _process(delta: float) -> void:
	if _cards == null:
		return
	if rain_puts_out and lit and not Engine.is_editor_hint():
		_soaked = clampf(_soaked + (_rain - 0.3) * delta / 6.0, 0.0, 1.0)      # 大雨十来秒浇灭
		if _soaked >= 1.0:
			lit = false
	var goal := 1.0 if lit else 0.0
	if _power != goal:
		_power = move_toward(_power, goal, delta / 2.0)
		_push()
	if _power > 0.0:
		_time = fposmod(_time + delta, 1000.0)
		_lamp.light_energy = light_energy * _power * (0.86 + 0.08 * sin(_time * 9.1) + 0.06 * sin(_time * 21.7) + 0.05 * sin(_time * 3.7))


func _push() -> void:
	if _cards == null:
		return
	_cards.material.set_shader_parameter(&"power", _power)
	_cards.material.set_shader_parameter(&"wind", _wind)
	_cards.material.set_shader_parameter(&"smoke_light", _daylight)
	_cards.set_visible(_power > 0.0 and is_visible_in_tree())
	_lamp.visible = _power > 0.0
	(_mesh.surface_get_material(2) as StandardMaterial3D).emission_energy_multiplier = 3.0
	_body.set_surface_override_material(2, null if _power > 0.05 else _mesh.surface_get_material(1))


func _on_weather(weather: Dictionary) -> void:
	_rain = weather.get("rain", 0.0)
	_wind = Vector2.from_angle(deg_to_rad(float(weather.get("wind_direction", 0.0)))) * float(weather.get("wind_speed", 0.0)) * 0.06
	_daylight = weather.get("daylight", 0.8)
	_push()


## 石头、木柴、炭火，一共三个材质。所有篝火共用同一份网格。
static func _make_mesh() -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var out := ArrayMesh.new()
	var stones := SurfaceTool.new()
	stones.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ball := SphereMesh.new()
	ball.radius = 0.5
	ball.height = 1.0
	ball.radial_segments = 9
	ball.rings = 5
	var arrays := ball.surface_get_arrays(0)
	for i in 10:
		var a := TAU * i / 10.0 + rng.randf_range(-0.08, 0.08)
		var s := Vector3(rng.randf_range(0.27, 0.36), rng.randf_range(0.19, 0.27), rng.randf_range(0.22, 0.30))
		var turn := Basis.from_euler(Vector3(rng.randf_range(-0.3, 0.3), rng.randf() * TAU, rng.randf_range(-0.3, 0.3))).scaled_local(s)
		var points: PackedVector3Array = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
		var phase := rng.randf() * 9.0
		for k in points.size():      # 每块石头凹凸不同
			var q := points[k]
			points[k] = q * (1.0 + 0.13 * sin(q.x * 7.0 + phase) + 0.12 * sin(q.z * 8.0 + q.y * 5.0 + phase * 2.0))
		var part := ArrayMesh.new()
		var b := arrays.duplicate()
		b[Mesh.ARRAY_VERTEX] = points
		b[Mesh.ARRAY_TANGENT] = null
		part.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, b)
		stones.append_from(part, 0, Transform3D(turn, Vector3(cos(a) * 0.62, 0.05, sin(a) * 0.62)))
	stones.generate_normals()
	stones.commit(out)
	var wood := SurfaceTool.new()
	wood.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 6:
		var log_mesh := CylinderMesh.new()
		log_mesh.top_radius = rng.randf_range(0.035, 0.05)
		log_mesh.bottom_radius = log_mesh.top_radius * 1.25
		log_mesh.height = rng.randf_range(0.62, 0.78)
		log_mesh.radial_segments = 8
		log_mesh.rings = 1
		var a := TAU * i / 6.0 + rng.randf_range(-0.2, 0.2)
		var from := Vector3(cos(a) * 0.40, 0.02, sin(a) * 0.40)
		var to := Vector3(cos(a + 0.5) * 0.05, 0.42, sin(a + 0.5) * 0.05)
		var up := (to - from).normalized()
		var side := up.cross(Vector3.UP).normalized()
		wood.append_from(log_mesh, 0, Transform3D(Basis(side, up, side.cross(up)), (from + to) * 0.5))
	wood.commit(out)
	var coals := SurfaceTool.new()
	coals.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in 12:
		var a := rng.randf() * TAU
		var r := sqrt(rng.randf()) * 0.34
		var turn := Basis.from_euler(Vector3(rng.randf(), rng.randf(), rng.randf()) * TAU).scaled_local(Vector3.ONE * rng.randf_range(0.07, 0.12))
		coals.append_from(ball, 0, Transform3D(turn, Vector3(cos(a) * r, 0.03, sin(a) * r)))
	coals.commit(out)
	for i in 3:
		var m := StandardMaterial3D.new()
		m.albedo_color = [Color(0.36, 0.35, 0.33), Color(0.13, 0.09, 0.065), Color(0.05, 0.03, 0.025)][i]
		m.roughness = 0.95
		if i == 2:
			m.emission_enabled = true
			m.emission = Color(1.0, 0.24, 0.04)
		out.surface_set_material(i, m)
	return out


func _set_lit(v: bool) -> void:
	if lit == v:
		return
	lit = v
	_soaked = 0.0
	lit_changed.emit(v)


func _set_fire_size(v: float) -> void:
	fire_size = v
	if _cards:
		_body.scale = Vector3.ONE * v
		_lamp.position = Vector3.UP * 0.75 * v
		_place_cards()


func _set_light_range(v: float) -> void:
	light_range = v
	if _lamp:
		_lamp.omni_range = v


func _set_light_shadow(v: bool) -> void:
	light_shadow = v
	if _lamp:
		_lamp.shadow_enabled = v


func _set_look(v: int) -> void:
	look = v
	if _cards:
		_cards.material.set_shader_parameter(&"look", v)
