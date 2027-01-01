@icon("icons/world_save.svg")
class_name WorldSave
extends Node
## 存档和读档。放进场景，加入 saveable 组的节点就会一起存、一起读。
## 天气、河流、草地、树林、火的插件都已经自动加入，不用再写代码。
##
## [b]为什么不卡[/b][br]
## · 存档的那一帧只收集状态，大块的数据只记一个引用；编码、压缩、写盘都在单独的线程里[br]
## · 读档也在线程里读盘、解压、校验；最费时间的云图提前分十几帧画好；都准备好了才在同一帧里一起恢复，不会看到东西一样一样地跳[br]
## · 平时什么都不做，连 _process 都是关着的
##
## [b]自己的节点怎么存[/b][br]
## · 只要位置：加入 saveable 组就行，刚体的速度也会存[br]
## · 还有别的：再写两个函数，save_state() -> Dictionary 和 load_state(state: Dictionary)[br]
## · 恢复起来很费时间：把能提前做的放进 prepare_state(state: Dictionary)，做完以前让 is_building() 返回 true

## 马上要存了。可以往 note 里写些东西（章节名、游戏里的时间……），以后从 [method list_saves] 原样拿到。
signal saving(note: Dictionary)
## 写进磁盘了。error 为 OK 表示成功。
signal saved(slot: String, error: Error)
## 读完了，世界已经回到存档时的样子。error 不是 OK 时，世界没有变动。
signal loaded(slot: String, error: Error)

const GROUP := &"saveable"
const MAGIC := "WSAV"
const FORMAT := 1                 # 文件格式的版本。以后改了格式就加一，旧的也要能读
const HEAD := 44                  # 文件开头固定的部分：标记 4，版本 4，说明的长度 4，说明的校验值 32
const PATIENCE := 30.0            # 换了场景，最多等草木、河面生成几秒
## 没有写 save_state() 的节点，存下面这些属性里它有的。后一组要等位置都摆好了再设
const PLACE: Array[StringName] = [&"global_transform", &"visible"]
const MOTION: Array[StringName] = [&"linear_velocity", &"angular_velocity", &"velocity", &"sleeping"]

## 存档放在哪个文件夹。
@export_dir var folder := "user://saves"
## 每隔几分钟自动存一次，0 = 不自动存。打开后，关窗口、手机切到后台时也会存一次。暂停时不计时。
@export_range(0.0, 60.0, 0.5, "or_greater", "suffix:分钟") var autosave_every := 0.0: set = _set_autosave_every
## 自动存档用哪个档位。
@export var autosave_slot := "auto"
## 节点按“从哪里走到它”来认，这里是起点。留空 = 当前场景的根节点。
## 自己管理关卡、不用 change_scene 的，把它指到关卡的根节点。
@export var root: Node

static var _arriving := {}        # 存档属于另一个场景：换过去以后，由那边的 WorldSave 接着读

var _lock := Mutex.new()          # 保护下面三个
var _jobs: Array[Job] = []
var _finished: Array[Job] = []
var _working := false
var _thread: Thread
var _loading := false
var _since := 0.0


class Job:
	signal done
	var work: Callable
	var slot := ""                # 只有存档才填
	var result: Variant


# ------------------------------------------------------------------ 公开接口

## 存到 slot 档位。调用的这一刻就把状态收好了，不用等它写完，游戏可以继续。
## 想知道存没存上：[code]var error := await save.save_game("1")[/code]，或者接 [signal saved] 信号。
func save_game(slot := "1", note := {}) -> Error:
	if is_loading():
		return ERR_BUSY      # 世界还没恢复好，这时存下来会把好的存档盖掉
	note = note.duplicate(true)
	saving.emit(note)
	var head := {
		time = int(Time.get_unix_time_from_system()), scene = _get_root().scene_file_path, note = note,
		version = str(ProjectSettings.get_setting("application/config/version", "")),
	}
	var error: Error = await _run(_write.bind(_path_of(slot), head, capture()), slot)
	saved.emit(slot, error)
	return error


