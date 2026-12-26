extends RefCounted
## 生成各种小生物的网格，不需要模型文件。姿势全部由着色器摆：这里只给出张开翅膀的样子，
## 以及每个顶点属于哪个部位。
##
## 都朝 -Z 飞，X 是右侧，Y 朝上，单位是米。

enum Part { BODY, WING, TAIL, LEG }

## 各种鸟的体形，含义见 bird()。
const SHAPES := {
	small = {
		body = [Vector4(-0.086, 0.013, 0.0, 0.0), Vector4(-0.070, 0.015, 0.0055, 0.0055), Vector4(-0.066, 0.017, 0.012, 0.012), Vector4(-0.052, 0.020, 0.0195, 0.0195),
				Vector4(-0.036, 0.014, 0.0200, 0.0210), Vector4(-0.014, 0.003, 0.0255, 0.0280), Vector4(0.012, 0.000, 0.0250, 0.0265), Vector4(0.036, 0.004, 0.0165, 0.0170),
				Vector4(0.056, 0.008, 0.0060, 0.0060)],
		beak = 2, cap = -0.044, breast = 0.0, eye = Vector4(0.0178, 0.0235, -0.058, 0.0030), legs = 0.022,
		shoulder = Vector3(0.018, 0.012, -0.018), tuck = 0.066,
		wing = [Vector3(0.0, -0.016, 0.034), Vector3(0.030, -0.030, 0.036), Vector3(0.062, -0.030, 0.036), Vector3(0.090, -0.016, 0.032), Vector3(0.112, 0.010, 0.022)],
		tail = Vector4(0.046, 0.108, 0.017, 0.10),
	},
	swallow = {
		body = [Vector4(-0.076, 0.010, 0.0, 0.0), Vector4(-0.070, 0.011, 0.005, 0.004), Vector4(-0.060, 0.013, 0.0150, 0.0140), Vector4(-0.044, 0.012, 0.0185, 0.0180),
				Vector4(-0.018, 0.005, 0.0205, 0.0210), Vector4(0.012, 0.003, 0.0180, 0.0180), Vector4(0.040, 0.005, 0.0095, 0.0095), Vector4(0.054, 0.007, 0.0045, 0.0045)],
		beak = 1, cap = -0.040, cap_top = false,
		shoulder = Vector3(0.015, 0.010, -0.022), tuck = 0.085,
		wing = [Vector3(0.0, -0.014, 0.026), Vector3(0.034, -0.032, 0.020), Vector3(0.072, -0.030, 0.016), Vector3(0.112, -0.004, 0.022), Vector3(0.152, 0.040, 0.046)],
		tail = Vector4(0.046, 0.128, 0.026, 0.62),
	},
	goose = {
		body = [Vector4(-0.56, 0.055, 0.0, 0.0), Vector4(-0.52, 0.060, 0.014, 0.012), Vector4(-0.485, 0.068, 0.028, 0.030), Vector4(-0.44, 0.066, 0.027, 0.028), Vector4(-0.36, 0.048, 0.022, 0.024),
				Vector4(-0.24, 0.022, 0.038, 0.042), Vector4(-0.12, 0.0, 0.085, 0.090), Vector4(0.04, -0.008, 0.100, 0.100), Vector4(0.18, 0.004, 0.066, 0.064), Vector4(0.27, 0.016, 0.026, 0.024)],
		beak = 2, legs = 0.0,
		shoulder = Vector3(0.070, 0.040, -0.06), tuck = 0.34,
		wing = [Vector3(0.0, -0.10, 0.17), Vector3(0.20, -0.15, 0.17), Vector3(0.38, -0.14, 0.15), Vector3(0.56, -0.06, 0.13), Vector3(0.70, 0.06, 0.11)],
		tail = Vector4(0.24, 0.37, 0.060, -0.10),
	},
	hawk = {
		body = [Vector4(-0.275, 0.018, 0.0, 0.0), Vector4(-0.245, 0.028, 0.012, 0.014), Vector4(-0.215, 0.032, 0.032, 0.032), Vector4(-0.165, 0.026, 0.038, 0.038), Vector4(-0.10, 0.008, 0.060, 0.058),
				Vector4(0.00, 0.000, 0.062, 0.060), Vector4(0.10, 0.006, 0.038, 0.036), Vector4(0.17, 0.012, 0.016, 0.014)],
		beak = 2, legs = 0.0, finger = 1.0,
		shoulder = Vector3(0.045, 0.025, -0.055), tuck = 0.26,
		wing = [Vector3(0.0, -0.06, 0.17), Vector3(0.15, -0.12, 0.17), Vector3(0.30, -0.12, 0.16), Vector3(0.44, -0.07, 0.14), Vector3(0.55, 0.00, 0.08)],
		tail = Vector4(0.13, 0.33, 0.055, -0.08),
	},
	crow = {
		body = [Vector4(-0.215, 0.018, 0.0, 0.0), Vector4(-0.170, 0.024, 0.012, 0.013), Vector4(-0.150, 0.028, 0.026, 0.026), Vector4(-0.115, 0.026, 0.034, 0.034), Vector4(-0.05, 0.006, 0.047, 0.048),
				Vector4(0.02, 0.000, 0.048, 0.048), Vector4(0.09, 0.006, 0.030, 0.030), Vector4(0.14, 0.012, 0.013, 0.013)],
		beak = 2, legs = 0.05, finger = 0.7,
		shoulder = Vector3(0.034, 0.022, -0.045), tuck = 0.20,
		wing = [Vector3(0.0, -0.04, 0.11), Vector3(0.11, -0.09, 0.11), Vector3(0.22, -0.09, 0.10), Vector3(0.33, -0.05, 0.09), Vector3(0.41, 0.01, 0.06)],
		tail = Vector4(0.11, 0.25, 0.032, -0.10),
	},
	bat = {
		body = [Vector4(-0.050, 0.004, 0.0, 0.0), Vector4(-0.044, 0.006, 0.008, 0.008), Vector4(-0.030, 0.008, 0.013, 0.013), Vector4(-0.008, 0.002, 0.015, 0.015), Vector4(0.020, 0.0, 0.011, 0.011), Vector4(0.036, 0.0, 0.002, 0.002)],
		beak = 1,
		shoulder = Vector3(0.010, 0.006, -0.016), tuck = 0.03,
		wing = [Vector3(0.0, -0.004, 0.050), Vector3(0.030, -0.026, 0.026), Vector3(0.055, -0.034, 0.048), Vector3(0.085, -0.020, 0.024), Vector3(0.120, 0.006, 0.030)],
		tail = Vector4(0.026, 0.050, 0.014, 0.0),
	},
}


