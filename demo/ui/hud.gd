extends CanvasLayer
## 演示面板：左上性能，右侧参数，底部操作提示。界面全部由脚本生成，不影响草地插件。

signal quality_picked(index: int)
signal style_picked(index: int)
signal action(name: StringName)
signal setting_changed(name: StringName, value: float)

const ACCENT := Color(0.66, 0.86, 0.42)

var _stats: Label
var _fps: Label
var _panel: PanelContainer
var _box: VBoxContainer
var _help: PanelContainer
var _tips: Label
var _notice: Label
var _quality: OptionButton
var _style: OptionButton
var _sliders := {}
var _choices := {}
var _checks := {}
var _slot_note: Label


func _ready() -> void:
	layer = 10
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var left := _make_panel()
	left.position = Vector2(16, 16)
	root.add_child(left)
	var lv := VBoxContainer.new()
	lv.add_theme_constant_override("separation", 2)
	left.add_child(lv)
	_fps = _label("-- FPS", 22, Color.WHITE)
	lv.add_child(_fps)
	_stats = _label("", 13, Color(1, 1, 1, 0.78))
	lv.add_child(_stats)

	_panel = _make_panel()
	_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
	_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_panel.custom_minimum_size.x = 268
	root.add_child(_panel)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 7)
	_panel.add_child(_box)

	_help = _make_panel()
	_tips = _label("", 13, Color(1, 1, 1, 0.85))
	_tips.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_help.add_child(_tips)
	_help.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 14)
	_help.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_help.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(_help)

	_notice = _label("", 15, Color.WHITE)
	_notice.add_theme_constant_override("line_spacing", 5)
	var np := _make_panel()
	np.add_child(_notice)
	np.set_anchors_and_offsets_preset(Control.PRESET_CENTER, Control.PRESET_MODE_MINSIZE)
	np.grow_horizontal = Control.GROW_DIRECTION_BOTH
	np.grow_vertical = Control.GROW_DIRECTION_BOTH
	np.visible = false
	root.add_child(np)


func _make_panel() -> PanelContainer:
	var p := PanelContainer.new()
	var s := StyleBoxFlat.new()
	s.bg_color = Color(0.05, 0.07, 0.05, 0.56)
	s.set_corner_radius_all(8)
	s.content_margin_left = 14
	s.content_margin_right = 14
	s.content_margin_top = 10
	s.content_margin_bottom = 12
	p.add_theme_stylebox_override("panel", s)
	return p


func _label(text: String, font_size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", font_size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.5))
	return l


func set_tips(text: String) -> void:
	_tips.text = text


func add_title(text: String) -> void:
	var l := _label(text, 12, ACCENT)
	_box.add_child(l)


func add_slider(id: StringName, text: String, from: float, to: float, value: float, format := "%.2f") -> void:
	var row := HBoxContainer.new()
	var name_label := _label(text, 13, Color(1, 1, 1, 0.9))
	name_label.custom_minimum_size.x = 66
	row.add_child(name_label)
	var slider := HSlider.new()
	slider.min_value = from
	slider.max_value = to
	slider.step = 0.0
	slider.value = value
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.focus_mode = Control.FOCUS_NONE
	row.add_child(slider)
	var num := _label(format % value, 12, Color(1, 1, 1, 0.65))
	num.custom_minimum_size.x = 56
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(num)
	slider.value_changed.connect(func(v: float) -> void:
		num.text = format % v
		setting_changed.emit(id, v))
	_sliders[id] = slider
	_box.add_child(row)


func set_slider(id: StringName, value: float) -> void:
	if _sliders.has(id):
		_sliders[id].value = value


## 只更新显示，不当成用户操作。
func show_value(id: StringName, value: float, text: String) -> void:
	if _sliders.has(id):
		_sliders[id].set_value_no_signal(value)
		(_sliders[id].get_parent().get_child(2) as Label).text = text


func add_options(text: String, items: PackedStringArray, selected: int, target: Signal) -> OptionButton:
	var row := HBoxContainer.new()
	var name_label := _label(text, 13, Color(1, 1, 1, 0.9))
	name_label.custom_minimum_size.x = 66
	row.add_child(name_label)
	var b := OptionButton.new()
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.focus_mode = Control.FOCUS_NONE
	b.add_theme_font_size_override("font_size", 13)
	for it in items:
		b.add_item(it)
	b.select(selected)
	b.item_selected.connect(func(i: int) -> void: target.emit(i))
	row.add_child(b)
	_box.add_child(row)
	return b


func add_quality(items: PackedStringArray, selected: int) -> void:
	_quality = add_options("画质", items, selected, quality_picked)


func add_style(items: PackedStringArray, selected: int) -> void:
	_style = add_options("风格", items, selected, style_picked)


func select_style(i: int) -> void:
	_style.select(i)


func select_quality(i: int) -> void:
	_quality.select(i)


## 一组单选按钮，点中后发出 setting_changed(id, 第几个)。
func add_choices(id: StringName, items: PackedStringArray, selected: int, columns := 4) -> void:
	var grid := GridContainer.new()
	grid.columns = columns
	var group := ButtonGroup.new()
	var buttons: Array[Button] = []
	for i in items.size():
		var b := Button.new()
		b.text = items[i]
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = i == selected
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 13)
		b.pressed.connect(func() -> void: setting_changed.emit(id, float(i)))
		grid.add_child(b)
		buttons.append(b)
	_choices[id] = buttons
	_box.add_child(grid)