## 读 slot 档位。存档属于另一个场景时会先换过去，所以主菜单里也能直接调用，那边的场景里也要有 WorldSave。
## 用 [code]await save.load_game("1")[/code] 等它做完，或者接 [signal loaded] 信号。
func load_game(slot := "1") -> Error:
	if is_loading():
		return ERR_BUSY
	_loading = true
	var data: Dictionary = await read(slot)
	if not is_inside_tree():      # 这期间场景已经换掉了
		_loading = false
		return ERR_UNCONFIGURED
	var error: Error = data.error
	var here := _get_root()
	if error == OK and data.scene != here.scene_file_path:
		if here == get_tree().current_scene:
			_arriving = {slot = slot, scene = data.scene, states = data.states, since = Engine.get_process_frames()}
			set_process(true)
			error = get_tree().change_scene_to_file(data.scene)
			if error == OK:
				_loading = false
				await loaded      # WorldSave 放在场景里的话，这个节点会随旧场景一起消失，不会走到下一行
				return OK
			_arriving = {}
		else:
			push_warning("存档属于另一个场景 %s，请先换过去再读。" % data.scene)
			error = ERR_UNAVAILABLE
	elif error == OK:
		error = await _restore(data.states)
	_loading = false
	loaded.emit(slot, error)
	return error


## 正在读档。这期间不能存，也不能再读。
func is_loading() -> bool:
	return _loading or not _arriving.is_empty()


func has_save(slot := "1") -> bool:
	return FileAccess.file_exists(_path_of(slot)) or FileAccess.file_exists(_path_of(slot) + ".bak")


## 所有的存档，新的在前：{slot, error, time（Unix 时间）, scene, note, version}。只读每个文件的开头，很快。
## error 不是 OK 的，说明文件坏了，只有前两项。用法：[code]for one in await save.list_saves():[/code]
func list_saves() -> Array[Dictionary]:
	return await _run(_list.bind(folder))


func delete_save(slot := "1") -> Error:
	return await _run(_delete.bind(_path_of(slot)))


## 只读文件，不改动世界：{error, time, scene, note, version, states}。
## 想自己做载入画面、自己换场景时，用它、[method prepare] 和 [method apply]。
func read(slot := "1") -> Dictionary:
	return await _run(_read.bind(_path_of(slot), true))


## 收集所有节点的状态，不写文件。
func capture() -> Dictionary:
	var out := {}
	for node in get_tree().get_nodes_in_group(GROUP):
		if node.is_queued_for_deletion():
			continue
		var key := _key_of(node)
		if key.contains("@") and not node.has_meta(&"save_id"):
			push_warning("%s 的名字是自动起的，下次就对不上了，所以没有存。给它起个名字，或者在元数据里加一个 save_id。" % key)
			continue
		if out.has(key):
			push_warning("有两个节点的 save_id 都是 %s，只存了前一个。" % key)
			continue
		var state := {}
		if node.has_method(&"save_state"):
			state = node.save_state()
		else:
			for id: StringName in PLACE + MOTION:
				if id in node:
					state[id] = node.get(id)
		out[key] = state.duplicate(true)      # 之后线程会读它，不能和节点共用
	return out


## 等草木、河面都生成完，再把恢复时最费时间的部分分成十几帧提前做好。这期间眼前的画面不变，游戏照常进行。
## 做完接着调用 [method apply]，那一帧就不会卡。[method load_game] 已经包含了这一步。
func prepare(states: Dictionary) -> void:
	await _all_built()
	for node in get_tree().get_nodes_in_group(GROUP) if is_inside_tree() else []:
		if node.has_method(&"prepare_state") and states.has(_key_of(node)):
			node.prepare_state(states[_key_of(node)].duplicate(true))
	await _all_built()


## 把 [method capture] 收集到的状态还给各个节点，立刻生效。同一份可以反复用，适合做不写文件的检查点。
func apply(states: Dictionary) -> void:
	var moving := {}
	var missing := states.duplicate()
	var seen := {}
	var fresh := true
	while fresh:      # 有的节点恢复时会生成别的节点，它们可能也在存档里，所以再找一遍，直到没有新的
		fresh = false
		for node: Variant in get_tree().get_nodes_in_group(GROUP):
			if not is_instance_valid(node) or node.is_queued_for_deletion() or seen.has(node.get_instance_id()):
				continue
			seen[node.get_instance_id()] = true
			fresh = true
			var key := _key_of(node)
			if missing.erase(key):      # 不在存档里的，是以后才加进场景的，保持原样
				_give_back(node, states[key].duplicate(true), moving)
	if missing:
		push_warning("存档里有、场景里没有的节点，跳过了：%s" % ", ".join(missing.keys()))
	# 排在各个插件的收尾工作之后：河面化开、松开木头以后，才能给木头设速度
	_set_moving.call_deferred(moving)


# ------------------------------------------------------------------ 收和还

func _get_root() -> Node:
	if root:
		return root
	return get_tree().current_scene if get_tree().current_scene else get_parent()


