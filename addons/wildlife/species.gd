extends RefCounted
## 蝴蝶、蜻蜓、小鸟的种类和颜色。换颜色、加种类都在这里。季节：0 初春，1 初夏，2 初秋，3 初冬。

## 每种蝴蝶：名字，季节（从、到），有多常见，大小，主色，镶边（颜色, 宽），斑点（颜色, 花纹）。最多八种。
## 花纹：0 素色，1 翅脉，1.6 翅脉加尾突，2 眼斑，3 前翅尖的黑斑
const BUTTERFLIES: Array[Array] = [
	["菜粉蝶", 0.15, 2.8, 1.3, 0.90, Color(0.95, 0.95, 0.88), Color(0.22, 0.21, 0.22), 0.02, Color(0.25, 0.24, 0.25), 3.0],
	["黄粉蝶", 0.15, 3.0, 1.0, 0.85, Color(0.98, 0.84, 0.20), Color(0.30, 0.20, 0.08), 0.10, Color(0.85, 0.55, 0.10), 0.0],
	["灰蝶", 0.45, 2.5, 1.0, 0.65, Color(0.38, 0.52, 0.92), Color(0.12, 0.12, 0.20), 0.09, Color(0.92, 0.93, 0.96), 1.0],
	["金凤蝶", 0.60, 2.3, 0.8, 1.35, Color(0.98, 0.83, 0.36), Color(0.07, 0.06, 0.06), 0.26, Color(0.98, 0.85, 0.42), 1.6],
	["赤蛱蝶", 0.80, 2.9, 0.9, 1.05, Color(0.95, 0.42, 0.10), Color(0.12, 0.07, 0.05), 0.18, Color(0.97, 0.94, 0.86), 1.0],
	["碧凤蝶", 0.90, 2.1, 0.7, 1.40, Color(0.06, 0.24, 0.34), Color(0.03, 0.04, 0.06), 0.24, Color(0.85, 0.22, 0.25), 1.6],
	["孔雀蛱蝶", 0.30, 2.6, 0.6, 1.00, Color(0.72, 0.20, 0.10), Color(0.16, 0.10, 0.08), 0.12, Color(0.35, 0.45, 0.85), 2.0],
	["蛇眼蝶", 1.00, 2.4, 0.7, 0.95, Color(0.40, 0.28, 0.17), Color(0.22, 0.15, 0.10), 0.10, Color(0.95, 0.80, 0.40), 2.0],
]
const MOTH: Array[Array] = [
	["灯蛾", 0.0, 4.0, 1.0, 0.70, Color(0.78, 0.70, 0.56), Color(0.45, 0.36, 0.26), 0.12, Color(0.42, 0.34, 0.25), 2.0],
	["尺蛾", 0.0, 4.0, 1.0, 0.55, Color(0.62, 0.55, 0.45), Color(0.36, 0.30, 0.24), 0.10, Color(0.85, 0.78, 0.65), 0.0],
]
## 蜻蜓：名字，季节（从、到），有多常见，身体颜色。最多四种。夏天蓝绿的多，入秋以后是红蜻蜓。
const DRAGONFLIES: Array[Array] = [
	["碧伟蜓", 0.6, 2.2, 1.0, Color(0.20, 0.62, 0.30)],
	["蓝晏蜓", 0.7, 2.3, 1.0, Color(0.14, 0.45, 0.80)],
	["黄蜻", 1.0, 2.6, 0.8, Color(0.86, 0.60, 0.16)],
	["赤蜻", 1.7, 2.9, 1.6, Color(0.82, 0.12, 0.07)],
]
## 林间小鸟：名字，季节（从、到），有多常见，背、腹、翅、头顶、喙和腿、胸和脸。最多六种。
const SMALL_BIRDS: Array[Array] = [
	["麻雀", 0.0, 4.0, 1.2, Color(0.43, 0.36, 0.28), Color(0.78, 0.74, 0.67), Color(0.33, 0.27, 0.21), Color(0.41, 0.25, 0.16), Color(0.20, 0.16, 0.13), Color(0.66, 0.61, 0.53)],
	["大山雀", 0.0, 4.0, 1.0, Color(0.38, 0.44, 0.30), Color(0.82, 0.78, 0.50), Color(0.34, 0.40, 0.48), Color(0.07, 0.08, 0.11), Color(0.13, 0.13, 0.14), Color(0.86, 0.78, 0.36)],
	["知更鸟", 0.0, 4.0, 0.7, Color(0.41, 0.36, 0.28), Color(0.78, 0.75, 0.68), Color(0.35, 0.30, 0.23), Color(0.41, 0.36, 0.28), Color(0.24, 0.19, 0.15), Color(0.72, 0.35, 0.16)],
	["蓝鹀", 0.4, 2.4, 0.7, Color(0.25, 0.32, 0.44), Color(0.43, 0.50, 0.59), Color(0.17, 0.21, 0.28), Color(0.20, 0.27, 0.41), Color(0.25, 0.25, 0.27), Color(0.32, 0.41, 0.54)],
]
## 其余的鸟和蝙蝠各一套：背、腹、翅、点缀、喙和腿。
const PLUMAGE := {
	swallow = [Color(0.08, 0.105, 0.18), Color(0.92, 0.89, 0.82), Color(0.07, 0.08, 0.12), Color(0.48, 0.20, 0.12), Color(0.05, 0.05, 0.05)],
	hawk = [Color(0.36, 0.25, 0.16), Color(0.80, 0.70, 0.54), Color(0.26, 0.18, 0.12), Color(0.36, 0.25, 0.16), Color(0.75, 0.60, 0.18)],
	crow = [Color(0.08, 0.085, 0.10), Color(0.11, 0.11, 0.12), Color(0.055, 0.055, 0.07), Color(0.08, 0.08, 0.09), Color(0.05, 0.05, 0.05)],
	goose = [Color(0.42, 0.37, 0.31), Color(0.78, 0.74, 0.68), Color(0.24, 0.21, 0.18), Color(0.42, 0.37, 0.31), Color(0.85, 0.48, 0.16)],
	bat = [Color(0.22, 0.17, 0.14), Color(0.33, 0.26, 0.21), Color(0.16, 0.12, 0.11), Color(0.22, 0.17, 0.14), Color(0.12, 0.09, 0.08)],
}


