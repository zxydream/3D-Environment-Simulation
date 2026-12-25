extends Node3D
## 河流演示：River3D 与 GrassField3D 配合使用。草地会自动避开水面，两个插件互不依赖。

@export var river: River3D
@export var field: GrassField3D
@export var valley: Node3D
@export var day: Node3D
@export var ball: RigidBody3D
@export var camera: Camera3D
@export var hud: CanvasLayer
@export var sound: AmbientSound3D
@export var rocks: Array[Node3D] = []
@export var drifters: Array[RigidBody3D] = []

const MAX_THROWN := 12
const PIXEL_BUDGET := 4100000.0
const GRAVITY := 9.8
const QUALITY_NAMES: PackedStringArray = ["低", "中", "高"]
## 水的风格 -> 配套的草地风格、天空氛围（day_light.gd 的 Mood）
const PAIRS := {
	River3D.Style.CLEAR_STREAM: [GrassField3D.Style.MEADOW, 0],
	River3D.Style.DEEP_GREEN: [GrassField3D.Style.FLOWERS, 0],
	River3D.Style.MUDDY: [GrassField3D.Style.AUTUMN, 0],
	River3D.Style.TOON: [GrassField3D.Style.TOON_FIELD, 1],
	River3D.Style.LOW_POLY: [GrassField3D.Style.LOW_POLY, 3],
	River3D.Style.GLOW: [GrassField3D.Style.GLOW, 4],
}

var _thrown: Array[RigidBody3D] = []
var _stat_time := 0.0
var _frame_ms := 16.0
var _testing := false
var _vsync := DisplayServer.VSYNC_ENABLED
var _rain: GPUParticles3D
var _rain_now := 0.0
var _wet := 0.0
var _source := Vector3.ZERO
var _ball_real: Material
var _ball_styled := ShaderMaterial.new()


func _ready() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	camera.clicked.connect(_throw_ball)
	get_window().size_changed.connect(_fit_window)
	_fit_window()
	_source = river.to_global(river.curve.sample_baked(0.7))
	_ball_real = (ball.get_node("Mesh") as MeshInstance3D).material_override
	_ball_styled.shader = preload("actors/ball_styled.gdshader")
	_ball_styled.set_shader_parameter(&"color_a", Color(0.86, 0.22, 0.14))
	_ball_styled.set_shader_parameter(&"color_b", Color(0.95, 0.93, 0.88))
	river.rain_rise = 0.0    # 地块两端的水面剖面是固定高度，这里不涨水
	_build_panel()


func _exit_tree() -> void:
	if _testing:    # 测试途中切换了场景
		DisplayServer.window_set_vsync_mode(_vsync)


func _fit_window() -> void:
	var window := get_window()
	var ui := clampf(window.size.y / 900.0, 0.85, 3.0)
	if not is_equal_approx(window.content_scale_factor, ui):
		window.content_scale_factor = ui
	var k := clampf(sqrt(PIXEL_BUDGET / maxf(float(window.size.x) * window.size.y, 1.0)), 0.5, 1.0)
	get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if k < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
	get_viewport().scaling_3d_scale = k


func _build_panel() -> void:
	hud.add_title("河流")
	hud.add_style(River3D.style_names().slice(1), river.style - 1)
	hud.add_quality(QUALITY_NAMES, river.quality)
	hud.add_slider(&"flow", "流速", 0.0, 2.5, river.flow_speed, "%.1f 米/秒")
	hud.add_slider(&"clarity", "清澈度", 0.15, 5.0, river.look.clarity, "%.1f 米")
	hud.add_slider(&"ripple", "波纹", 0.0, 1.6, river.look.ripple_strength)
	hud.add_slider(&"foam", "泡沫", 0.0, 1.8, river.look.foam)
	hud.add_title("环境")
	hud.add_slider(&"hour", "时刻", 6.2, 17.9, day.hour, "%.1f 时")
	hud.add_slider(&"density", "草的密度", 0.0, 2.0, field.density, "%.1f 倍")
	hud.add_slider(&"volume", "音量", 0.0, 2.0, sound.volume)
	hud.add_check(&"rain", "下雨", false)
	hud.add_buttons({&"bench": "性能测试"})
	hud.add_buttons({&"meadow": "← 草地", &"weather": "天气 →"})
	hud.set_tips("点击水面 扔球　WASD 滚动小球　空格 跳跃　拖动 旋转视角　滚轮 缩放　Q / E 切换风格　1–3 画质　P 性能测试　Tab 收起面板")
	hud.quality_picked.connect(set_quality)
	hud.style_picked.connect(func(i: int) -> void: set_style(i + 1))
	hud.setting_changed.connect(_on_setting)
	hud.action.connect(_on_action)


func set_quality(i: int) -> void:
	river.quality = i as River3D.Quality
	hud.select_quality(i)