# ------------------------------------------------------------------ 昆虫

## 一只蝴蝶。
##   UV   (沿翅缘的位置 0–1, 离翅缘多近 0–1)，花纹用它画
##   UV2  (部位：0 身体 1 前翅 2 后翅 3 后翅的尾突, 左右 ±1)
static func butterfly() -> ArrayMesh:
	# 翅的轮廓：x, z, 深色镶边在这里有多宽
	const FORE: Array[Vector3] = [Vector3(0.05, -0.12, 0.55), Vector3(0.30, -0.36, 0.72), Vector3(0.62, -0.58, 0.84), Vector3(0.88, -0.68, 1.0),
			Vector3(1.00, -0.62, 1.0), Vector3(0.98, -0.44, 1.0), Vector3(0.90, -0.22, 1.0), Vector3(0.80, -0.02, 1.0), Vector3(0.48, 0.04, 0.45), Vector3(0.05, 0.03, 0.30)]
	const HIND: Array[Vector3] = [Vector3(0.05, -0.02, 0.30), Vector3(0.42, -0.04, 0.40), Vector3(0.70, 0.08, 0.90), Vector3(0.80, 0.28, 1.0), Vector3(0.76, 0.50, 1.0),
			Vector3(0.62, 0.68, 1.0), Vector3(0.44, 0.76, 1.0), Vector3(0.24, 0.70, 1.0), Vector3(0.10, 0.48, 0.70), Vector3(0.04, 0.18, 0.40)]
	var s := Sheet.new()
	for side: float in [1.0, -1.0]:
		for wing in 2:
			var rim := FORE if wing == 0 else HIND
			var y := 0.012 if wing == 0 else 0.0         # 前翅压在后翅上面
			var root := s.vert(Vector3(0.10 * side, y, -0.08 if wing == 0 else 0.08), Vector3.UP, Vector2(0.5, 0.0), Vector2(1.0 + wing, side))
			for i in rim.size():
				s.vert(Vector3(rim[i].x * side, y, rim[i].y), Vector3.UP, Vector2(float(i) / (rim.size() - 1), rim[i].z), Vector2(1.0 + wing, side))
			for i in rim.size() - 1:
				s.face(root, root + 1 + i, root + 2 + i)
		var tail := s.v.size()
		for p: Vector2 in [Vector2(0.62, 0.66), Vector2(0.66, 1.04), Vector2(0.58, 1.06), Vector2(0.50, 0.72)]:
			s.vert(Vector3(p.x * side, 0.0, p.y), Vector3.UP, Vector2(0.5, 1.0), Vector2(3.0, side))
		s.face(tail, tail + 1, tail + 2)
		s.face(tail, tail + 2, tail + 3)
	s.spindle([Vector2(-0.30, 0.0), Vector2(-0.24, 0.035), Vector2(-0.08, 0.050), Vector2(0.10, 0.034), Vector2(0.42, 0.012), Vector2(0.46, 0.0)], 5, Vector2.ZERO)
	for side: float in [1.0, -1.0]:      # 触角
		var a := s.v.size()
		for p: Vector3 in [Vector3(0.012 * side, 0.02, -0.27), Vector3(0.20 * side, 0.08, -0.62), Vector3(0.23 * side, 0.08, -0.60)]:
			s.vert(p, Vector3.UP, Vector2.ZERO, Vector2.ZERO)
		s.face(a, a + 1, a + 2)
	return s.commit()