func _key_of(node: Node) -> String:
	return str(node.get_meta(&"save_id")) if node.has_meta(&"save_id") else str(_get_root().get_path_to(node))


func _give_back(node: Node, state: Dictionary, moving: Dictionary) -> void:
	if node.has_method(&"load_state"):
		node.load_state(state)
	else:
		for id in PLACE:
			if state.has(id):
				node.set(id, state[id])
		moving[node] = state
	if node is Node3D:
		node.force_update_transform()
	node.reset_physics_interpolation()      # 直接挪过来，不要从原来的地方滑过去


func _set_moving(moving: Dictionary) -> void:
	for node: Variant in moving:
		if not is_instance_valid(node):
			continue
		var frozen: bool = node is RigidBody3D and node.freeze      # 冻住的刚体不会动。给它速度的话，引擎会把它的表面当成传送带
		for id in MOTION:
			if moving[node].has(id):
				node.set(id, Vector3.ZERO if frozen and id != &"sleeping" else moving[node][id])


func _restore(states: Dictionary) -> Error:
	await prepare(states)
	if not is_inside_tree():      # 这期间场景已经换掉了
		return ERR_UNCONFIGURED
	apply(states)
	await get_tree().process_frame
	return OK


func _all_built() -> void:
	var until := Time.get_ticks_msec() + PATIENCE * 1000.0
	while is_inside_tree() and Time.get_ticks_msec() < until and get_tree().get_nodes_in_group(GROUP).any(func(n: Node) -> bool: return n.has_method(&"is_building") and n.is_building()):
		await get_tree().process_frame


func _process(delta: float) -> void:
	_lock.lock()
	var ready := _finished
	_finished = []
	set_process(_working or autosave_every > 0.0 or not _arriving.is_empty())
	_lock.unlock()
	if not _arriving.is_empty() and not _loading:
		_arrive()
	if autosave_every > 0.0 and not get_tree().paused:
		_since += delta
		if _since >= autosave_every * 60.0:
			_since = 0.0
			save_game(autosave_slot)
	for job in ready:      # 放在最后：读完有可能换场景，这个节点会随之离开
		job.done.emit()


## 换到了存档所属的场景，接着读。
func _arrive() -> void:
	var from := _arriving
	if _get_root().scene_file_path != from.scene:
		if Engine.get_process_frames() - int(from.since) > 10:
			_arriving = {}      # 半路又去了别的场景
		return
	_loading = true
	_arriving = {}
	var error := await _restore(from.states)
	_loading = false
	loaded.emit(from.slot, error)


func _init() -> void:
	process_mode = PROCESS_MODE_ALWAYS      # 暂停菜单里也要能存能读


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST, NOTIFICATION_APPLICATION_PAUSED:
			if autosave_every > 0.0 and is_inside_tree():
				save_game(autosave_slot)
				_finish_writing()
		NOTIFICATION_EXIT_TREE:
			_finish_writing()


func _set_autosave_every(v: float) -> void:
	autosave_every = v
	set_process(true)


# ------------------------------------------------------------------ 线程

## 在线程里做一件事，等它做完，返回它的结果。按先后顺序做，不会一边写一边读。
func _run(work: Callable, slot := "") -> Variant:
	var job := Job.new()
	_lock.lock()
	if slot and _jobs and _jobs[-1].slot == slot:
		job = _jobs[-1]      # 同一个档位上一次的还没轮到写，直接换成新的
	else:
		_jobs.append(job)
	job.work = work
	job.slot = slot
	var idle := not _working
	_working = true
	_lock.unlock()
	set_process(true)
	if idle:
		_finish_writing()
		if OS.has_feature("threads"):
			_thread = Thread.new()
			_thread.start(_work, Thread.PRIORITY_LOW)
		else:
			_work()      # 不带线程的网页版
	await job.done
	return job.result


func _work() -> void:
	while true:
		_lock.lock()
		if _jobs.is_empty():
			_working = false
			_lock.unlock()
			return
		var job: Job = _jobs.pop_front()
		_lock.unlock()
		job.result = job.work.call()
		_lock.lock()
		_finished.append(job)
		_lock.unlock()


## 等线程把排着队的都写完。退出游戏、离开场景时用，免得存到一半。
func _finish_writing() -> void:
	if _thread:
		_thread.wait_to_finish()
		_thread = null


# ------------------------------------------------------------------ 文件（以下都在线程里执行，不能碰节点）

