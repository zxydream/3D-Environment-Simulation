extends RefCounted
## 鸟鸣和虫鸣。谁在什么季节、时辰、天气叫，写在 wildlife_calendar.gd；这里管它们在哪里叫、多响、隔多久叫一声。
##
## 看得见的鸟从它站着、飞着的地方叫；看不见的在附近的树上、草里找个位置，叫一阵子换个地方。
## 同时响几处有上限，每 0.1 秒才看一次。叫声都用 MP3：开播时几乎不占主线程，Ogg 要先解码一段，慢十倍以上。

const Calendar := preload("wildlife_calendar.gd")

enum Place { TREE, GRASS, ABOVE, FLYER, ONCE }      # 树上，草里，高空（云雀），跟着天上看得见的鸟，只响一下

const SOUNDS := {
	sparrow = [preload("sounds/sparrow_1.mp3"), preload("sounds/sparrow_2.mp3"), preload("sounds/sparrow_3.mp3"), preload("sounds/sparrow_4.mp3")],
	tit = [preload("sounds/tit_1.mp3"), preload("sounds/tit_2.mp3"), preload("sounds/tit_3.mp3")],
	tit_call = [preload("sounds/tit_call.mp3")],
	robin = [preload("sounds/robin_1.mp3"), preload("sounds/robin_2.mp3"), preload("sounds/robin_3.mp3"), preload("sounds/robin_4.mp3")],
	bunting = [preload("sounds/bunting_1.mp3"), preload("sounds/bunting_2.mp3")],
	swallow = [preload("sounds/swallow_call.mp3"), preload("sounds/swallow_call.mp3"), preload("sounds/swallow_call.mp3"), preload("sounds/swallow_1.mp3"), preload("sounds/swallow_2.mp3")],
	hawk = [preload("sounds/hawk_1.mp3"), preload("sounds/hawk_2.mp3")],
	crow = [preload("sounds/crow_1.mp3"), preload("sounds/crow_2.mp3"), preload("sounds/crow_3.mp3")],
	goose = [preload("sounds/goose_1.mp3"), preload("sounds/goose_2.mp3"), preload("sounds/goose_3.mp3")],
	blackbird = [preload("sounds/blackbird_1.mp3"), preload("sounds/blackbird_2.mp3"), preload("sounds/blackbird_3.mp3"), preload("sounds/blackbird_4.mp3")],
	lark = [preload("sounds/lark.mp3")],
	cuckoo = [preload("sounds/cuckoo_1.mp3"), preload("sounds/cuckoo_2.mp3")],
	owl = [preload("sounds/owl_1.mp3"), preload("sounds/owl_2.mp3")],
	flush = [preload("sounds/flush.mp3")],
	cicada = [preload("sounds/cicada_1.mp3")],
	late_cicada = [preload("sounds/cicada_2.mp3")],
	cricket = [preload("sounds/cricket_1.mp3"), preload("sounds/cricket_1.mp3"), preload("sounds/cricket_2.mp3"), preload("sounds/cricket_3.mp3")],
	katydid = [preload("sounds/katydid.mp3")],
	guoguo = [preload("sounds/guoguo.mp3")],
	grasshopper = [preload("sounds/grasshopper_1.mp3"), preload("sounds/grasshopper_2.mp3")],
	far_dawn = [preload("sounds/far_dawn.mp3")],
	far_cicadas = [preload("sounds/far_cicadas.mp3")],
	far_night = [preload("sounds/far_night.mp3")],
}
## 每种怎么叫：at 在哪里；loud 离它 near 米时多响（分贝）；from、to 在镜头多远的地方找位置；most 最多几只同时叫；
## wait 正当季时大约隔多少秒又有一只开口；stay 一只在一处待多少秒；rest 两句之间歇几秒，没写的是不分句、一直叫着的。
## same 一只从头到尾只唱同一首；far 远远传来的，那边没有树也无妨；call 不是唱歌的季节时改叫这个
const MANNERS := {
	sparrow = {at = Place.TREE, loud = -12.0, near = 14.0, from = 6.0, to = 38.0, most = 2, wait = 16.0, stay = Vector2(10, 26), rest = Vector2(0.3, 2.4)},
	tit = {at = Place.TREE, loud = -14.0, near = 20.0, from = 10.0, to = 50.0, most = 2, wait = 18.0, stay = Vector2(30, 80), rest = Vector2(2.0, 5.5), same = true, call = "tit_call"},
	robin = {at = Place.TREE, loud = -14.0, near = 20.0, from = 10.0, to = 45.0, most = 1, wait = 22.0, stay = Vector2(35, 80), rest = Vector2(1.5, 4.0)},
	bunting = {at = Place.TREE, loud = -14.0, near = 20.0, from = 10.0, to = 45.0, most = 1, wait = 24.0, stay = Vector2(30, 70), rest = Vector2(3.5, 8.5), same = true},
	blackbird = {at = Place.TREE, loud = -14.0, near = 20.0, from = 14.0, to = 60.0, most = 2, wait = 15.0, stay = Vector2(45, 110), rest = Vector2(1.6, 4.5)},
	cuckoo = {at = Place.TREE, loud = -12.5, near = 60.0, from = 60.0, to = 120.0, most = 1, wait = 32.0, stay = Vector2(11, 30), rest = Vector2(0.0, 0.05), same = true, far = true},
	owl = {at = Place.TREE, loud = -12.0, near = 35.0, from = 28.0, to = 80.0, most = 1, wait = 24.0, stay = Vector2(50, 120), rest = Vector2(5.0, 13.0), same = true, far = true},
	lark = {at = Place.ABOVE, loud = -16.0, near = 35.0, from = 20.0, to = 55.0, most = 1, wait = 30.0, stay = Vector2(40, 90)},
	swallow = {at = Place.FLYER, loud = -13.0, near = 15.0, most = 1, wait = 2.0, stay = Vector2(60, 120), rest = Vector2(1.5, 7.0)},
	hawk = {at = Place.FLYER, loud = -10.0, near = 60.0, most = 1, wait = 5.0, stay = Vector2(60, 120), rest = Vector2(8.0, 24.0)},
	crow = {at = Place.FLYER, loud = -8.0, near = 40.0, most = 1, wait = 2.0, stay = Vector2(60, 120), rest = Vector2(0.4, 4.0)},
	goose = {at = Place.FLYER, loud = -9.0, near = 55.0, most = 2, wait = 0.5, stay = Vector2(60, 60), rest = Vector2(0.0, 0.7)},
	flush = {at = Place.ONCE, loud = -7.0, near = 12.0, stay = Vector2.ZERO, rest = Vector2.ZERO},      # 惊飞，由 alarm() 来放
	cicada = {at = Place.TREE, loud = -6.0, near = 10.0, from = 8.0, to = 32.0, most = 3, wait = 5.0, stay = Vector2(25, 70)},
	late_cicada = {at = Place.TREE, loud = -5.0, near = 10.0, from = 8.0, to = 34.0, most = 2, wait = 7.0, stay = Vector2(30, 64)},
	cricket = {at = Place.GRASS, loud = -10.0, near = 5.0, from = 3.0, to = 13.0, most = 4, wait = 3.0, stay = Vector2(30, 90)},
	katydid = {at = Place.GRASS, loud = -8.0, near = 7.0, from = 6.0, to = 20.0, most = 1, wait = 12.0, stay = Vector2(25, 60)},
	guoguo = {at = Place.GRASS, loud = -8.0, near = 8.0, from = 6.0, to = 22.0, most = 2, wait = 9.0, stay = Vector2(30, 70)},
	grasshopper = {at = Place.GRASS, loud = -9.0, near = 5.0, from = 3.5, to = 10.0, most = 2, wait = 8.0, stay = Vector2(15, 45), rest = Vector2(2.0, 7.0)},
}
const INSECTS: PackedStringArray = ["cicada", "late_cicada", "cricket", "katydid", "guoguo", "grasshopper", "far_cicadas", "far_night"]
## 远处连成一片、不分方向的声音，各有多响（分贝）
const BEDS := {far_dawn = -6.0, far_cicadas = -6.0, far_night = -12.5}
## 换成自己的录音时，不在 CALLERS 里的这几样叫什么
const NAMES := {far_dawn = "清晨的鸟群", far_cicadas = "远处的蝉", far_night = "夜里的虫", flush = "惊飞"}
const POOL: Array[int] = [7, 11, 16]          # 低、中、高画质最多几处同时响
const CHOIR: Array[int] = [2, 4, 6]           # 其中在树上唱歌的鸟最多几只

