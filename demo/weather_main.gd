extends Node3D
## 天气演示：SkyWeather3D 带动草地、河流、树林、火、小生物和声音一起变化，随时可以存档、读档。
## 八个插件互不依赖，放进同一个场景就会自动配合。

@export var sky: SkyWeather3D
@export var river: River3D
@export var field: GrassField3D
@export var forest: TreeField3D
@export var heat: HeatField3D
@export var campfire: Campfire3D
@export var wildlife: Wildlife3D
@export var sound: AmbientSound3D
@export var save: WorldSave
@export var landscape: Node3D
@export var ball: RigidBody3D
@export var camera: Camera3D
@export var hud: CanvasLayer
@export var drifters: Array[RigidBody3D] = []
@export var rocks: Array[Node3D] = []

const PIXEL_BUDGET := 4100000.0
const DAY_MINUTES := 10.0        # 演示里的一天有多长
const RANGE := 30.0              # 木头漂出这个范围就送回上游
const BALL_RANGE := 24.0         # 小球再近一些，跟着它的镜头才不会离开草地
const SEASONS: PackedStringArray = ["春", "夏", "秋", "冬"]
const SEASON_PEAKS: Array[float] = [0.56, 1.5, 2.55, 3.5]      # 点季节按钮时换到哪一天：花开、盛夏、红叶、隆冬
const SEASON_DAYS := 0.5         # 季节流逝时，一季有几个游戏日（半天 = 5 分钟）
const STYLES: PackedStringArray = ["写实", "旷野卡通"]
const SLOTS: PackedStringArray = ["1", "2", "3"]

var _stat_time := 0.0
var _frame_ms := 16.0
var _testing := false
var _notice := 0          # 第几条提示，用来判断过期的提示还该不该收起
var _vsync := DisplayServer.VSYNC_ENABLED
var _calendar: Tween
var _slot := SLOTS[0]


func _ready() -> void:
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	get_window().size_changed.connect(_fit_window)
	_fit_window()
	_build_panel()


func _exit_tree() -> void:
	(rocks[0].material as ShaderMaterial).set_shader_parameter(&"look", 0)    # 石头的材质与河流场景共用
	if _testing:
		DisplayServer.window_set_vsync_mode(_vsync)


## 界面大小跟着窗口走；窗口像素太多时按较低分辨率渲染三维画面再放大。
func _fit_window() -> void:
	var window := get_window()
	var ui := clampf(window.size.y / 900.0, 0.85, 3.0)
	if not is_equal_approx(window.content_scale_factor, ui):
		window.content_scale_factor = ui
	var k := clampf(sqrt(PIXEL_BUDGET / maxf(float(window.size.x) * window.size.y, 1.0)), 0.5, 1.0)
	get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR if k < 0.99 else Viewport.SCALING_3D_MODE_BILINEAR
	get_viewport().scaling_3d_scale = k


func _build_panel() -> void:
	hud.add_title("天气")
	hud.add_choices(&"weather", SkyWeather3D.weather_names(), sky.weather, 4)
	hud.add_check(&"auto", "天气自己变化", sky.auto_change > 0.0)
	hud.add_buttons({&"bolt": "打一道闪"})
	hud.add_title("时间")
	hud.add_slider(&"hour", "时刻", 0.0, 24.0, sky.time_of_day, "%.1f 时")
	hud.add_check(&"flow", "时间流逝", sky.day_length > 0.0)
	hud.add_title("季节")
	hud.add_choices(&"season", SEASONS, int(sky.get_season()), 4)
	hud.add_slider(&"day", "日期", 1.0, 365.0, sky.day_of_year)
	hud.add_check(&"year", "季节流逝", sky.season_days > 0.0)
	hud.add_checks({&"forest": ["树林", true], &"wildlife": ["小生物", true]})
	hud.add_title("火与温度")
	hud.add_buttons({&"ignite": "点火", &"campfire": "篝火", &"restore": "恢复草木"})
	hud.add_title("声音")
	hud.add_slider(&"volume", "风雨水火", 0.0, 2.0, sound.volume)
	hud.add_slider(&"calls", "鸟叫虫叫", 0.0, 2.0, wildlife.bird_calls)
	hud.add_title("存档")
	hud.add_slots(SLOTS, 0)
	hud.add_title("画面")
	hud.add_style(STYLES, 0)
	hud.add_quality(PackedStringArray(["低", "中", "高"]), sky.quality)
	hud.add_buttons({&"bench": "性能测试"})
	hud.add_buttons({&"meadow": "← 草地", &"river": "← 河流"})
	hud.set_tips("WASD 滚动小球　空格 跳跃　拖动 旋转视角（往下拖可以仰望天空）　滚轮 缩放　1–7 切换天气　F 点火　C 篝火　T 打闪　K 存档　L 读档　P 性能测试　Tab 收起面板")
	hud.setting_changed.connect(_on_setting)
	hud.quality_picked.connect(set_quality)
	hud.style_picked.connect(set_style)
	hud.action.connect(_on_action)
	sky.season_changed.connect(func(i: int) -> void: hud.select_choice(&"season", i))
	sky.weather_changed.connect(func(w: int) -> void: hud.select_choice(&"weather", w))
	save.saving.connect(func(note: Dictionary) -> void: note.text = "%s %s %s" % [_date_text(), _hour_text(), SkyWeather3D.weather_names()[sky.weather]])
	save.loaded.connect(_on_loaded)
	_show_slot()


