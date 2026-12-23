extends RigidBody3D
## 可操控的小球：WASD / 方向键滚动，空格跳跃。落地时在草地上激起一圈冲击波。

@export var torque := 5.5
@export var push := 5.0
@export var jump_speed := 4.3
@export var field: GrassField3D

var _spawn := Transform3D.IDENTITY
var _last_velocity := Vector3.ZERO
var _grounded := false
var _cooldown := 0.0


func _ready() -> void:
	_spawn = global_transform
	contact_monitor = true
	max_contacts_reported = 4


func is_steered() -> bool:
	return _input_vector() != Vector2.ZERO


func _input_vector() -> Vector2:
	var v := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP): v.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN): v.y += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT): v.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT): v.x += 1.0
	return v.limit_length(1.0)


func _physics_process(delta: float) -> void:
	_cooldown = maxf(_cooldown - delta, 0.0)
	var cam := get_viewport().get_camera_3d()
	var input := _input_vector()
	if cam and input != Vector2.ZERO:
		var right := cam.global_basis.x
		right.y = 0.0
		var back := cam.global_basis.z
		back.y = 0.0
		var dir := (right.normalized() * input.x + back.normalized() * input.y).normalized()
		apply_torque(Vector3.UP.cross(dir) * torque)
		apply_central_force(dir * push)
	if global_position.y < -5.0:
		respawn()


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_grounded = state.get_contact_count() > 0
	if _grounded and _last_velocity.y < -2.2 and _cooldown <= 0.0 and field:
		var impact := -_last_velocity.y
		field.add_shockwave(state.transform.origin, 0.9 + impact * 0.32, clampf(impact * 0.17, 0.2, 1.0))
		_cooldown = 0.25
	_last_velocity = state.linear_velocity


func jump() -> void:
	if _grounded:
		linear_velocity.y = jump_speed


func respawn() -> void:
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	global_transform = _spawn
	reset_physics_interpolation()