## 一只蜻蜓。翅膀拍得太快，看不清单片，画成上下几层半透明的薄片。
##   UV   翅面上的位置
##   UV2  (部位：0 身体 1 翅, 这一层翅在扇动范围里的高低 -1..1)
static func dragonfly() -> ArrayMesh:
	var s := Sheet.new()
	s.spindle([Vector2(-0.30, 0.0), Vector2(-0.27, 0.055), Vector2(-0.20, 0.060), Vector2(-0.17, 0.030), Vector2(-0.12, 0.062), Vector2(0.03, 0.055),
			Vector2(0.10, 0.026), Vector2(0.55, 0.020), Vector2(0.68, 0.026), Vector2(0.72, 0.0)], 6, Vector2.ZERO)
	for side: float in [1.0, -1.0]:
		for pair in 2:
			var z := -0.10 if pair == 0 else 0.0
			var sweep := -0.06 if pair == 0 else 0.08
			var span := 0.70 if pair == 0 else 0.66
			var chord := 0.13 if pair == 0 else 0.17
			for layer: float in [-1.0, 0.0, 1.0]:
				var a := s.v.size()
				for p: Vector2 in [Vector2(0.0, 0.32), Vector2(0.35, 0.08), Vector2(0.80, 0.0), Vector2(1.0, 0.34), Vector2(0.97, 0.62), Vector2(0.75, 0.94), Vector2(0.35, 0.92), Vector2(0.0, 0.66)]:
					s.vert(Vector3((0.04 + p.x * span) * side, 0.05, z + sweep * p.x + (p.y - 0.4) * chord), Vector3.UP, p, Vector2(1.0, layer))
				for i in range(1, 7):
					s.face(a, a + i, a + i + 1)
	return s.commit()


