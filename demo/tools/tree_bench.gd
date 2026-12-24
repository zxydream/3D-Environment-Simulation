extends SceneTree
# godot --path <repo> -s bench.gd -- <输出目录>
var out := ""
var log_lines := []
func _initialize(): run()
func say(t): print(t); log_lines.append(str(t))
func shot(n):
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out + "/" + n + ".png")
func measure(label, sec := 1.5):
	for i in 40: await process_frame
	var vp := root.get_viewport_rid(); var n := 0; var g := 0.0; var c := 0.0; var worst := 0.0
	var t := Time.get_ticks_usec(); var last := t
	while Time.get_ticks_usec() - t < sec * 1e6:
		await process_frame
		g += RenderingServer.viewport_get_measured_render_time_gpu(vp); c += RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(); n += 1
		var now := Time.get_ticks_usec(); worst = maxf(worst, (now - last) / 1000.0); last = now
	say("%s | gpu %.2f | cpu %.2f | frame %.2f | worst %.1f | draws %d | tris %dk" % [label, g / n, c / n, (Time.get_ticks_usec() - t) / 1000.0 / n, worst,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME), RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1000])
	return g / n
func run():
	out = OS.get_cmdline_user_args()[0]
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.size = Vector2i(1920, 1080)
	var t0 := Time.get_ticks_msec()
	var s = load("res://demo/weather.tscn").instantiate(); root.add_child(s); current_scene = s
	if s.forest._building or s.forest._kinds.is_empty(): await s.forest.rebuilt
	say("%s, trees ready %d ms %s" % [RenderingServer.get_video_adapter_name(), Time.get_ticks_msec() - t0, s.forest.get_statistics()])
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	root.content_scale_factor = 1.0; s.get_node("HUD").visible = false; s.field.adaptive = false; s.sky.day_length = 0; s.sky.auto_change = 0; s.sky.time_of_day = 16.0
	root.scaling_3d_scale = 1080.0 / root.size.y      # 屏幕放不下 1080p 窗口时，用渲染倍率补足
	s.camera.set_script(null)
	var place := func(fx, fz, tx, tz, h, th):
		s.camera.look_at_from_position(Vector3(fx, s.landscape.height_at(fx, fz) + h, fz), Vector3(tx, s.landscape.height_at(tx, tz) + th, tz))
	say("viewport %s 3D scale %.2f, method %s" % [root.size, root.scaling_3d_scale, RenderingServer.get_current_rendering_method()])
	var views := {meadow = [-2, 14, 4, -40, 2.5, 3], woods = [70, 50, 95, 80, 1.8, 3], high = [0, 60, 40, -120, 28, 0]}
	for q in 3:
		s.set_quality(q); await s.forest.rebuilt; await create_timer(0.5).timeout
		s.sky.jump_to(0)
		for v in views:
			place.callv(views[v])
			s.forest.visible = false; await measure("q%d %s no-trees" % [q, v], 1.0)
			s.forest.visible = true; await measure("q%d %s trees" % [q, v], 1.0)
			if q == 1:
				s.forest.shadows = false; await measure("q1 %s trees no-shadow" % v, 1.0); s.forest.shadows = true
			await shot("q%d_%s" % [q, v])
	s.set_quality(1); await s.forest.rebuilt
	place.callv(views.meadow)
	s.sky.jump_to(3); await measure("q1 storm"); await shot("rain")
	s.sky.jump_to(5); await measure("q1 snow"); await shot("snow")
	s.sky.jump_to(0); s.forest.autumn = 0.9; await shot("autumn")
	s.forest.leaf_amount = 0.0; await create_timer(1.0).timeout; await shot("bare"); place.callv(views.woods); await shot("bare_woods")
	s.forest.leaf_amount = 1.0; s.forest.autumn = 0.0; s.set_style(1); await create_timer(1.5).timeout; await shot("toon_woods"); place.callv(views.meadow); await shot("toon"); await measure("q1 toon")
	s.forest.style = 2; await create_timer(1.5).timeout; await measure("q1 lowpoly"); await shot("lowpoly"); s.set_style(0); await create_timer(1.5).timeout
	# 走动时有没有卡顿
	var worst := 0.0; var t := Time.get_ticks_usec(); var last := t; var many := 0; var fr := 0
	while Time.get_ticks_usec() - t < 6e6:
		var x := -80.0 + (Time.get_ticks_usec() - t) / 6e6 * 160.0
		place.call(x, 50.0, x + 10.0, 45.0, 3.0, 3.0)
		await process_frame
		var now := Time.get_ticks_usec(); var ms := (now - last) / 1000.0; last = now; worst = maxf(worst, ms); many += int(ms > 16.6); fr += 1
	say("walk 27 m/s: worst %.1f ms, >16.6ms %d of %d frames" % [worst, many, fr])
	var f := FileAccess.open(out + "/log.txt", FileAccess.WRITE); f.store_string("\n".join(log_lines)); f.close()
	quit()
