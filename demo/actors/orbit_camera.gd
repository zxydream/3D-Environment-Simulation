extends Camera3D
## 环绕相机：左键/右键拖动旋转，滚轮或双指缩放。长时间不操作会缓慢环绕。

signal clicked(screen_position: Vector2)

@export var target: Node3D
@export var distance := 6.2
@export var yaw := 0.55
@export var pitch := 0.24
@export var auto_orbit := true
@export var min_distance := 1.2
@export var max_distance := 16.0
## 目标离场地中心超过这个范围后，镜头不再跟随。
@export var follow_range := Vector2(4.0, 4.0)
## 跟随目标的程度：0 = 始终看着场地中心，1 = 始终看着目标。
@export_range(0.0, 1.0, 0.01) var follow_amount := 0.55
@export var focus_height := 0.22
## 俯仰的下限（弧度）。负数 = 可以仰望天空。
@export var min_pitch := 0.03
## 有 height_at(x, z) 函数的地形：镜头不会钻到它下面。
@export var ground: Node3D
## 目标在起伏的地形上时，镜头跟着上下移动。
@export var follow_height := false

var _focus := Vector3.ZERO
var _yaw_now := 0.0
var _pitch_now := 0.0
var _dist_now := 0.0
var _press := Vector2.INF
var _moved := 0.0
var _idle := 0.0


func _init() -> void:
	# 相机每帧都在 _process 里移动，不能再叠加物理插值，否则画面会抖
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF


func _ready() -> void:
	_yaw_now = yaw
	_pitch_now = pitch
	_dist_now = distance
	_focus = _wanted_focus()
	_place()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			if event.pressed:
				_press = event.position
				_moved = 0.0
			else:
				if event.button_index == MOUSE_BUTTON_LEFT and _press != Vector2.INF and _moved < 6.0:
					clicked.emit(event.position)
				_press = Vector2.INF
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(0.92)
		elif event.pressed and event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(1.0 / 0.92)
	elif event is InputEventMouseMotion and _press != Vector2.INF:
		_moved += event.relative.length()
		if _moved >= 6.0:
			yaw -= event.relative.x * 0.0052
			pitch = clampf(pitch + event.relative.y * 0.0042, min_pitch, 1.45)
			_idle = 0.0
	elif event is InputEventMagnifyGesture:
		_zoom(1.0 / event.factor)
	elif event is InputEventPanGesture:
		_zoom(1.0 + event.delta.y * 0.03)


func _zoom(k: float) -> void:
	distance = clampf(distance * k, min_distance, max_distance)
	_idle = 0.0


func _wanted_focus() -> Vector3:
	var p := target.get_global_transform_interpolated().origin if target else Vector3.ZERO
	return Vector3(clampf(p.x, -follow_range.x, follow_range.x) * follow_amount, focus_height + (p.y if follow_height else 0.0), clampf(p.z, -follow_range.y, follow_range.y) * follow_amount)


func _process(delta: float) -> void:
	_idle += delta
	if auto_orbit and _idle > 4.0:
		yaw += delta * 0.045 * smoothstep(4.0, 7.0, _idle)
	var k := 1.0 - exp(-7.0 * delta)
	_yaw_now = lerpf(_yaw_now, yaw, k)
	_pitch_now = lerpf(_pitch_now, pitch, k)
	_dist_now = lerpf(_dist_now, distance, k)
	_focus = _focus.lerp(_wanted_focus(), 1.0 - exp(-2.5 * delta))
	_place()


func save_state() -> Dictionary:
	return {yaw = _yaw_now, pitch = _pitch_now, distance = _dist_now, focus = _focus}


func load_state(from: Dictionary) -> void:
	yaw = from.yaw
	pitch = from.pitch
	distance = from.distance
	_yaw_now = yaw
	_pitch_now = pitch
	_dist_now = distance
	_focus = from.focus
	_idle = 0.0
	_place()


func _place() -> void:
	var dir := Vector3(sin(_yaw_now) * cos(_pitch_now), sin(_pitch_now), cos(_yaw_now) * cos(_pitch_now))
	var at := _focus + dir * _dist_now
	if ground:
		at.y = maxf(at.y, ground.height_at(at.x, at.z) + 0.45)
	global_transform = Transform3D(Basis.looking_at(-dir), at)