## 一小群萤火虫：每只是一张朝向镜头的小方片。
##   VERTEX.xy  方片的角
##   UV、UV2    四个随机数。UV2.y 从小到大排好，数量少的时候先留小的
static func fireflies(count: int) -> ArrayMesh:
	var rng := RandomNumberGenerator.new()
	rng.seed = 41
	var s := Sheet.new()
	for i in count:
		var a := Vector2(rng.randf(), rng.randf())
		var b := Vector2(rng.randf(), (i + 0.5) / count)
		var first := s.v.size()
		for p: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			s.vert(Vector3(p.x, p.y, 0.0), Vector3.UP, a, b)
		s.face(first, first + 1, first + 2)
		s.face(first, first + 2, first + 3)
	return s.commit()


# ------------------------------------------------------------------ 鸟

## 一只鸟。shape 用 SHAPES 里的一项，其中：
##   body   从喙尖到尾根的截面，每项 (z, 中心高度, 半宽, 半高)
##   wing   从肩到翅尖的几个站位，每项 (离肩多远, 前缘 z, 后缘 z)
##   tail   (起点 z, 终点 z, 半宽, 中间比两侧短多少)：最后一项是正数时尾巴分叉，负数时是圆尾
##   beak   喙占前几个截面
##   breast 到哪里为止用胸前的颜色（z），没写就没有
##   legs   腿长，0 = 不画腿
##   finger 翅尖分开的程度，猛禽用
## 顶点数据：
##   COLOR    背、腹、翅、点缀四种颜色各占多少，剩下的是喙和腿的颜色
##   CUSTOM0  xyz 收起翅膀时的位置，w 部位
##   UV       (沿翼展 0–1, 前缘到后缘 0–1)；尾巴是 (离中线多远, 离尾根多远)；身体是 (是不是胸前, 0)
##   UV2      翅膀：(左右 ±1, 肩离中线多远)
static func bird(shape: Dictionary) -> ArrayMesh:
	var s := Sheet.new()
	s.folds = true
	var body: Array = shape.body
	const AROUND := 8
	for i in body.size():
		var c: Vector4 = body[i]
		for k in AROUND + 1:
			var a := TAU * k / AROUND
			var out := Vector3(sin(a), cos(a), 0.0)
			var ahead: Vector4 = body[mini(i + 1, body.size() - 1)]
			var behind: Vector4 = body[maxi(i - 1, 0)]
			var lean := -(ahead.w - behind.w) / maxf(ahead.x - behind.x, 0.001)
			var p := Vector3(out.x * c.z, c.y + out.y * c.w, c.x)
			var back := smoothstep(-0.25, 0.35, out.y)
			var tone := Color(back, 1.0 - back, 0.0, 0.0)
			if i < int(shape.beak):
				tone = Color(0.0, 0.0, 0.0, 0.0)
			elif shape.has("cap") and c.x < float(shape.cap):       # 头顶或前胸的点缀色
				var on := smoothstep(0.0, 0.5, out.y) if shape.get("cap_top", true) else smoothstep(0.3, -0.3, out.y)
				tone = tone * (1.0 - on) + Color(0.0, 0.0, 0.0, on)
			s.bird_vert(p, (out + Vector3(0.0, 0.0, lean)).normalized(), Vector2(float(c.x < shape.get("breast", -INF)), 0.0), tone, p, Part.BODY)
	for i in body.size() - 1:
		for k in AROUND:
			var q := i * (AROUND + 1) + k
			s.face(q, q + AROUND + 1, q + 1)
			s.face(q + 1, q + AROUND + 1, q + AROUND + 2)
	_eyes(s, shape)
	var wing: Array = shape.wing
	var shoulder: Vector3 = shape.shoulder
	var half: float = (wing[-1] as Vector3).x
	for side: float in [1.0, -1.0]:
		var first := s.v.size()
		for i in wing.size():
			var w: Vector3 = wing[i]
			var span := w.x / half
			for k in 3:
				var f := k * 0.5
				var lift := 0.10 * (w.z - w.y) * sin(PI * minf(f + 0.15, 1.0)) * (1.0 - 0.6 * span)      # 翅面中间拱起一点
				var p := Vector3((shoulder.x + w.x) * side, shoulder.y + lift, shoulder.z + lerpf(w.y, w.z, f))
				# 收起时贴在身体侧面：前缘朝下，后缘搭在背上，翅尖收到尾根上方
				var z := lerpf(shoulder.z - 0.02 * half, float(shape.tuck), pow(span, 0.85))
				var ring := _ring_at(body, z)
				var open := lerpf(14.0, 40.0, smoothstep(0.0, 0.22, span)) * (1.0 - smoothstep(0.45, 1.0, span) * 0.9)
				var angle := deg_to_rad(lerpf(24.0, 48.0, span) + (f * 2.0 - 1.0) * open)
				var tuck := Vector3(cos(angle) * ring.y * 1.07 * side, ring.x + sin(angle) * ring.z * 1.07, z)
				var inner := 1.0 - smoothstep(0.35, 0.75, span)
				var tone := Color(0.55 * inner, 0.0, 1.0 - 0.55 * inner, 0.0)
				s.bird_vert(p, Vector3.UP, Vector2(span, f), tone, tuck, Part.WING, Vector2(side, shoulder.x))
		for i in wing.size() - 1:
			for k in 2:
				var q := first + i * 3 + k
				s.face(q, q + 3, q + 1)
				s.face(q + 1, q + 3, q + 4)
		if shape.get("finger", 0.0) > 0.0:
			_fingers(s, wing, shoulder, side, shape)
	_tail(s, shape)
	if shape.get("legs", 0.0) > 0.0:
		var hip := _ring_at(body, 0.012)
		for side: float in [1.0, -1.0]:
			var a := s.v.size()
			var up := Vector3(hip.y * 0.45 * side, hip.x - hip.z * 0.8, 0.012)
			var foot := Vector3(up.x, up.y - float(shape.legs), 0.004)
			for p: Vector3 in [up, foot + Vector3(-0.0022, 0, 0), foot + Vector3(0.0022, 0, 0), foot + Vector3(0, 0.001, -0.016), foot + Vector3(0, 0.001, 0.010)]:
				s.bird_vert(p, Vector3.BACK, Vector2.ZERO, Color(0, 0, 0, 0), p, Part.LEG)
			s.face(a, a + 1, a + 2)
			s.face(a + 1, a + 3, a + 4)
	return s.commit()