## 切换水的风格。真正换水只有 river.style 这一行，其余是让演示场景的草、天空、地形和石头配套。
func set_style(id: int) -> void:
	river.style = id as River3D.Style
	hud.select_style(id - 1)
	var pair: Array = PAIRS[id]
	field.style = pair[0]
	day.mood = pair[1]
	var look: int = field.profile.look
	var faceted := look == GrassProfile.Look.LOW_POLY
	for rock in rocks:
		rock.low_poly = faceted
	if valley.low_poly != faceted:
		valley.low_poly = faceted
		river.rebuild()    # 地形换了，重新探测河床；草地会跟着重新避让
	for m: ShaderMaterial in [valley.side_material, rocks[0].material]:
		m.set_shader_parameter(&"look", look)
	(ball.get_node("Mesh") as MeshInstance3D).material_override = _ball_styled if look > 0 else _ball_real
	_ball_styled.set_shader_parameter(&"flat_shaded", faceted)
	_ball_styled.set_shader_parameter(&"emission", Color(1.0, 0.42, 0.12) if river.look.glow > 0.0 else Color.BLACK)
	var cut: ShaderMaterial = valley.water_cut_material
	cut.set_shader_parameter(&"water_color", river.look.water_color)
	cut.set_shader_parameter(&"clarity", river.look.clarity)
	cut.set_shader_parameter(&"glow", river.look.glow)
	for key: StringName in [&"clarity", &"ripple", &"foam"]:
		hud.set_slider(key, {&"clarity": river.look.clarity, &"ripple": river.look.ripple_strength, &"foam": river.look.foam}[key])


func next_style(step: int) -> void:
	set_style(wrapi(maxi(river.style, 1) + step, 1, River3D.STYLE_FILES.size()))


func _on_setting(id: StringName, v: float) -> void:
	match id:
		&"flow": river.flow_speed = v
		&"clarity": river.look.clarity = v
		&"ripple": river.look.ripple_strength = v
		&"foam": river.look.foam = v
		&"hour": day.hour = v
		&"density": field.density = v
		&"volume": sound.volume = v
		&"rain": _set_rain(v > 0.5)


func _on_action(id: StringName) -> void:
	match id:
		&"bench": run_benchmark()
		&"meadow": get_tree().change_scene_to_file("res://demo/main.tscn")
		&"weather": get_tree().change_scene_to_file("res://demo/weather.tscn")


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	match (event as InputEventKey).physical_keycode:
		KEY_SPACE: _jump()
		KEY_R: ball.respawn()
		KEY_TAB: hud.toggle_panels()
		KEY_P: run_benchmark()
		KEY_H: hud.set_all_visible(not hud.visible)
		KEY_Q: next_style(-1)
		KEY_E: next_style(1)
		KEY_1: set_quality(0)
		KEY_2: set_quality(1)
		KEY_3: set_quality(2)


func _jump() -> void:
	if river.is_in_water(ball.global_position - Vector3.UP * 0.2):
		ball.linear_velocity.y = 3.6
	else:
		ball.jump()


# ------------------------------------------------------------------ 雨
# 雨丝只落在这块地上，所以用普通粒子。水面的雨圈、湿草是河流和草地自己画的：没有天气插件，也能直接告诉它们下雨了。

func _set_rain(on: bool) -> void:
	if _rain == null:
		var streak := QuadMesh.new()
		streak.size = Vector2(0.009, 0.42)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.albedo_color = Color(0.88, 0.93, 0.97, 0.34)
		streak.material = mat
		var process := ParticleProcessMaterial.new()
		process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
		process.emission_box_extents = Vector3(10.0, 0.5, 7.0)
		process.direction = Vector3(0.05, -1.0, 0.03)
		process.spread = 1.5
		process.initial_velocity_min = 8.5
		process.initial_velocity_max = 10.0
		process.gravity = Vector3.ZERO
		_rain = GPUParticles3D.new()
		_rain.amount = 1400
		_rain.lifetime = 0.62
		_rain.position.y = 5.8
		_rain.draw_pass_1 = streak
		_rain.process_material = process
		_rain.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY
		_rain.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_rain.visibility_aabb = AABB(Vector3(-11, -7, -8), Vector3(22, 8, 16))
		add_child(_rain)
	_rain.emitting = on


# ------------------------------------------------------------------ 物体

func _throw_ball(at: Vector2) -> void:
	var from := camera.project_ray_origin(at)
	var dir := camera.project_ray_normal(at)
	var body: RigidBody3D
	if _thrown.size() >= MAX_THROWN:
		body = _thrown.pop_front()
	else:
		body = _make_ball()
	_thrown.append(body)
	var start := from + dir * 0.6
	var velocity := dir * 8.0 + Vector3.UP * 1.4
	var hit := get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, from + dir * 60.0))
	if hit:
		var to: Vector3 = hit.position - start
		var time := clampf(to.length() / 6.5, 0.4, 1.0)
		velocity = to / time + Vector3.UP * GRAVITY * 0.5 * time
	body.global_position = start
	body.linear_velocity = velocity
	body.angular_velocity = Vector3.ZERO
	body.reset_physics_interpolation()