class Voice:
	var player := AudioStreamPlayer3D.new()
	var kind := ""                    # 空的是闲着
	var manner := {}
	var at := Vector3.ZERO
	var bird := -1                    # 是哪一只看得见的小鸟在叫
	var tune := 0                     # 唱哪一首
	var pitch := 1.0
	var insect := false               # 音量归虫鸣管，还是归鸟鸣管
	var gain := 1.0
	var loud := 1.0                   # 这一句多响
	var level := 0.0                  # 渐强渐弱用，0–1
	var left := 0.0                   # 还在这里待几秒
	var wait := 0.0                   # 几秒以后才作声：两句之间，或者有东西走近了

class Bed:
	var player := AudioStreamPlayer.new()
	var gain := 1.0
	var level := 0.0
	var goal := 0.0

var _host: Wildlife3D
var _birds: RefCounted                # SmallBirds
var _sky := {}                        # 名称 -> SkyBirds
var _voices: Array[Voice] = []
var _beds := {}                       # 名称 -> Bed
var _sounds := {}                     # 名称 -> 几段声音，用户自己的录音已经换上了
var _kinds: Array = MANNERS.keys()
var _singing := {}                    # 日历说现在每种叫得多起劲
var _season := 0.0
var _warmth := 20.0
var _woods := 1.0                     # 周围树有多少，0–1
var _choir := 4
var _next := {}                       # 名称 -> 再过多久又有一只开口，越当季走得越快
var _heard := {}                      # 名称 -> 上次作声的时刻
var _now := 0.0
var _turn := 0
var _look := 0
var _rush := 0.0                      # 日历刚跳过，不合时宜的马上停
var _hush := 0.0                      # 刚打过雷，大家都不作声


