extends RefCounted
## 天上的鸟和蝙蝠：燕子、蝙蝠贴着地面穿梭，鹰和寒鸦盘旋，雁群排成人字飞过。
## 整群的行程由着色器算，脚本只管它们什么时候来、什么时候走。

enum Flight { PERCH, SWOOP, CIRCLE, VEE }

## beat 每秒扇几下、扇幅；glide 滑翔的比例；dihedral 翅膀上翘；radius 活动半径；turn 角速度；scatter 掠飞时乱晃的幅度、盘旋时散开的弧度；
## heights 离地最低、最高；far 从多远来；stay、away 每次待多少秒、隔多少秒再来
const HABITS := {
	swallow = {flight = Flight.SWOOP, beat = Vector2(6.0, 0.80), glide = 0.55, dihedral = -0.04, chord = 0.045, size = 1.4, radius = 21.0, turn = 0.42, scatter = 0.0,
			heights = Vector2(0.8, 9.0), far = 170.0, stay = Vector2(120, 260), away = Vector2(10, 30)},
	bat = {flight = Flight.SWOOP, beat = Vector2(9.0, 0.95), glide = 0.0, dihedral = 0.05, chord = 0.07, size = 1.7, radius = 9.0, turn = 0.62, scatter = 0.55,
			heights = Vector2(2.0, 6.0), far = 90.0, stay = Vector2(90, 200), away = Vector2(10, 40)},
	hawk = {flight = Flight.CIRCLE, beat = Vector2(2.2, 0.50), glide = 0.95, dihedral = 0.11, chord = 0.28, size = 1.5, radius = 26.0, turn = 0.32, scatter = TAU,
			heights = Vector2(22.0, 32.0), far = 320.0, stay = Vector2(70, 150), away = Vector2(20, 60)},
	crow = {flight = Flight.CIRCLE, beat = Vector2(3.4, 0.62), glide = 0.45, dihedral = 0.10, chord = 0.18, size = 1.35, radius = 20.0, turn = 0.30, scatter = 1.5,
			heights = Vector2(7.0, 19.0), far = 220.0, stay = Vector2(60, 140), away = Vector2(15, 50)},
	goose = {flight = Flight.VEE, beat = Vector2(3.1, 0.52), glide = 0.0, dihedral = 0.06, chord = 0.28, size = 1.35, radius = 0.0, turn = 0.0, scatter = 0.0,
			heights = Vector2(30.0, 38.0), far = 330.0, stay = Vector2(44, 44), away = Vector2(25, 70)},
}
const GOOSE_SPEED := 15.0

var kind: StringName
var node := MultiMeshInstance3D.new()
var material := ShaderMaterial.new()
var goal := 0.0                      # 日历说现在该有多活跃
var presence := 0.0                  # 0 在很远的地方，1 已经到了

var _host: Wildlife3D
var _habit: Dictionary
var _visiting := false
var _until := 0.0                    # 到这个时刻就走，或者再来
var _center := Vector4.ZERO
var _tempo := Vector4.ZERO
var _heading := Vector3.ZERO
var _lead := Vector3.ZERO            # 头一只的随机数，用来算它在哪里


func _init(host: Wildlife3D, id: StringName, mesh: Mesh, shader: Shader, plumage: PackedVector3Array, count: int) -> void:
	_host = host
	kind = id
	_habit = HABITS[id]
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(id)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.custom_aabb = AABB(Vector3.ONE * -1.0, Vector3.ONE * 2.0)
	mm.instance_count = count
	for i in count:
		var luck := Vector3(rng.randf(), rng.randf(), rng.randf())
		if i == 0:
			_lead = luck
		mm.set_instance_transform(i, Transform3D(Basis(luck, Vector3(i, (i + 0.5) / count * 0.94, 0.0), Vector3.ZERO), Vector3.ZERO))
	material.shader = shader
	for key: StringName in [&"flight", &"beat", &"glide", &"dihedral", &"chord", &"size"]:
		material.set_shader_parameter(key, _habit[String(key)])
	material.set_shader_parameter(&"height_range", _habit.heights)
	material.set_shader_parameter(&"plumage", plumage)
	material.set_shader_parameter(&"presence", 0.0)
	host.adopt(node, mm, material)


