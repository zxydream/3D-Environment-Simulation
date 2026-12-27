# Sky Weather · 天空与天气

一个节点就有太阳、月亮、星空、会飘的体积云、昼夜和七种天气。Meadow Grass 草地和 River Water 河流放在同一个场景里时，会自动跟着下雨、涨水、积雪。

- **版本**：Godot 4.7 及以上（用到 4.7 新增的 `DrawableTexture2D`）。在 4.8 上开发和测试
- **渲染器**：Forward+、Mobile、Compatibility 都能用，亮度和颜色已经对齐
- **独立**：不依赖其它插件，不需要改项目设置

## 三步放进你的项目

1. 把整个 `addons/sky_weather` 文件夹拷到目标项目的 `addons/` 下（连同 `.uid`、`.import` 文件）
2. 场景里添加 **SkyWeather3D** 节点。太阳光、环境光、雾和天空都由它创建，**请删掉原来的 WorldEnvironment 和 DirectionalLight3D**。想保留它们，就填到"关联"一栏，插件会接管，其它设置不动
3. 在检查器里选时刻和天气

不启用插件也能用。

## 天气

`Weather` 选一项，画面用 `Transition Time` 秒平滑过渡：云先聚起来，雨才开始下；雨先停，云才散。

| 天气 | 天空 | 地面 |
|---|---|---|
| 晴 / 多云 | 零星或成片的积云，太阳被云挡住时地面变暗 | 慢慢变干。刚下过雨、太阳又不高时会出现彩虹 |
| 阴 | 灰白的层云，没有明显影子 | |
| 雨 | 低沉的雨云，近处雨丝，远处雨幕 | 溅起水花，约 45 秒湿透，随后积水 |
| 雷暴 | 高耸的雷雨云，大风，平均每分钟 9 道闪电 | 约 25 秒湿透。闪电会照亮地面 |
| 雪 | 灰白的雪云，近处雪花，远处雪幕 | 约 1 分半盖住地面，气温回到零上后化成水 |
| 雾 | 低云，百米外看不清 | |

`Auto Change` 大于 0 时，每隔几分钟自动换一种，按常理衔接：晴、多云、阴、雨、雷暴逐级变化。各季的机会不同：春天雨多，夏天多雷暴，秋天多晴天和雾；平均气温低于 7℃ 时雨开始变成雪，低于 3℃ 时只下雪。

**气温**由纬度、季节、时刻和天气算出，用 `temperature` 读取，`Temperature Offset` 整体加减几度。下雪时一定降到零下。

**四季**由 `Day Of Year` 决定，南半球自动相反，南北纬 15 度以内一直是夏天。它影响白天长短、太阳高度、气温和天气的机会；草地和树林插件会跟着返青、开花、变黄、落叶。让日期自己走：先让 `Day Length` 大于 0，再把 `Season Days` 设成一季几个游戏日。例如一天 20 分钟、一季 7 天，一年就是 9 个多小时。

**自己的天气**：新建一个 `WeatherPreset` 资源，调好云量、雾、雨雪、风，交给 `set_preset()`。自带的七种在 `presets/` 里，可以复制一份来改。

## 和场景互动

| 谁 | 怎么接 | 效果 |
|---|---|---|
| 草地、河流插件 | 不用设置 | 见各自的说明 |
| 任意物体 | 加入 `weather_surface` 组，子节点一起生效 | 淋湿变深变亮，朝上的面积雪。用 Material Overlay 叠加，不改原来的材质，天晴后自动摘掉。会动的刚体滚动时，积雪跟着转并掉落，停稳后重新积起 |
| 屋顶、桥、地形 | 有碰撞体就行 | 挡住雨雪，屋檐下保持干燥，水花溅在正确的高度 |
| 自己的水面 | 加入 `water_surface` 组，实现 `get_surface_height_at(世界坐标) -> float` | 雨落在水面上，而不是水底 |
| 自己的脚本 | 加入 `weather_listener` 组，实现 `_on_weather(w: Dictionary)` | 天气变化时收到通知 |