func _init(host: Wildlife3D) -> void:
	_host = host
	for kind: String in _kinds:
		_next[kind] = 0.0
	for id: String in BEDS:
		var b := Bed.new()
		b.gain = db_to_linear(BEDS[id])
		host.add_child(b.player, false, Node.INTERNAL_MODE_BACK)
		_beds[id] = b
	reload()


## 换画质、重新生成鸟群以后调用。
func attach(birds: RefCounted, sky: Array, quality: int) -> void:
	_birds = birds
	_sky.clear()
	for s: RefCounted in sky:
		_sky[String(s.kind)] = s
	_choir = CHOIR[quality]
	while _voices.size() > POOL[quality]:
		_voices.pop_back().player.queue_free()
	while _voices.size() < POOL[quality]:
		var v := Voice.new()
		v.player.top_level = true
		v.player.area_mask = 0                               # 不查混响区域，省一次物理查询
		v.player.attenuation_filter_cutoff_hz = 20500.0      # 不随距离滤高音，省一道滤波
		_host.add_child(v.player, false, Node.INTERNAL_MODE_BACK)
		_voices.append(v)
	for v in _voices:
		if v.bird >= 0:
			_release(v)
	set_bus(_host.calls_bus)


func set_bus(bus: StringName) -> void:
	for v in _voices:
		v.player.bus = bus
	for b: Bed in _beds.values():
		b.player.bus = bus


## 换上用户自己的录音，写中文名或者英文名都行。
func reload() -> void:
	silence()
	_sounds.clear()
	for id: String in SOUNDS:
		var label: String = Calendar.CALLERS.get(id, NAMES.get(id, id))
		var own: AudioStream = _host.own_calls.get(label, _host.own_calls.get(id))
		_sounds[id] = [own] if own else SOUNDS[id]
	for id: String in _kinds:
		if MANNERS[id].has("call") and _sounds[id] != SOUNDS[id]:
			_sounds[MANNERS[id].call] = _sounds[id]      # 换了歌，短叫也一起换
	for id: String in _beds:
		_beds[id].player.stream = _sounds[id][0]


## 日历每 0.1 秒更新一次，平时隔几次才算一回；skipping 是日历跳了一大步，马上重算。
func consult(now: Dictionary, skipping: bool) -> void:
	_season = now.season
	_warmth = now.temperature
	_look -= 1
	if _look > 0 and not skipping:
		return
	_look = 5
	_singing = Calendar.singing(now)
	_beds.far_dawn.goal = clampf((_singing.tit + _singing.robin + _singing.bunting + _singing.blackbird) * 0.4 - 0.3, 0.0, 1.0) * _woods
	_beds.far_cicadas.goal = _singing.cicada * _woods
	_beds.far_night.goal = maxf(_singing.cricket * 1.2 - 0.2, 0.0)