func _make_ball() -> RigidBody3D:
	var r := randf_range(0.10, 0.17)
	var body := RigidBody3D.new()
	body.mass = 1.2
	body.angular_damp = 1.2
	body.continuous_cd = true
	var shape := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = r
	shape.shape = sphere
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = r
	sm.height = r * 2.0
	sm.radial_segments = 32
	sm.rings = 16
	mesh.mesh = sm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color.from_hsv(fposmod(randf_range(-0.03, 0.08), 1.0), randf_range(0.6, 0.82), randf_range(0.75, 0.95))
	mat.roughness = 0.35
	mesh.material_override = mat
	body.add_child(mesh)
	body.add_child(GrassInteractor3D.new())
	add_child(body)
	return body


func _physics_process(_delta: float) -> void:
	# 漂出场地的物体回到源头
	for body in drifters:
		if body.global_position.y < -1.6 or absf(body.global_position.x) > 9.7:
			body.global_position = _source + Vector3(0.0, 0.25, randf_range(-0.7, 0.7))
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
			body.reset_physics_interpolation()
	for body in _thrown:
		if body.global_position.y < -8.0:
			body.sleeping = true
			body.global_position.y = -8.0


# ------------------------------------------------------------------ 性能

## 依次测试各档画质的真实帧时间（临时关闭垂直同步、固定镜头），并与"没有河"的画面对比，得出河流本身的开销。
func run_benchmark() -> void:
	if _testing:
		return
	_testing = true
	var before := river.quality
	var adapt := field.adaptive
	field.adaptive = false
	camera.set_process(false)
	_vsync = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var px := Vector2(get_window().size) * get_viewport().scaling_3d_scale
	var lines: PackedStringArray = ["性能测试　%s　%d×%d" % [RenderingServer.get_video_adapter_name(), px.x, px.y], ""]
	river.visible = false
	hud.notify_text("正在测试 没有河 …")
	var base := await _measure()
	lines.append("没有河　%.0f FPS　帧 %.2f ms　GPU %.2f ms" % [1000.0 / base.x, base.x, base.y])
	river.visible = true
	for q in 3:
		hud.notify_text("正在测试 %s …" % QUALITY_NAMES[q])
		set_quality(q)
		await river.rebuilt
		var m := await _measure()
		lines.append("%s　%.0f FPS　帧 %.2f ms　GPU %.2f ms　河流 +%.2f ms" % [QUALITY_NAMES[q], 1000.0 / m.x, m.x, m.y, maxf(m.y - base.y, 0.0)])
	DisplayServer.window_set_vsync_mode(_vsync)
	camera.set_process(true)
	field.adaptive = adapt
	set_quality(before)
	_testing = false
	print("\n".join(lines))
	hud.notify_text("\n".join(lines))
	await get_tree().create_timer(12.0).timeout
	if not _testing:
		hud.notify_text("")


## 平均帧时间、平均 GPU 时间（毫秒）。
func _measure() -> Vector2:
	await get_tree().create_timer(0.8).timeout
	var vp := get_viewport().get_viewport_rid()
	var frames := 0
	var gpu := 0.0
	var start := Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < 1500000:
		await get_tree().process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		frames += 1
	return Vector2((Time.get_ticks_usec() - start) / 1000.0 / frames, gpu / frames)


func _process(delta: float) -> void:
	var raining := _rain != null and _rain.emitting
	var rain := move_toward(_rain_now, 0.7 if raining else 0.0, delta * 0.6)
	var wet := move_toward(_wet, 1.0 if raining else 0.0, delta * (0.12 if raining else 0.05))
	if rain != _rain_now or wet != _wet:
		_rain_now = rain
		_wet = wet
		get_tree().call_group(&"weather_listener", &"_on_weather", {rain = rain, wetness = wet, puddles = wet})
	_frame_ms = lerpf(_frame_ms, delta * 1000.0, 0.06)
	_stat_time -= delta
	if _stat_time > 0.0 or not hud.visible:
		return
	_stat_time = 0.25
	var vp := get_viewport().get_viewport_rid()
	var s := river.get_statistics()
	hud.set_stats("%d FPS" % roundi(1000.0 / maxf(_frame_ms, 0.01)),
			"GPU %.2f ms · CPU %.2f ms\n河长 %.0f 米 · 分 %d 段 · 水里的物体 %d 个\n绘制调用 %d · 涟漪模拟 %s" % [
				RenderingServer.viewport_get_measured_render_time_gpu(vp),
				RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(),
				s.length, s.chunks, s.bodies,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				"运行中" if s.rippling else "休眠"])