func select_choice(id: StringName, i: int) -> void:
	if _choices.has(id) and i < _choices[id].size():
		for k in _choices[id].size():      # 不发信号的设置不会自动弹起同组的其它按钮
			(_choices[id][k] as Button).set_pressed_no_signal(k == i)


func add_check(id: StringName, text: String, value: bool) -> void:
	add_checks({id: [text, value]})


## 几个开关排成一行：{id: [文字, 开没开]}
func add_checks(items: Dictionary) -> void:
	var row := HBoxContainer.new()
	for id: StringName in items:
		var c := CheckButton.new()
		c.text = items[id][0]
		c.button_pressed = items[id][1]
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		c.focus_mode = Control.FOCUS_NONE
		c.add_theme_font_size_override("font_size", 13)
		c.toggled.connect(func(on: bool) -> void: setting_changed.emit(id, 1.0 if on else 0.0))
		row.add_child(c)
		_checks[id] = c
	_box.add_child(row)


## 只更新显示，不当成用户操作。
func set_check(id: StringName, on: bool) -> void:
	_checks[id].set_pressed_no_signal(on)


## 一排档位，后面跟着存、读两个按钮；下面一行写着选中的档位里有什么。
func add_slots(names: PackedStringArray, selected: int) -> void:
	add_choices(&"slot", names, selected, names.size())
	var slots := _box.get_child(-1)
	add_buttons({&"save": "存档", &"load": "读档"})
	var row := _box.get_child(-1)
	slots.reparent(row)
	row.move_child(slots, 0)
	(slots as Control).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_slot_note = _label("", 12, Color(1, 1, 1, 0.65))
	_box.add_child(_slot_note)


func set_slot_note(text: String) -> void:
	_slot_note.text = text


func add_buttons(items: Dictionary) -> void:
	var row := HBoxContainer.new()
	for id: StringName in items:
		var b := Button.new()
		b.text = items[id]
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 13)
		b.pressed.connect(func() -> void: action.emit(id))
		row.add_child(b)
	_box.add_child(row)


func set_stats(fps: String, detail: String) -> void:
	_fps.text = fps
	_stats.text = detail


## 屏幕中央的提示框，空字符串 = 隐藏。
func notify_text(text: String) -> void:
	_notice.text = text
	(_notice.get_parent() as Control).visible = not text.is_empty()


func toggle_panels() -> void:
	_panel.visible = not _panel.visible
	_help.visible = _panel.visible


func set_all_visible(on: bool) -> void:
	visible = on