func needs_ground() -> bool:
	return _habit.flight == Flight.SWOOP


## 每帧一次。返回要不要画。
func update(delta: float, eye: Vector3) -> bool:
	var now := _host.clock
	if not _visiting:
		if presence <= 0.0 and (goal < 0.04 or now < _until or needs_ground() and not _host.ground.ready):
			return false
		if presence <= 0.0:
			_arrive(eye)
	elif now > _until or goal < 0.02 and _habit.flight != Flight.VEE:      # 雁群飞过去就是了，不会半路消失
		_leave()
	if _habit.flight == Flight.VEE:
		return _visiting
	var rate := 1.0 / 15.0 if _visiting else -1.0 / 13.0
	presence = clampf(presence + rate * delta, 0.0, 1.0)
	material.set_shader_parameter(&"presence", presence)
	material.set_shader_parameter(&"arriving", rate if presence > 0.0 and presence < 1.0 else 0.0)
	if needs_ground():
		# 活动中心慢慢跟着镜头走，偏向镜头前方
		var ahead := _host.look_way
		var goal_at := Vector2(eye.x + ahead.x * _habit.radius * 0.7, eye.z + ahead.y * _habit.radius * 0.7)
		var at := Vector2(_center.x, _center.z)
		at = at.move_toward(goal_at, delta * clampf(at.distance_to(goal_at) * 0.25, 3.0, 25.0))
		_center = Vector4(at.x, 0.0, at.y, _center.w)
		material.set_shader_parameter(&"center", _center)
	return presence > 0.0 or _visiting


func _arrive(eye: Vector3) -> void:
	_visiting = true
	var stay: Vector2 = _habit.stay
	_until = _host.clock + randf_range(stay.x, stay.y)
	# 这一趟来几只，来了就不再变，免得在眼前忽然多一只少一只
	material.set_shader_parameter(&"activity", clampf(goal * _host.amount * _host.get_share(kind), 0.3 if kind != &"hawk" else 0.6, 1.0))
	var ahead := _host.look_way.rotated(randf_range(-0.6, 0.6))
	var turn: float = _habit.turn * (1.0 if randf() < 0.5 else -1.0)
	match _habit.flight:
		Flight.SWOOP:
			_center = Vector4(eye.x + ahead.x * 10.0, 0.0, eye.z + ahead.y * 10.0, _habit.radius)
		Flight.CIRCLE:
			var away := randf_range(80.0, 120.0) if kind == &"hawk" else randf_range(45.0, 75.0)
			var at := Vector2(eye.x, eye.z) + ahead * away
			_center = Vector4(at.x, maxf(_host.survey_height(at.x, at.y), eye.y - 10.0), at.y, _habit.radius)
		Flight.VEE:
			_fly_over(eye)
			return
	material.set_shader_parameter(&"center", _center)
	_set_tempo(Vector4(turn, _habit.scatter, ahead.angle() + randf_range(-1.2, 1.2), _habit.far))


func _set_tempo(v: Vector4) -> void:
	_tempo = v
	material.set_shader_parameter(&"tempo", v)


func _leave() -> void:
	_visiting = false
	var away: Vector2 = _habit.away
	# 天气、时辰不对才走的，等合适了很快就回来；待够了走的，过一阵再来
	_until = _host.clock + (randf_range(2.0, 8.0) if goal < 0.02 else randf_range(away.x, away.y) / clampf(goal, 0.25, 1.0))