func _path_of(slot: String) -> String:
	return folder.path_join(slot.validate_filename() + ".sav")


## 先写到临时文件，写完整了再换上去，原来的留作备份。中途断电、崩溃，至少还有一份是好的。
static func _write(path: String, head: Dictionary, states: Dictionary) -> Error:
	if OS.is_debug_build():
		var where := _find_object(states, "")
		if where:
			push_warning("存档里只能放数字、字符串、数组、字典这些基本类型，%s 是节点或资源，读回来会是空的。" % where)
	var raw := var_to_bytes(states)
	var body := raw.compress(FileAccess.COMPRESSION_ZSTD)
	head.size = raw.size()
	head.packed = body.size()
	head.sum = _sum(body)
	var about := var_to_bytes(head)
	var out := MAGIC.to_ascii_buffer()
	out.resize(12)
	out.encode_u32(4, FORMAT)
	out.encode_u32(8, about.size())
	out.append_array(_sum(about))
	out.append_array(about)
	out.append_array(body)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var temp := path + ".tmp"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_buffer(out)
	file.close()
	file = FileAccess.open(temp, FileAccess.READ)
	if file == null or file.get_length() != out.size():      # 磁盘满了
		file = null
		DirAccess.remove_absolute(temp)
		return ERR_FILE_CANT_WRITE
	file.close()
	if _read_file(path, false).error == OK:      # 原来那份要是坏的，就别拿它盖掉好的备份
		DirAccess.rename_absolute(path, path + ".bak")
	return DirAccess.rename_absolute(temp, path)


## 坏了就换备份。whole = false 时只读开头的说明。
static func _read(path: String, whole: bool) -> Dictionary:
	var out := _read_file(path, whole)
	if out.error in [ERR_FILE_NOT_FOUND, ERR_FILE_CORRUPT]:
		var spare := _read_file(path + ".bak", whole)
		if spare.error == OK:
			if whole:
				push_warning("%s 读不出来，改用它的备份。" % path)
			return spare
	return out


static func _read_file(path: String, whole: bool) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {error = ERR_FILE_NOT_FOUND}
	var length := file.get_length()
	if length <= HEAD or file.get_buffer(4) != MAGIC.to_ascii_buffer():
		return {error = ERR_FILE_CORRUPT}
	if file.get_32() > FORMAT:
		return {error = ERR_FILE_UNRECOGNIZED}      # 更新的版本存的
	var size := file.get_32()
	var sum := file.get_buffer(32)
	if size == 0 or size > length - HEAD:
		return {error = ERR_FILE_CORRUPT}
	var about := file.get_buffer(size)
	if _sum(about) != sum:
		return {error = ERR_FILE_CORRUPT}
	var out: Dictionary = bytes_to_var(about)
	if length != HEAD + size + int(out.packed):
		return {error = ERR_FILE_CORRUPT}
	out.error = OK
	if whole:
		var body := file.get_buffer(out.packed)
		if _sum(body) != out.sum:
			return {error = ERR_FILE_CORRUPT}
		out.states = bytes_to_var(body.decompress(out.size, FileAccess.COMPRESSION_ZSTD))
	for id: String in ["size", "packed", "sum"]:
		out.erase(id)
	return out


static func _list(from: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	for file in DirAccess.get_files_at(from) if DirAccess.dir_exists_absolute(from) else PackedStringArray():
		var slot := file.trim_suffix(".bak").trim_suffix(".sav")
		if not file.trim_suffix(".bak").ends_with(".sav") or seen.has(slot):
			continue
		seen[slot] = true
		var one := _read(from.path_join(slot + ".sav"), false)
		one.slot = slot
		out.append(one)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.get("time", 0) > b.get("time", 0))
	return out


static func _delete(path: String) -> Error:
	var error := ERR_FILE_NOT_FOUND
	for file: String in [path, path + ".bak", path + ".tmp"]:
		if FileAccess.file_exists(file):
			error = DirAccess.remove_absolute(file)
			if error != OK:
				return error
	return error


## 找混在里面的节点、资源，返回第一个的位置。
static func _find_object(v: Variant, at: String) -> String:
	if v is Object or v is RID or v is Callable or v is Signal:
		return at
	var keys: Array = v.keys() if v is Dictionary else range(v.size()) if v is Array else []
	for key: Variant in keys:
		var found := _find_object(v[key], "%s/%s" % [at, key] if at else str(key))
		if found:
			return found
	return ""


static func _sum(bytes: PackedByteArray) -> PackedByteArray:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(bytes)
	return context.finish()