func look_around(woods: float) -> void:
	_woods = woods


## 刚进场景，或者日历跳了一大步：不合时宜的马上停，该叫的早点开口。
func catch_up() -> void:
	_rush = 0.5
	_hush = 0.0
	for kind: String in _kinds:
		_next[kind] = 0.0


func silence() -> void:
	for v in _voices:
		_release(v)
	for b: Bed in _beds.values():
		b.level = 0.0
		b.player.stop()


## 打雷：都吓得不作声，过一会儿才陆续开口。
func thunder() -> void:
	_hush = 6.0
	for v in _voices:
		v.wait = randf_range(6.0, 14.0)


## 一群小鸟惊飞：翅膀扑腾，夹着急促的短叫。
func alarm(at: Vector3) -> void:
	if _volume_of("flush") <= 0.0 or _now - float(_heard.get("flush", -1.0)) < 0.4:
		return
	var v := _take(true)
	if v:
		_begin(v, "flush", at)
		_sing(v, _host.bird_calls)


## 刚才几秒里听得到的种类。季节忽然变了，不合时宜的马上不算。
func audible() -> PackedStringArray:
	var out := PackedStringArray()
	for kind: String in Calendar.CALLERS:
		if _now - float(_heard.get(kind, -100.0)) < 7.0 and _level_of(kind) >= 0.03 and _volume_of(kind) > 0.0:
			out.append(Calendar.CALLERS[kind])
	return out


## 正在响的有几处。
func count() -> int:
	var n := 0
	for v in _voices:
		n += int(v.player.playing)
	for b: Bed in _beds.values():
		n += int(b.player.playing)
	return n


## 在物理帧里调用，约 0.1 秒一次。每次最多给一只找位置，射线不会挤在一帧里。
func think(gap: float) -> void:
	_now += gap
	_rush -= gap
	_hush -= gap
	for id: String in _beds:
		_follow(_beds[id], _volume_of(id), gap)
	for v in _voices:
		if v.kind:
			_attend(v, gap)
	_turn += 1
	var one := _voices[_turn % _voices.size()]
	if one.kind and _host.is_scorched(one.at):
		one.left = 0.0                # 火烧到跟前了
	if _rush > 0.0:
		_thin_out()
	if _hush > 0.0:
		return
	# 每次看三种，到时候了就再添一只
	for i in 3:
		var kind: String = _kinds[(_turn * 3 + i) % _kinds.size()]
		if _volume_of(kind) <= 0.0:
			_next[kind] = 0.0         # 音量一打开，马上就有
			continue
		var level := _level_of(kind)
		if level < 0.04 or not _has_room(kind, level):
			continue
		_next[kind] -= gap * _kinds.size() / 3.0 * level
		if _next[kind] <= 0.0:
			_next[kind] = MANNERS[kind].wait * randf_range(0.5, 1.5) if _post(kind) else 0.0
			return


func _volume_of(kind: String) -> float:
	return _host.insect_calls if kind in INSECTS else _host.bird_calls


## 这一种现在该叫得多起劲（0–1）。天上飞的，飞来了才叫。
func _level_of(kind: String) -> float:
	if MANNERS[kind].at == Place.FLYER:
		return 1.0 if _sky.has(kind) and _sky[kind].is_here() else 0.0
	return _singing.get(kind, 0.0)


## 此刻最多几只同时叫。
func _quota(kind: String) -> int:
	return ceili(MANNERS[kind].most * _level_of(kind) - 0.05)


## 日历跳过以后，比现在该有的多出来的先走。
func _thin_out() -> void:
	var seen := {}
	for v in _voices:
		if v.kind and v.manner.at != Place.ONCE:
			seen[v.kind] = seen.get(v.kind, 0) + 1
			if seen[v.kind] > _quota(v.kind):
				v.left = 0.0


func _has_room(kind: String, level: float) -> bool:
	var m: Dictionary = MANNERS[kind]
	var same := 0
	var choir := 0
	for v in _voices:
		same += int(v.kind == kind)
		choir += int(v.kind != "" and v.manner.at == Place.TREE and v.manner.has("rest"))
	if same >= _quota(kind):
		return false
	return choir < ceili(_choir * level - 0.05) if m.at == Place.TREE and m.has("rest") and not m.has("far") else true