static func _eyes(s: Sheet, shape: Dictionary) -> void:
	if not shape.has("eye"):
		return
	var e: Vector4 = shape.eye          # x, y, z, 大小
	for side: float in [1.0, -1.0]:
		var a := s.v.size()
		for k in 4:
			var o := Vector2.from_angle(TAU * k / 4.0 + 0.4) * e.w
			var p := Vector3(e.x * side, e.y + o.y, e.z + o.x)
			s.bird_vert(p, Vector3(side, 0.3, -0.2).normalized(), Vector2.ZERO, Color(0, 0, 0, 0), p, Part.BODY)
		s.face(a, a + 1, a + 2)
		s.face(a, a + 2, a + 3)


static func _tail(s: Sheet, shape: Dictionary) -> void:
	var t: Vector4 = shape.tail
	var y: float = _ring_at(shape.body, t.x).x + 0.002
	const RAYS := 6
	var root := s.v.size()
	s.bird_vert(Vector3(0.0, y, t.x), Vector3.UP, Vector2.ZERO, Color(0.4, 0, 0.6, 0), Vector3(0.0, y, t.x), Part.TAIL)
	for i in RAYS + 1:
		var f := i / float(RAYS) * 2.0 - 1.0
		var p := Vector3(f * t.z, y - absf(f) * t.z * 0.35, t.x + (t.y - t.x) * (1.0 - t.w * (1.0 - absf(f) if t.w > 0.0 else -absf(f) * absf(f))))
		s.bird_vert(p, Vector3.UP, Vector2(absf(f), 1.0), Color(0.0, 0.25 * float(absf(f) > 0.9), 1.0, 0.0), p, Part.TAIL)
	for i in RAYS:
		s.face(root, root + 1 + i, root + 2 + i)