func set_quality(i: int) -> void:
	sky.quality = i as SkyWeather3D.Quality
	river.quality = i as River3D.Quality
	field.quality = i as GrassField3D.Quality
	forest.quality = i as TreeField3D.Quality
	heat.quality = i as HeatField3D.Quality
	wildlife.quality = i as Wildlife3D.Quality
	hud.select_quality(i)


## 几个插件各有各的风格参数，这里把它们一起换掉，再让演示用的石头、远山和小球配套。
func set_style(i: int) -> void:
	var toon := i == 1
	sky.style = SkyWeather3D.Style.TOON if toon else SkyWeather3D.Style.REALISTIC
	field.style = GrassField3D.Style.TOON_FIELD if toon else GrassField3D.Style.MEADOW
	forest.style = TreeField3D.Style.TOON if toon else TreeField3D.Style.REALISTIC
	river.style = River3D.Style.TOON if toon else River3D.Style.CLEAR_STREAM
	heat.look = i
	campfire.look = i
	wildlife.style = i as Wildlife3D.Style
	for m: ShaderMaterial in [rocks[0].material, landscape.mountain_material]:
		m.set_shader_parameter(&"look", i)
	hud.select_style(i)


func set_weather(i: int) -> void:
	sky.weather = i
	hud.select_choice(&"weather", i)


func _on_setting(id: StringName, v: float) -> void:
	match id:
		&"weather": sky.weather = int(v)
		&"hour": sky.time_of_day = v
		&"flow": sky.day_length = DAY_MINUTES if v > 0.5 else 0.0
		&"forest": forest.visible = v > 0.5
		&"wildlife": wildlife.visible = v > 0.5
		&"season": _go_to_season(int(v))
		&"day":
			if _calendar:
				_calendar.kill()
			sky.day_of_year = v
		&"year":
			sky.season_days = SEASON_DAYS if v > 0.5 else 0.0
			if v > 0.5 and sky.day_length <= 0.0:
				_tell("时间停着。打开“时间流逝”，季节才会走")
		&"volume": sound.volume = v
		&"calls":
			wildlife.bird_calls = v
			wildlife.insect_calls = v
		&"slot":
			_slot = SLOTS[int(v)]
			_show_slot()
		&"auto": sky.auto_change = 1.0 if v > 0.5 else 0.0


## 日历往前快翻几秒，看得到花开叶落的过程。
func _go_to_season(i: int) -> void:
	if _calendar:
		_calendar.kill()
	var from := sky.get_season()
	var ahead := fposmod(SEASON_PEAKS[i] - from, 4.0)
	_calendar = create_tween()
	_calendar.tween_method(func(x: float) -> void: sky.set_season(from + x), 0.0, ahead, 1.0 + ahead * 1.5)


func _on_action(id: StringName) -> void:
	match id:
		&"bolt": sky.strike_lightning(randf_range(500.0, 1400.0))
		&"ignite": _ignite()
		&"campfire": campfire.lit = not campfire.lit
		&"restore": heat.restore()
		&"save": _save_game()
		&"load": _load_game()
		&"bench": run_benchmark()
		&"meadow": get_tree().change_scene_to_file("res://demo/main.tscn")
		&"river": get_tree().change_scene_to_file("res://demo/river.tscn")


func _unhandled_key_input(event: InputEvent) -> void:
	if not event.is_pressed() or event.is_echo():
		return
	var key := (event as InputEventKey).physical_keycode
	if key >= KEY_1 and key <= KEY_7:
		set_weather(key - KEY_1)
	match key:
		KEY_SPACE: _jump()
		KEY_R: ball.respawn()
		KEY_F: _ignite()
		KEY_C: _on_action(&"campfire")
		KEY_T: _on_action(&"bolt")
		KEY_K: _save_game()
		KEY_L: _load_game()
		KEY_TAB: hud.toggle_panels()
		KEY_P: run_benchmark()
		KEY_H: hud.set_all_visible(not hud.visible)