## 让一只开口：眼前正好停着这种鸟，多半就由它来叫。返回找到了地方没有。
func _post(kind: String) -> bool:
	var m: Dictionary = MANNERS[kind]
	var bird: int = _birds.pick_perched(Calendar.CALLERS[kind]) if m.at == Place.TREE and randf() < 0.8 else -1
	var at: Vector3 = _birds.seat_of(bird) if bird >= 0 else _find(kind, m)
	if not at.is_finite() or _is_disturbed(at):
		return false
	for other in _voices:
		if m.at != Place.FLYER and other.kind == kind and other.at.distance_to(at) < m.near * 0.6:
			return false              # 同一种散开些，听着才是四面都有
	var v := _take(m.at == Place.FLYER)
	if v == null:
		return false
	_begin(v, kind, at)
	v.bird = bird
	match kind:
		"owl": v.tune = int(Calendar.within(_season, Calendar.OWL_SUMMER) > 0.0)      # 夏天是红角鸮，别的时候是灰林鸮
		"cuckoo": v.tune = int(randf() < 0.35)                                       # 两声一度的多，四声一度的少
		_: v.tune = randi() % _sounds[kind].size()
	return true


## 找个闲着的。眼前的鸟（urgent）没有闲着的可用时，挤掉一只正好没作声的。
func _take(urgent: bool) -> Voice:
	for v in _voices:
		if v.kind == "":
			return v
	if urgent:
		for v in _voices:
			if not v.player.playing and v.manner.at != Place.FLYER:
				return v
	return null


func _begin(v: Voice, kind: String, at: Vector3) -> void:
	var m: Dictionary = MANNERS[kind]
	v.kind = kind
	v.manner = m
	v.at = at
	v.bird = -1
	v.tune = 0
	v.pitch = clampf(randfn(1.0, 0.03), 0.93, 1.07)
	v.insect = kind in INSECTS
	v.gain = db_to_linear(m.loud + randf_range(-3.0, 1.0))
	v.loud = v.gain
	v.level = 1.0 if m.has("rest") else 0.0
	v.left = randf_range(m.stay.x, m.stay.y)
	v.wait = randf_range(0.0, 1.2)
	v.player.unit_size = m.near
	v.player.global_position = at


func _release(v: Voice) -> void:
	v.kind = ""
	v.bird = -1
	v.player.stop()                     # 不先问 playing：游戏暂停时它是 false，等恢复了又会接着响


## 在附近找个叫的地方，找不到返回 INF。
func _find(kind: String, m: Dictionary) -> Vector3:
	if m.at == Place.FLYER:
		return _sky[kind].voice_at()
	var eye := _host.eye
	var way := Vector2.from_angle(randf() * TAU) * randf_range(m.from, m.to)
	if m.at == Place.ABOVE:
		return eye + Vector3(way.x, randf_range(32.0, 55.0), way.y) if _woods < 0.8 else Vector3.INF      # 云雀只在开阔的地方唱
	if m.at == Place.GRASS:
		var spot := _host.survey(eye.x + way.x, eye.z + way.y)
		return spot.at + Vector3.UP * minf(spot.top * 0.6, 0.4) if randf() < _host.judge(&"caller", spot) else Vector3.INF
	var tree := _host.pick_tree(eye, m.from, lerpf(m.from, m.to, 0.5 if randf() < 0.6 else 1.0), Vector3.INF)      # 近处树少，多找几回
	if tree:
		var at: Vector3 = tree.position + Vector3.UP * tree.height * (0.85 if m.has("rest") else 0.45)      # 鸟站在树梢唱，蝉趴在树干上
		return at if at.distance_to(eye) > m.from * 0.7 and (m.has("far") or _host.is_inside(at)) else Vector3.INF
	# 场景里的树不是树林插件种的，不知道长在哪儿，就放在差不多的高度上
	return eye + Vector3(way.x, randf_range(3.0, 7.0), way.y) if m.has("far") or not _host.has_trees() else Vector3.INF