## 雁群从地平线上飞来，从镜头看得见的那一侧经过。
func _fly_over(eye: Vector3) -> void:
	var south := Vector2(0.0, 1.0).rotated(deg_to_rad(_host.get_north()))
	var way := (south * _host.migration).rotated(randf_range(-0.18, 0.18))
	var side := Vector2(-way.y, way.x)
	if side.dot(_host.look_way) < 0.0:
		side = -side
	# 从侧面经过，仰角不到二十度：高过树梢，又不用抬头就看得见
	var offset := lerpf(45.0, 110.0, absf(side.dot(_host.look_way)))
	var from := Vector2(eye.x, eye.z) + side * offset - way * float(_habit.far)
	var heights: Vector2 = _habit.heights
	_center = Vector4(from.x, maxf(_host.survey_height(eye.x, eye.z), eye.y - 20.0) + randf_range(heights.x, heights.y), from.y, 0.0)
	presence = 0.0
	_heading = Vector3(way.x, 0.0, way.y)
	material.set_shader_parameter(&"presence", 1.0)
	material.set_shader_parameter(&"center", _center)
	material.set_shader_parameter(&"heading", _heading)
	_set_tempo(Vector4(GOOSE_SPEED, _host.clock, _habit.stay.x, 0.0))


## 时钟回到零点：正在天上的雁群接着飞。
func rebase(by: float) -> void:
	_until -= by
	if _habit.flight == Flight.VEE and _visiting:
		_set_tempo(_tempo - Vector4(0.0, by, 0.0, 0.0))


## 马上到位，不用等它们从远处飞来（刚进场景、换画质时）。
func settle(eye: Vector3) -> void:
	if goal >= 0.04 and _habit.flight != Flight.VEE and (not needs_ground() or _host.ground.ready):
		_arrive(eye)
		presence = 1.0


## 日历在快进：不该在的马上不见，该在的直接就位。雁群重新从地平线上来。
func catch_up(by: float, eye: Vector3) -> void:
	if _habit.flight == Flight.VEE:
		if _visiting:
			_visiting = false
			_until = _host.clock + randf_range(0.0, 4.0)
	elif goal < 0.02:
		presence = maxf(presence - by, 0.0)
	elif not _visiting:
		settle(eye)


func is_here() -> bool:
	return _visiting and (presence > 0.5 or _habit.flight == Flight.VEE)


## 头一只现在在哪里，叫声从那里来。和着色器里 path() 的算法一致，只是掠飞的不查地面高度。不在时返回 INF。
func voice_at() -> Vector3:
	if not is_here():
		return Vector3.INF
	var t := _host.clock
	var center := Vector3(_center.x, _center.y, _center.z)
	if _habit.flight == Flight.VEE:
		return center + _heading * ((t - _tempo.y) * _tempo.x)
	var s := _lead
	var heights: Vector2 = _habit.heights
	var at: Vector2
	if _habit.flight == Flight.SWOOP:
		var w := t * lerpf(0.85, 1.15, s.y) * _tempo.x + s.z * 90.0
		at = Vector2(sin(w + s.x * TAU) + 0.42 * sin(w * 2.17 + s.y * 20.0), 0.85 * cos(w * 0.91 + s.z * 7.0) + 0.38 * sin(w * 1.83 + s.x * 11.0)) * _center.w * lerpf(0.6, 1.0, s.x)
		center.y = _host.eye.y
	else:
		var r := _center.w * lerpf(0.55, 1.0, s.x)
		at = Vector2.from_angle(t * _tempo.x + s.z * _tempo.y + 0.45 * sin(t * 0.13 + s.y * 50.0)) * r
		at += Vector2(sin(t * 0.31 + s.y * 60.0), cos(t * 0.27 + s.x * 60.0)) * (r * 0.35 * minf(_tempo.y, 1.0)) + Vector2(sin(t * 0.05), cos(t * 0.043)) * (_center.w * 0.4)
	var gone := 1.0 - presence
	at += Vector2.from_angle(_tempo.z + (s.y - 0.5) * 0.9) * (gone * gone * _tempo.w)
	return center + Vector3(at.x, lerpf(heights.x, heights.y, s.y), at.y)