## 这一种在这个季节有多常见，0 = 不是它的季节。
static func share_of(s: Array, season: float) -> float:
	var from: float = s[1]
	var to: float = s[2]
	return float(s[3]) * (1.0 if to - from >= 4.0 else smoothstep(from, from + 0.15, season) * (1.0 - smoothstep(to - 0.2, to, season)))


## 按季节和常见程度挑一种，luck 是 0–1 的随机数。都不在季节里时返回 -1。
static func pick(list: Array[Array], season: float, luck: float) -> int:
	var total := 0.0
	var share := PackedFloat32Array()
	for s in list:
		total += share_of(s, season)
		share.append(total)
	if total <= 0.0:
		return -1
	for i in share.size():
		if luck * total < share[i]:
			return i
	return list.size() - 1


static func wing_parameters(list: Array[Array]) -> Dictionary:
	var main := PackedVector4Array()
	var edge := PackedVector4Array()
	var mark := PackedVector4Array()
	for b in list:
		main.append(_with(b[5], b[4]))
		edge.append(_with(b[6], b[7]))
		mark.append(_with(b[8], b[9]))
	return {wing_main = main, wing_edge = edge, wing_mark = mark}


static func colors(list: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for c: Color in list:
		out.append(Vector3(c.r, c.g, c.b))
	return out


static func _with(c: Color, w: float) -> Vector4:
	return Vector4(c.r, c.g, c.b, w)
