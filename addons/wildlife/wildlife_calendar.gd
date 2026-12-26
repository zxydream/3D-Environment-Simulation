extends RefCounted
## 小生物的日历：每种生物在什么季节、什么时辰、什么天气出来，出来多少。
## 想改习性只改这一个文件。

const NAMES := {
	butterfly = "蝴蝶", dragonfly = "蜻蜓", firefly = "萤火虫", moth = "飞蛾", small_bird = "小鸟", swallow = "燕子",
	hawk = "鹰", crow = "寒鸦", goose = "雁群", bat = "蝙蝠",
}
## 季节：开始出现、多起来、开始变少、消失。0 初春（3 月 1 日），1 初夏，2 初秋，3 初冬，4 又是初春。没写的四季都有。
const SEASONS := {
	butterfly = [0.20, 0.65, 2.05, 2.75],      # 3 月下旬到 11 月初
	dragonfly = [0.70, 1.10, 2.20, 2.80],      # 5 月到 11 月初
	firefly = [0.68, 1.05, 1.75, 2.10],        # 5 月到 9 月初
	moth = [0.35, 0.90, 2.30, 2.95],
	swallow = [0.35, 0.65, 1.95, 2.25],        # 4 月来，9 月走
	crow = [2.55, 2.95, 4.00, 4.30],           # 深秋到初春
	bat = [0.50, 0.90, 2.30, 2.70],            # 冬天冬眠
}
const GOING_NORTH := [-0.10, 0.10, 0.40, 0.60]     # 雁群春天北上
const GOING_SOUTH := [2.25, 2.55, 2.95, 3.15]      # 秋天南下


## 某个季节处在一段区间里的程度（0–1），可以跨年。
static func within(season: float, s: Array) -> float:
	var best := 0.0
	for shift: float in [-4.0, 0.0, 4.0]:
		var x := season + shift
		best = maxf(best, smoothstep(s[0], s[1], x) * (1.0 - smoothstep(s[2], s[3], x)))
	return best


## 雁群往哪边飞：1 向南，-1 向北，0 不是迁徙的季节。
static func migration(season: float) -> float:
	var south := within(season, GOING_SOUTH)
	var north := within(season, GOING_NORTH)
	return 0.0 if maxf(south, north) <= 0.0 else (1.0 if south > north else -1.0)


## 现在每种生物有多活跃（0–1）。now 里是 season、hour、sun_height（太阳高度，度）、daylight、temperature、wind_speed、rain、snow。
static func activity(now: Dictionary) -> Dictionary:
	var season: float = now.season
	var sun: float = now.sun_height
	var warm: float = now.temperature
	var wind: float = now.wind_speed
	var wet: float = now.rain + now.snow
	var dry := 1.0 - smoothstep(0.02, 0.15, wet)
	# 同样的太阳高度，云越厚天越暗：0 阴天，1 晴天
	var open_sky := smoothstep(0.45, 0.95, now.daylight / maxf(0.03 + 0.97 * smoothstep(-6.0, 12.0, sun), 0.05))
	var out := {}
	for kind: String in NAMES:
		out[kind] = within(season, SEASONS[kind]) if SEASONS.has(kind) else 1.0
	# 蝴蝶靠太阳暖身子：要有太阳、暖和、没有大风
	out.butterfly *= smoothstep(6.0, 18.0, sun) * smoothstep(11.0, 16.0, warm) * dry * (1.0 - smoothstep(5.5, 10.0, wind)) * lerpf(0.5, 1.0, open_sky)
	out.dragonfly *= smoothstep(0.0, 10.0, sun) * smoothstep(12.0, 17.0, warm) * dry * (1.0 - smoothstep(7.0, 12.0, wind))
	# 萤火虫天黑后半小时最多，过了半夜渐渐歇下
	var late := fposmod(float(now.hour) - 18.0, 24.0)
	out.firefly *= (1.0 - smoothstep(-8.0, -2.5, sun)) * lerpf(1.0, 0.25, smoothstep(6.0, 8.5, late)) * smoothstep(9.0, 15.0, warm) * (1.0 - smoothstep(0.03, 0.25, wet)) * (1.0 - smoothstep(4.0, 8.5, wind))
	out.moth *= (1.0 - smoothstep(-6.0, 0.0, sun)) * smoothstep(5.0, 11.0, warm) * dry * (1.0 - smoothstep(6.0, 10.0, wind))
	# 小鸟四季都有，冬天少一些；暴雨大风时躲在树里
	out.small_bird *= smoothstep(-5.0, 0.0, sun) * lerpf(1.0, 0.62, within(season, [2.7, 3.1, 3.8, 4.2])) * (1.0 - smoothstep(0.55, 0.9, wet)) * (1.0 - smoothstep(12.0, 16.0, wind))
	out.swallow *= smoothstep(-3.0, 3.0, sun) * smoothstep(6.0, 11.0, warm) * (1.0 - smoothstep(0.25, 0.55, wet)) * (1.0 - smoothstep(11.0, 16.0, wind))
	out.hawk *= smoothstep(12.0, 22.0, sun) * open_sky * dry * (1.0 - smoothstep(11.0, 16.0, wind))      # 要有太阳晒出来的上升气流
	out.crow *= smoothstep(-4.0, 2.0, sun) * (1.0 - smoothstep(0.5, 0.9, wet)) * (1.0 - smoothstep(12.0, 17.0, wind))
	out.goose *= maxf(within(season, GOING_SOUTH), within(season, GOING_NORTH)) * smoothstep(-6.0, 0.0, sun) * (1.0 - smoothstep(0.1, 0.4, wet)) * lerpf(0.5, 1.0, open_sky)
	# 蝙蝠黄昏最多，入夜后剩下一些
	out.bat *= (1.0 - smoothstep(-3.0, 2.0, sun)) * lerpf(0.35, 1.0, smoothstep(-22.0, -10.0, sun)) * smoothstep(7.0, 12.0, warm) * dry * (1.0 - smoothstep(6.0, 11.0, wind))
	return out