func _jump() -> void:
	if river.is_in_water(ball.global_position - Vector3.UP * 0.2):
		ball.linear_velocity.y = 3.6
	else:
		ball.jump()


## 点着小球前面一米多的草。雪地和雨里点不着，要说明原因，不然像是按键坏了。
func _ignite() -> void:
	var ahead := -camera.global_basis.z
	ahead.y = 0.0
	var spot := ball.global_position + ahead.normalized() * 1.4
	if heat.ignite(spot):
		return
	if sky.state.rain > heat.rain_to_douse:
		_tell("雨太大，点不着")
	elif sky.snow_cover > 0.3:
		_tell("草被雪盖住了，点不着。篝火（C）可以把雪化开")
	else:
		_tell("这里没有可以烧的草")


# ------------------------------------------------------------------ 存档

func _save_game() -> void:
	if _testing or save.is_loading():
		return
	var error: Error = await save.save_game(_slot)
	_tell("已存到档位 %s" % _slot if error == OK else "没存上：%s" % error_string(error))
	_show_slot()


func _load_game() -> void:
	if not _testing:
		save.load_game(_slot)


func _on_loaded(slot: String, error: Error) -> void:
	match error:
		OK: _tell("已读取档位 %s" % slot)
		ERR_FILE_NOT_FOUND: _tell("档位 %s 还是空的。按 K 存一个" % slot)
		ERR_FILE_CORRUPT: _tell("档位 %s 的文件坏了，读不出来" % slot)
		_: _tell("读不了档位 %s：%s" % [slot, error_string(error)])


## 选中的档位里有什么：存的时间，当时游戏里的日期、时刻和天气。
func _show_slot() -> void:
	var text := "还是空的"
	for one in await save.list_saves():
		if one.slot == _slot:
			var bias: int = Time.get_time_zone_from_system().bias
			text = Time.get_datetime_string_from_unix_time(one.time + bias * 60, true).substr(5, 11) + " 存的　" + str(one.note.get("text", "")) if one.error == OK else "文件坏了"
	hud.set_slot_note(text)


## 演示自己的开关也存下来。时间走不走、天气换不换属于设置，插件不会替我们存。
func save_state() -> Dictionary:
	return {flow = sky.day_length > 0.0, auto = sky.auto_change > 0.0, year = sky.season_days > 0.0, forest = forest.visible, wildlife = wildlife.visible}


func load_state(from: Dictionary) -> void:
	if _calendar:
		_calendar.kill()
	sky.day_length = DAY_MINUTES if from.flow else 0.0
	sky.auto_change = 1.0 if from.auto else 0.0
	sky.season_days = SEASON_DAYS if from.year else 0.0
	forest.visible = from.forest
	wildlife.visible = from.wildlife
	for id: StringName in from:
		hud.set_check(id, from[id])


func _tell(text: String) -> void:
	_notice += 1
	var mine := _notice
	hud.notify_text(text)
	await get_tree().create_timer(2.0).timeout
	if mine == _notice and not _testing:
		hud.notify_text("")


func _date_text() -> String:
	var date := Time.get_date_dict_from_unix_time(int(sky.day_of_year - 1.0) * 86400)      # 1970 年不是闰年，第一天正好是 1 月 1 日
	return "%d月%d日" % [date.month, date.day]


func _hour_text() -> String:
	return "%02d:%02d" % [int(sky.time_of_day), int(fposmod(sky.time_of_day, 1.0) * 60.0)]


func _physics_process(_delta: float) -> void:
	# 漂远的木头回到上游
	for body in drifters:
		if body.global_position.x > RANGE or absf(body.global_position.z) > RANGE:
			var s := river.curve.get_closest_offset(river.to_local(Vector3(-RANGE + 2.0, 0.0, -4.0)))
			body.global_position = river.to_global(river.curve.sample_baked(s)) + Vector3(randf_range(-2.0, 2.0), 0.3, randf_range(-1.0, 1.0))
			body.linear_velocity = Vector3.ZERO
			body.angular_velocity = Vector3.ZERO
			body.reset_physics_interpolation()
	if maxf(absf(ball.global_position.x), absf(ball.global_position.z)) > BALL_RANGE:
		ball.respawn()


