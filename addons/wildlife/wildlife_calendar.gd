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
## 会叫的：前八种是看得见的那些鸟，后面的只听得到、看不到。
const CALLERS := {
	sparrow = "麻雀", tit = "大山雀", robin = "知更鸟", bunting = "蓝鹀", swallow = "燕子", hawk = "鹰", crow = "寒鸦", goose = "雁群",
	blackbird = "乌鸫", lark = "云雀", cuckoo = "布谷鸟", owl = "猫头鹰",
	cicada = "知了", late_cicada = "寒蝉", cricket = "蟋蟀", katydid = "纺织娘", guoguo = "蝈蝈", grasshopper = "蝗虫",
}
## 在什么季节叫，写法和 SEASONS 一样。冬天只剩麻雀、知更鸟、寒鸦和猫头鹰，一只虫都不叫。
const CALL_SEASONS := {
	tit = [-0.35, 0.05, 1.10, 1.45],           # 2 月开唱，7 月中歇下；别的时候只偶尔叫一两声
	robin = [-0.70, -0.10, 1.05, 1.40],        # 秋天还会再唱一季，见 singing()
	bunting = [0.45, 0.65, 1.30, 1.65],
	blackbird = [-0.25, 0.10, 1.15, 1.50],
	lark = [-0.20, 0.20, 1.20, 1.60],
	cuckoo = [0.48, 0.66, 1.20, 1.55],         # 4 月中到 7 月中
	cicada = [1.15, 1.40, 1.95, 2.15],         # 6 月中到 9 月中，伏天最响
	late_cicada = [1.62, 1.85, 2.20, 2.42],    # 立秋前后到 10 月初
	guoguo = [1.20, 1.50, 2.05, 2.35],
	katydid = [1.45, 1.70, 2.20, 2.50],
	grasshopper = [1.35, 1.65, 2.35, 2.70],
	cricket = [1.55, 1.85, 2.50, 2.80],        # 7 月底到 11 月中
}
const AUTUMN_SONG := [1.85, 2.15, 3.10, 3.60]      # 知更鸟的秋歌，一直唱到春天的歌接上
const OWL_SUMMER := [0.48, 0.78, 1.75, 2.10]       # 红角鸮夏天来，其余时候是灰林鸮
const OWL_WINTER := [1.95, 2.25, 4.35, 4.70]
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


## 现在每种叫得有多起劲（0–1）。now 和 activity() 的一样。燕子、鹰、寒鸦、雁群飞来了才叫，不在这里。
static func singing(now: Dictionary) -> Dictionary:
	var season: float = now.season
	var sun: float = now.sun_height
	var warm: float = now.temperature
	var wind: float = now.wind_speed
	var wet: float = now.rain + now.snow
	var dry := 1.0 - smoothstep(0.02, 0.15, wet)
	var out := {}
	for kind: String in CALLERS:
		out[kind] = within(season, CALL_SEASONS[kind]) if CALL_SEASONS.has(kind) else 1.0
	# 鸟清晨唱得最欢，中午歇着，傍晚再唱一阵；风大雨大时不作声
	var calm := (1.0 - smoothstep(0.25, 0.6, wet)) * (1.0 - smoothstep(8.0, 13.0, wind)) * lerpf(0.5, 1.0, smoothstep(-8.0, 4.0, warm))
	var morning := 1.0 - smoothstep(12.0, 40.0, sun) if now.hour < 12.0 else 0.0
	var evening := 0.75 * (1.0 - smoothstep(3.0, 16.0, sun)) if now.hour >= 12.0 else 0.0
	var eager := maxf(morning, evening)
	var song := calm * lerpf(0.4, 1.0, eager)
	out.sparrow = calm * lerpf(0.65, 1.0, eager) * smoothstep(-5.0, 0.0, sun) * lerpf(0.7, 1.0, within(season, [-0.2, 0.3, 1.8, 2.4]))      # 麻雀整天叽叽喳喳
	out.tit = song * smoothstep(-6.0, -1.0, sun) * maxf(out.tit, 0.3)
	out.robin = song * smoothstep(-9.0, -5.0, sun) * maxf(out.robin, 0.7 * within(season, AUTUMN_SONG))
	out.bunting *= song * smoothstep(-4.0, 1.0, sun)
	out.blackbird *= calm * lerpf(0.22, 1.0, eager) * smoothstep(-10.0, -6.0, sun)      # 天没亮就开唱，天黑透了才停
	out.lark *= calm * smoothstep(-5.0, 2.0, sun) * lerpf(1.0, 0.5, smoothstep(40.0, 62.0, sun))
	out.cuckoo *= calm * smoothstep(-10.0, -4.0, sun) * lerpf(0.5, 1.0, eager)
	out.owl = maxf(0.8 * within(season, OWL_SUMMER), within(season, OWL_WINTER)) * (1.0 - smoothstep(-10.0, -5.0, sun)) * dry * (1.0 - smoothstep(5.0, 9.0, wind))
	# 虫都要暖和。蝉、蝈蝈、蝗虫在太阳底下叫，蟋蟀和纺织娘在夜里叫
	var quiet := dry * (1.0 - smoothstep(7.0, 12.0, wind))
	var dark := 1.0 - smoothstep(-5.0, 3.0, sun)
	var late := fposmod(float(now.hour) - 18.0, 24.0)
	out.cicada *= quiet * smoothstep(19.0, 24.0, warm) * smoothstep(2.0, 12.0, sun)
	out.late_cicada *= quiet * smoothstep(14.0, 19.0, warm) * smoothstep(-1.0, 7.0, sun)
	out.guoguo *= quiet * smoothstep(16.0, 22.0, warm) * smoothstep(4.0, 14.0, sun)
	out.grasshopper *= quiet * smoothstep(11.0, 17.0, warm) * smoothstep(6.0, 16.0, sun)
	out.cricket *= quiet * smoothstep(5.0, 11.0, warm) * lerpf(0.15, 1.0, dark)
	out.katydid *= quiet * smoothstep(12.0, 17.0, warm) * dark * lerpf(1.0, 0.35, smoothstep(5.5, 8.5, late))
	return out
