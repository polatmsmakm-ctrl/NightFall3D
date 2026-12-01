extends CanvasLayer
## The PC's performance overlay (F3, or «Performance overlay» in the settings): FPS with its
## average and 1% low over the last 10 s, the last 240 frame times as a graph, the CPU and GPU time
## of the frame (the root viewport's own measurements), draw calls, primitives, video and texture
## memory, the render scale, dynamic resolution and the preset. It keeps counting while hidden, so
## the numbers are there the moment it opens (scripts/bench.gd reads them too).

const KEEP := 10.0       # seconds of frame times kept for the average and the 1% low
const GRAPH := 240       # frames in the graph
const PRESET_NAME := {3: "Low", 0: "Medium", 1: "High", 2: "Ultra", 4: "Epic"}

var shown := false
var times := PackedFloat32Array()   # frame times (s), oldest first, the last KEEP seconds
var gpu := PackedFloat32Array()      # GPU ms of the same frames
var cpu := PackedFloat32Array()      # CPU (render thread) ms
var _sum := 0.0
var _f3 := false
var _box: Control
var _label: Label
var _graph: Control
var _txt_t := 0.0

func _ready() -> void:
	layer = 21
	process_mode = Node.PROCESS_MODE_ALWAYS
	RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)
	_box = PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.03, 0.03, 0.04, 0.78)
	sb.border_color = Color(0.55, 0.1, 0.08, 0.9)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.content_margin_left = 10; sb.content_margin_right = 10; sb.content_margin_top = 8; sb.content_margin_bottom = 8
	_box.add_theme_stylebox_override("panel", sb)
	_box.position = Vector2(12, 40)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_box.add_child(v)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 14)
	_label.add_theme_color_override("font_color", Color(0.92, 0.92, 0.95))
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(_label)
	_graph = Control.new()
	_graph.custom_minimum_size = Vector2(360, 90)
	_graph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_graph.draw.connect(_draw_graph)
	v.add_child(_graph)
	_box.visible = shown

func set_shown(on: bool) -> void:
	shown = on
	if _box: _box.visible = on

func _process(dt: float) -> void:
	if dt <= 0.0: return
	var rid := get_tree().root.get_viewport_rid()
	times.append(dt)
	gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
	cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(rid))
	_sum += dt
	while times.size() > GRAPH and _sum - times[0] > KEEP:
		_sum -= times[0]
		times.remove_at(0); gpu.remove_at(0); cpu.remove_at(0)
	# F3 (read here, not in _input: the round's own input handling may have taken the event)
	var f3 := Input.is_physical_key_pressed(KEY_F3)
	if f3 and not _f3:
		set_shown(not shown)
		Gfx.perf_pc = shown
		Gfx.save_settings()
	_f3 = f3
	if not shown: return
	_txt_t -= dt
	if _txt_t <= 0.0: # the text four times a second: readable, and cheap
		_txt_t = 0.25
		_label.text = text()
	_graph.queue_redraw()

## avg FPS, 1% low FPS, min FPS, avg GPU ms, avg CPU ms over `from` .. the end of the buffers.
static func summary(t: PackedFloat32Array, g: PackedFloat32Array, c: PackedFloat32Array) -> Dictionary:
	if t.is_empty(): return {"avg": 0.0, "low1": 0.0, "min": 0.0, "gpu": 0.0, "cpu": 0.0, "frames": 0}
	var s := 0.0
	for x in t: s += x
	var sorted := t.duplicate()
	sorted.sort()
	var n := maxi(1, int(ceil(sorted.size() * 0.01)))
	var worst := 0.0
	for k in n: worst += sorted[sorted.size() - 1 - k]
	worst /= float(n)
	var gs := 0.0
	for x in g: gs += x
	var cs := 0.0
	for x in c: cs += x
	return {"avg": float(t.size()) / s, "low1": 1.0 / maxf(worst, 1e-6), "min": 1.0 / maxf(sorted[sorted.size() - 1], 1e-6),
		"gpu": gs / maxf(1.0, float(g.size())), "cpu": cs / maxf(1.0, float(c.size())), "frames": t.size()}

func text() -> String:
	var s := summary(times, gpu, cpu)
	var last: float = times[times.size() - 1] if not times.is_empty() else 0.0
	var vs := get_tree().root.get_visible_rect().size
	var sc := Gfx.render_scale()
	var mb := func(info: int) -> int: return roundi(RenderingServer.get_rendering_info(info) / 1048576.0)
	return "%d FPS   %.2f ms\navg %d   1%% low %d   (last %d s)\nCPU %.2f ms   GPU %.2f ms   process %.2f ms\ndraw calls %d   primitives %dk   objects %d\nvideo %d MB   textures %d MB   buffers %d MB\nrender %d%%  (%dx%d)   dynamic res %s\npreset %s   %s" % [
		roundi(1.0 / maxf(last, 1e-6)), last * 1000.0, roundi(s.avg), roundi(s.low1), roundi(_sum),
		s.cpu, s.gpu, Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME) / 1000,
		RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME),
		mb.call(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED), mb.call(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED),
		mb.call(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED),
		roundi(sc * 100.0), roundi(vs.x * sc), roundi(vs.y * sc),
		("on (%d%%)" % roundi(Gfx.dyn_scale * 100.0)) if Gfx.dynres else "off",
		preset_name(), RenderingServer.get_video_adapter_name()]

static func preset_name() -> String:
	return str(PRESET_NAME.get(Gfx.preset, "Custom"))

func _draw_graph() -> void:
	var w := _graph.size.x
	var h := _graph.size.y
	_graph.draw_rect(Rect2(0, 0, w, h), Color(0, 0, 0, 0.35))
	var top := 1000.0 / 30.0 # the graph runs 0 .. 33 ms
	for ms in [1000.0 / 144.0, 1000.0 / 60.0]: # the 144 and 60 FPS lines
		var y: float = h - h * ms / top
		_graph.draw_line(Vector2(0, y), Vector2(w, y), Color(1, 1, 1, 0.18), 1.0)
		_graph.draw_string(ThemeDB.fallback_font, Vector2(w - 54, y - 2), "%d fps" % roundi(1000.0 / ms), HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.45))
	var n := mini(times.size(), GRAPH)
	if n < 2: return
	var pts := PackedVector2Array()
	var gp := PackedVector2Array()
	for k in n:
		var i := times.size() - n + k
		var x := w * float(k) / float(GRAPH - 1)
		pts.append(Vector2(x, h - h * clampf(times[i] * 1000.0 / top, 0.0, 1.0)))
		gp.append(Vector2(x, h - h * clampf(gpu[i] / top, 0.0, 1.0)))
	_graph.draw_polyline(gp, Color(0.35, 0.7, 1.0, 0.7), 1.0, true)
	_graph.draw_polyline(pts, Color(0.4, 1.0, 0.45), 1.5, true)
	_graph.draw_string(ThemeDB.fallback_font, Vector2(4, 11), "frame", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.4, 1.0, 0.45))
	_graph.draw_string(ThemeDB.fallback_font, Vector2(44, 11), "GPU", HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.35, 0.7, 1.0))