func _process(delta: float) -> void:
	_frame_ms = lerpf(_frame_ms, delta * 1000.0, 0.06)
	_stat_time -= delta
	if _stat_time > 0.0 or not hud.visible:
		return
	_stat_time = 0.25
	var vp := get_viewport().get_viewport_rid()
	hud.show_value(&"hour", sky.time_of_day, _hour_text())
	hud.show_value(&"day", sky.day_of_year, _date_text())
	var around := wildlife.get_present_kinds()
	var heard := wildlife.get_audible_kinds()
	hud.set_stats("%d FPS" % roundi(1000.0 / maxf(_frame_ms, 0.01)),
			"GPU %.2f ms · CPU %.2f ms\n气温 %.0f℃ · 河面结冰 %d%%\n地面湿度 %d%% · 积水 %d%% · 积雪 %d%%\n风速 %.1f 米/秒 · 绘制调用 %d\n小生物：%s\n在叫：%s" % [
				RenderingServer.viewport_get_measured_render_time_gpu(vp),
				RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(),
				sky.temperature, roundi(river.get_ice() * 100.0),
				roundi(sky.wetness * 100.0), roundi(sky.puddles * 100.0), roundi(sky.snow_cover * 100.0), sky.get_wind().length(),
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
				"、".join(around) if around else "这会儿没有",
				"、".join(heard) if heard else "这会儿很安静"])


# ------------------------------------------------------------------ 性能

## 依次测试几种天气的真实帧时间（临时关闭垂直同步、固定镜头）。
func run_benchmark() -> void:
	if _testing:
		return
	_testing = true
	var before := sky.weather
	var flow := sky.day_length
	var change := sky.auto_change
	var adapt := field.adaptive
	field.adaptive = false
	sky.day_length = 0.0
	sky.auto_change = 0.0
	camera.set_process(false)
	_vsync = DisplayServer.window_get_vsync_mode()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var px := Vector2(get_window().size) * get_viewport().scaling_3d_scale
	var lines: PackedStringArray = ["性能测试　%s　%d×%d" % [RenderingServer.get_video_adapter_name(), px.x, px.y], ""]
	for w: int in [SkyWeather3D.Weather.CLEAR, SkyWeather3D.Weather.CLOUDY, SkyWeather3D.Weather.RAIN, SkyWeather3D.Weather.STORM, SkyWeather3D.Weather.SNOW]:
		hud.notify_text("正在测试 %s …" % SkyWeather3D.weather_names()[w])
		sky.jump_to(w)
		await get_tree().create_timer(1.0).timeout
		var m := await _measure()
		lines.append("%s　%.0f FPS　帧 %.2f ms　GPU %.2f ms" % [SkyWeather3D.weather_names()[w], 1000.0 / m.x, m.x, m.y])
	# 晴天再测一次没有树的，差值就是树林的开销
	sky.jump_to(SkyWeather3D.Weather.CLEAR)
	var had := forest.visible
	for on: bool in [false, true]:
		forest.visible = on
		await get_tree().create_timer(0.6).timeout
		var m := await _measure()
		lines.append("晴，%s　帧 %.2f ms　GPU %.2f ms" % ["有树" if on else "没有树", m.x, m.y])
	forest.visible = had
	lines.append("树 %d 棵" % forest.get_tree_count())
	# 草地大片着火的时候
	heat.restore()
	for p: Vector2 in [Vector2(-1, 6), Vector2(-6, 9), Vector2(2, 9), Vector2(-4, 3.5)]:
		heat.ignite(Vector3(p.x, 0.0, p.y), 1.2)
	await get_tree().create_timer(5.0).timeout
	var burning := await _measure()
	lines.append("晴，%d 格草在烧　帧 %.2f ms　GPU %.2f ms" % [heat.get_statistics().burning, burning.x, burning.y])
	heat.restore()
	DisplayServer.window_set_vsync_mode(_vsync)
	camera.set_process(true)
	field.adaptive = adapt
	sky.day_length = flow
	sky.auto_change = change
	sky.jump_to(before)
	_testing = false
	print("\n".join(lines))
	hud.notify_text("\n".join(lines))
	await get_tree().create_timer(12.0).timeout
	if not _testing:
		hud.notify_text("")


## 平均帧时间、平均 GPU 时间（毫秒）。
func _measure() -> Vector2:
	var vp := get_viewport().get_viewport_rid()
	var frames := 0
	var gpu := 0.0
	var start := Time.get_ticks_usec()
	while Time.get_ticks_usec() - start < 1500000:
		await get_tree().process_frame
		gpu += RenderingServer.viewport_get_measured_render_time_gpu(vp)
		frames += 1
	return Vector2((Time.get_ticks_usec() - start) / 1000.0 / frames, gpu / frames)