## 每 0.1 秒看一眼：还该不该留在这里，轮到唱下一句没有。
func _attend(v: Voice, gap: float) -> void:
	var m := v.manner
	var sounding := v.player.playing
	var volume := _host.insect_calls if v.insect else _host.bird_calls
	if volume <= 0.0 or m.at == Place.ONCE and not sounding:
		_release(v)
		return
	if m.at == Place.ONCE:
		_set_loudness(v, volume)
		return
	v.left -= gap
	if not sounding or not m.has("rest"):      # 唱完一句才开始歇
		v.wait -= gap
	var leaving := v.left <= 0.0
	if m.at == Place.FLYER:
		v.at = _sky[v.kind].voice_at()
		if v.at.is_finite():
			v.player.global_position = v.at
		else:
			leaving = true
	else:
		leaving = leaving or _level_of(v.kind) < 0.03 or v.at.distance_to(_host.eye) > m.to * 1.6 or v.bird >= 0 and not _birds.seat_of(v.bird).is_finite()
		if m.at != Place.ABOVE and _is_disturbed(v.at):
			v.wait = randf_range(4.0, 10.0)
	if not m.has("rest"):
		_hold(v, leaving, volume, gap)
	elif sounding:
		# 唱到一半：打雷、飞走了、季节忽然变了，才会半截停下
		if _hush > 0.0 or leaving and (_rush > 0.0 or v.bird >= 0):
			v.level -= gap * 4.0
		if v.level > 0.0:
			_set_loudness(v, volume)
		else:
			_release(v)
	elif leaving:
		_release(v)
	elif v.wait <= 0.0 and _hush <= 0.0:
		_sing(v, volume)


## 定这一处现在多响。正响着的每 0.1 秒定一次，拖音量滑杆马上就听得出来。
func _set_loudness(v: Voice, volume: float) -> void:
	v.player.volume_linear = v.loud * v.level * v.level * volume
	v.player.max_db = v.manner.loud + 3.0 + linear_to_db(volume)      # 凑得再近也不会震耳朵


## 唱一句。
func _sing(v: Voice, volume: float) -> void:
	var m := v.manner
	var list: Array = _sounds[v.kind]
	if m.has("call") and randf() > Calendar.within(_season, Calendar.CALL_SEASONS[v.kind]):
		list = _sounds[m.call]
	if not m.has("same") and list.size() > 1:
		v.tune += 1 + randi() % (list.size() - 1)      # 不连着唱同一句
	var stream: AudioStream = list[v.tune % list.size()]
	if v.player.stream != stream:
		v.player.stream = stream
	v.player.pitch_scale = v.pitch * randf_range(0.99, 1.01)
	v.loud = v.gain * randf_range(0.8, 1.0)
	v.level = 1.0
	_set_loudness(v, volume)
	v.player.play()
	v.wait = randf_range(m.rest.x, m.rest.y)
	_heard[v.kind] = _now


## 一直叫着的：慢慢响起来，慢慢停下；有东西走近，忽然就不作声了。
func _hold(v: Voice, leaving: bool, volume: float, gap: float) -> void:
	var quiet := leaving or v.wait > 0.0 or _hush > 0.0
	v.level = move_toward(v.level, 0.0 if quiet else 1.0, gap * (4.0 if _rush > 0.0 or quiet and not leaving else 0.7))
	if v.level <= 0.0:
		if leaving:
			_release(v)
		elif v.player.playing:
			v.player.stop()
		return
	_set_loudness(v, volume)
	if v.insect:
		v.player.pitch_scale = v.pitch * lerpf(0.84, 1.08, smoothstep(8.0, 30.0, _warmth))      # 天凉了叫得慢，音也低
	if not v.player.playing:
		var stream: AudioStream = _sounds[v.kind][v.tune % _sounds[v.kind].size()]
		if v.player.stream != stream:
			v.player.stream = stream
		v.player.play()      # 总从头放：从中间开始要先解码一大截。几只开口的时刻不同，不会齐声
	_heard[v.kind] = _now


func _is_disturbed(at: Vector3) -> bool:
	for t in _host.scares:
		if at.distance_to(Vector3(t.x, t.y, t.z)) < t.w + 0.7:
			return true
	return false


func _follow(b: Bed, volume: float, gap: float) -> void:
	var goal := b.goal if _hush <= 0.0 and volume > 0.0 else 0.0
	b.level = move_toward(b.level, goal, gap * (3.0 if _rush > 0.0 or _hush > 0.0 else 0.25))
	if b.level < 0.003:
		if b.player.playing:
			b.player.stop()
		return
	b.player.volume_linear = b.gain * b.level * volume
	if not b.player.playing:
		b.player.play()