```gdscript
func _ready():
	add_to_group("weather_listener")

# 都是 0–1：rain 雨，snow 雪，wetness 地面湿度，puddles 积水，snow_cover 积雪，gust 阵风强弱，daylight 天有多亮
# season 从 0 到 4：0 初春，1 初夏，2 初秋，3 初冬。hour 是钟点（0–24），sun_height 是太阳高度（度，落山后是负的）
# wind_speed 单位米/秒，wind_direction 单位度，temperature 单位℃
func _on_weather(w: Dictionary) -> void:
	$Umbrella.visible = w.rain > 0.1
	$Flag.speed_scale = w.wind_speed * 0.2
```

## 常用代码

```gdscript
var sky: SkyWeather3D = $SkyWeather3D

sky.weather = SkyWeather3D.Weather.STORM       # 平滑过渡过去
sky.jump_to(SkyWeather3D.Weather.SNOW)         # 立刻变成，积雪也直接到位。切场景、跳过时间时用
sky.set_preset(preload("res://my_weather.tres"), 20.0)    # 用 20 秒变成自己的天气
sky.time_of_day = 18.5                         # 傍晚六点半
sky.day_length = 20.0                          # 游戏里的一天 = 现实 20 分钟。0 = 时间不走
sky.set_season(2.5)                            # 深秋。0 初春，1 初夏，2 初秋，3 初冬
sky.season_days = 7.0                          # 一季 = 7 个游戏日。0 = 日期不变
sky.strike_lightning(800.0)                    # 800 米外打一道闪
sky.set_surface(1.0, 0.0)                      # 直接设定地面的湿度和积雪
sky.is_night()
sky.get_season()
sky.get_wind()                                 # 此刻的风，含阵风，米/秒

sky.hour_passed.connect(_on_hour)              # 整点：路灯、商店开关门
sky.weather_changed.connect(_on_weather_changed)
sky.season_changed.connect(_on_season)         # 0 春，1 夏，2 秋，3 冬
```

**声音**：插件不带声音，信号已经留好。`thundered` 按声速延迟发出，直接播放就能和闪光错开：

```gdscript
sky.thundered.connect(func(distance: float) -> void:
	$Thunder.volume_db = -distance / 150.0     # 越远越轻
	$Thunder.play())
```

雨声的音量可以在 `_on_weather()` 里跟着 `w.rain` 走。

**存档**：有 World Save 插件时自动存取。用自己的存档系统时，`sky.save_state()` 交出一份字典，`sky.load_state(字典)` 立刻恢复，包括日期、时刻、天气（正在过渡也算）、地面的干湿和积雪、云飘到了哪里。画质、风格这些设置不在内。

恢复的那一帧要重画整张云图，会比平时长一截。不想有这一下，就提前把云画好（World Save 插件会自动这样做）：

```gdscript
sky.prepare_state(saved)                  # 分十几帧画，眼前的天空不变，暂停着也会画
while sky.is_building():
	await get_tree().process_frame
sky.load_state(saved)
```

**光敏安全**：给玩家留一个调低 `lightning_brightness` 的选项，0 = 没有闪光。

## 主要参数

| 参数 | 说明 |
|---|---|
| Time Of Day / Day Length | 时刻；一天有几分钟 |
| Day Of Year / Latitude | 日期和纬度，决定四季、白天长短和太阳高度。北纬 67 度以上有极昼极夜 |
| Season Days | 一个季节有几个游戏日，日期跟着时间自己走。0 = 不走 |
| North | 转动东南西北，让太阳从想要的方向升起 |
| Moon Phase | 月相。满月整夜可见，新月的夜里只有星光。时间流逝时自己变化 |
| Cloud Shadow | 云挡住太阳时，阳光变暗多少 |
| Surface Speed | 打湿、变干、积雪、化雪的快慢 |
| Temperature Offset | 气温整体加减几度 |
| Precipitation | 雨丝和雪花的数量 |
| Collide / Collide Layers | 雨雪是否被碰撞体挡住，检测哪些层 |
| Prepare Effects | 进入场景后分几帧准备好雨、雪、闪电，第一次下雨不会卡一下。用不到雨雪时可以关掉 |
| Quality | 画质，见下 |
| Style | 写实，或卡通：轮廓干脆的云、更鲜艳的天，配卡通和低多边形的草地河流 |
| Sun Energy / Night Brightness | 白天、夜晚的亮度 |
| Shadow Distance | 太阳阴影画到多远。默认 45 米，越近越清晰、越省 |
| Shadow Map Size | 太阳阴影贴图的大小。自动时低、中画质 2048，高画质 4096。运行时会盖过项目设置里的大小，离开场景时还原 |
| Preview In Editor | 编辑器里让云飘动。关掉更省电 |