## 猛禽翅尖分开的几根长羽毛。
static func _fingers(s: Sheet, wing: Array, shoulder: Vector3, side: float, shape: Dictionary) -> void:
	var a: Vector3 = wing[-2]
	var b: Vector3 = wing[-1]
	var half := b.x
	for i in 4:
		var f := i / 3.0
		var from := Vector2(lerpf(b.x, a.x, 0.35 + 0.35 * f), lerpf(b.y, b.z, 0.10 + 0.80 * f) - 0.02 * half)
		var to := from + Vector2.from_angle(lerpf(-0.05, 0.75, f)) * half * lerpf(0.36, 0.30, f) * float(shape.finger)
		var wide := Vector2(-0.3, 1.0) * half * 0.042
		var first := s.v.size()
		for p: Vector2 in [from - wide, from + wide, to + wide * 0.3, to - wide * 0.3]:
			var at := Vector3((shoulder.x + p.x) * side, shoulder.y, shoulder.z + p.y)
			s.bird_vert(at, Vector3.UP, Vector2(p.x / half, 0.5), Color(0, 0, 1, 0), at, Part.WING, Vector2(side, shoulder.x))
		s.face(first, first + 1, first + 2)
		s.face(first, first + 2, first + 3)


## 身体在 z 处的截面：(中心高度, 半宽, 半高)。
static func _ring_at(body: Array, z: float) -> Vector3:
	for i in range(1, body.size()):
		var a: Vector4 = body[i - 1]
		var b: Vector4 = body[i]
		if z <= b.x:
			var f := clampf((z - a.x) / maxf(b.x - a.x, 1e-4), 0.0, 1.0)
			return Vector3(lerpf(a.y, b.y, f), lerpf(a.z, b.z, f), lerpf(a.w, b.w, f))
	var c: Vector4 = body[-1]
	return Vector3(c.y, c.z, c.w)


# ------------------------------------------------------------------ 拼网格

class Sheet:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var c := PackedColorArray()
	var x := PackedFloat32Array()
	var i := PackedInt32Array()
	var folds := false

	func vert(p: Vector3, normal: Vector3, a: Vector2, b: Vector2) -> int:
		v.append(p)
		n.append(normal)
		uv.append(a)
		uv2.append(b)
		return v.size() - 1

	func bird_vert(p: Vector3, normal: Vector3, a: Vector2, tone: Color, tuck: Vector3, part: int, hinge := Vector2.ZERO) -> void:
		vert(p, normal, a, hinge)
		c.append(tone)
		x.append_array([tuck.x, tuck.y, tuck.z, float(part)])

	## 自动排成正面朝外的顺序：外面就是法线指的那一边。左右翅膀是镜像的，不用各写一遍。
	func face(a: int, b: int, d: int) -> void:
		var out := n[a] + n[b] + n[d]
		i.append_array([a, b, d] if (v[d] - v[a]).cross(v[b] - v[a]).dot(out) >= 0.0 else [a, d, b])

	## 绕 Z 轴旋成的细长身体。rings 每项 (z, 半径)。
	func spindle(rings: Array[Vector2], around: int, tag: Vector2) -> void:
		var first := v.size()
		for r in rings:
			for k in around:
				var a := TAU * k / around
				vert(Vector3(sin(a) * r.y, cos(a) * r.y, r.x), Vector3(sin(a), cos(a), 0.0), Vector2(float(k) / around, r.x), tag)
		for j in rings.size() - 1:
			for k in around:
				var q := first + j * around
				var m := (k + 1) % around
				face(q + k, q + k + around, q + m)
				face(q + m, q + k + around, q + m + around)

	func commit() -> ArrayMesh:
		var a := []
		a.resize(Mesh.ARRAY_MAX)
		a[Mesh.ARRAY_VERTEX] = v
		a[Mesh.ARRAY_NORMAL] = n
		a[Mesh.ARRAY_TEX_UV] = uv
		a[Mesh.ARRAY_TEX_UV2] = uv2
		a[Mesh.ARRAY_INDEX] = i
		var format := 0
		if folds:
			a[Mesh.ARRAY_COLOR] = c
			a[Mesh.ARRAY_CUSTOM0] = x
			format = Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], {}, format)
		return mesh