## 性能

空地上，比"纯色背景 + 同样的灯光阴影"增加的 GPU 时间。Apple M6，1920×1080，4×MSAA，Forward+，误差约 0.1 ms：

| 画质 | 晴、多云 | 雾 | 夜晚 | 雪 | 雨 | 雷暴 |
|---|---|---|---|---|---|---|
| Low | 0.4 ms | 0.3 ms | 0.4 ms | 0.6 ms | 0.7 ms | 0.8 ms |
| Medium（默认） | 0.4 ms | 0.3 ms | 0.4 ms | 0.7 ms | 0.8 ms | 0.9 ms |
| High | 0.4 ms | 0.3 ms | 0.4 ms | 0.7 ms | 0.8 ms | 0.9 ms |

脚本每帧约 0.02 ms，下雨时物理线程另加约 0.03 ms。Compatibility 渲染器里，整帧时间增加 0.1–0.2 ms。其它设备没有测过，请在演示里按 P 实测。

三档的差别主要在云的清晰度（512 / 768 / 1024）和雨雪数量。云每一轮的总计算量按档位增加，但摊到每帧很小，所以上表看不出来；显卡较弱时差别会更明显。

**为什么体积云只要零点几毫秒**

- 云不是在屏幕上逐像素计算，而是分成 64 小块画进一张天空贴图，约 1.2 秒画完一轮，屏幕上只查表。云的飘动靠平移贴图，所以每一帧都是连续的
- 大气散射算成几张小表，太阳移动了才更新
- 雨和雪各只有一次绘制调用，每一滴的位置由着色器直接算出，没有粒子模拟
- 同一时刻只有一盏带阴影的灯：白天是太阳，夜里是月亮，打闪时借给闪电用
- 屋檐挡雨用一张跟着镜头走的小高度图，每个物理帧只发少量射线

## 已知限制

- 云画在天空上，不能飞进云里，也不会在地面投下一块块云影：太阳被云挡住时，整个场景一起变暗
- 雨雪只知道镜头周围约 14 米内的屋顶，再远的室内看出去也在下雨。没有碰撞体的屋顶挡不住雨
- 一个场景只放一个 SkyWeather3D
- 已经有 Material Overlay 的物体不会被打湿和积雪
- 预先烘焙的光照（LightmapGI）和只更新一次的反射探针不会跟着昼夜变化
- 雨丝和雪花没有写入运动矢量，TAA 和 FSR2 下可能有拖影，未实测
- 雾用的是引擎的普通雾，不是体积雾。Mobile 和 Compatibility 里雾的颜色全画面统一，Forward+ 里随方向变化
- `DrawableTexture2D` 在引擎文档中仍标为实验性接口，升级 Godot 大版本后请先跑一遍演示

## 思路参考

- Sébastien Hillaire，[A Scalable and Production Ready Sky and Atmosphere Rendering Technique](https://diglib.eg.org/handle/10.1111/cgf14050)：大气查找表
- Guerrilla Games，[The Real-Time Volumetric Cloudscapes of Horizon Zero Dawn](https://www.guerrilla-games.com/read/the-real-time-volumetric-cloudscapes-of-horizon-zero-dawn)：云的造型和光照
- [clayjohn/godot-volumetric-cloud-demo-v2](https://github.com/clayjohn/godot-volumetric-cloud-demo-v2)：在 Godot 里分帧绘制云

代码和着色器均为本项目重新实现，贴图为程序化生成，没有使用第三方素材。
