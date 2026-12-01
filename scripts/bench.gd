extends Node
## The PC benchmark («Benchmark (PC)» in the settings, `--bench` on the command line or NF_BENCH=1):
## every map in turn as a trial round (no computer killer, a fixed layout seed), a camera flown along
## the same arc over each one for SECS seconds at head height, every frame's time, GPU time and CPU
## time recorded. It writes user://bench.csv (one line a frame) and user://bench.txt (a line a map:
## average / 1% low / minimum FPS, GPU ms, the preset, the resolution and the graphics card) and
## shows the table at the end. It changes no setting: it measures the game as the player set it.
## A map that does not come up within LOAD_MAX is skipped and marked so. Esc stops it early.
## It lives under the root, so it carries on across the scene reload between maps.

const PERF := preload("res://scripts/perf_pc.gd")
const MAPS := ["forest", "village", "fareej", "garage", "beach", "rubkhali", "kuwait", "city", "moon"]
const LOAD_MAX := 150.0   # seconds a map may take to build
const SETTLE := 3.0       # seconds after it is up (shaders compiling, the governor quiet) before counting
const CSV := "user://bench.csv"
const TXT := "user://bench.txt"

var maps: Array = MAPS.duplicate()
var secs := 20.0
var quit_after := false   # the test: quit when done
var done := false
var rows := []            # one Dictionary a map
var _i := -1
var _phase := "wait"      # wait (for a fresh main scene), load, settle, run, done
var _t := 0.0
var _main: Node = null
var _old_main := 0        # the main scene the last map ran in (a new one after the reload)
var _times := PackedFloat32Array()
var _gpu := PackedFloat32Array()
var _cpu := PackedFloat32Array()
var _a0 := 0.0
var _cam_y := NAN
var _csv: FileAccess
var _panel: CanvasLayer
var _status: Label

## Start it (once): it waits for the main scene and leaves any round that is going on.
static func begin(tree: SceneTree, only: Array = [], seconds := 0.0, quit := false) -> Node:
	for c in tree.root.get_children():
		if c.name == "NFBench": return c
	var b: Node = load("res://scripts/bench.gd").new()
	b.name = "NFBench"
	if not only.is_empty(): b.maps = only
	var env := OS.get_environment("NF_BENCH_SECS")
	b.secs = seconds if seconds > 0.0 else (float(env) if env != "" else 20.0)
	b.quit_after = quit
	tree.root.add_child.call_deferred(b)
	return b

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	process_priority = 10000 # after main has placed its own camera: this frame's view is ours
	_csv = FileAccess.open(CSV, FileAccess.WRITE)
	if _csv: _csv.store_line("map,frame,t_s,frame_ms,gpu_ms,cpu_ms")
	_status = Label.new()
	_status.add_theme_font_size_override("font_size", 16)
	_status.add_theme_color_override("font_color", Color(1, 0.85, 0.6))
	_status.add_theme_color_override("font_outline_color", Color.BLACK)
	_status.add_theme_constant_override("outline_size", 4)
	_status.position = Vector2(16, 690)
	var l := CanvasLayer.new()
	l.layer = 30
	add_child(l)
	l.add_child(_status)
	RenderingServer.viewport_set_measure_render_time(get_tree().root.get_viewport_rid(), true)
	if Gfx.menu_open: Gfx.toggle_settings()
	_next()

func _next() -> void:
	_i += 1
	if _i >= maps.size():
		_finish()
		return
	_phase = "wait"
	_t = 0.0

func _scene_main() -> Node:
	var s := get_tree().current_scene
	if s and s.has_method("_start") and s.get("started") != null: return s
	return null

func _process(dt: float) -> void:
	if done: return
	if Input.is_physical_key_pressed(KEY_ESCAPE) and _phase in ["load", "settle", "run"]:
		_note("stopped (Esc)")
		_finish()
		return
	_t += dt
	var map: String = str(maps[_i]) if _i < maps.size() else ""
	match _phase:
		"wait":
			var m := _scene_main()
			_status.text = "Benchmark: %s  (%d / %d)  starting…" % [map, _i + 1, maps.size()]
			if m == null or m.get_instance_id() == _old_main or not m.is_node_ready(): return
			if bool(m.get("started")) or bool(m.get("_starting")): # a round from before the benchmark
				if _t > 0.5:
					_old_main = m.get_instance_id()
					m.call("_to_menu")
					_t = 0.0
				return
			if _t < 0.5: return # the menu's own first frames
			_main = m
			_old_main = m.get_instance_id()
			seed(4343 + _i * 97) # the trial's layout comes from randi(): the same layout every run
			_main.call("_start", {"map": map, "me": "Bench", "offline": true, "theme": "normal", "gun": false, "sniper": false,
				"players": [{"name": "Bench", "role": "survivor", "char": "survivor1", "slot": 0},
					{"name": "Dummy", "role": "survivor", "char": "survivor2", "slot": 1, "dummy": true},
					{"name": "The Killer", "role": "killer", "char": "killer", "slot": 2}]})
			_phase = "load"
			_t = 0.0
			print("bench: %s building" % map)
		"load":
			_status.text = "Benchmark: %s  (%d / %d)  building the map… %d s" % [map, _i + 1, maps.size(), int(_t)]
			if not is_instance_valid(_main):
				_note("did not load (the scene went away)"); _next(); return
			var w = _main.get("world")
			if bool(_main.get("started")) and w != null and is_instance_valid(w) and bool(w.get("ready_done")):
				print("bench: %s up in %.1f s" % [map, _t])
				_phase = "settle"
				_t = 0.0
			elif _t > LOAD_MAX:
				_note("did not load in %d s" % int(LOAD_MAX))
				_leave()
		"settle":
			_fly(0.0)
			_status.text = "Benchmark: %s  (%d / %d)  settling…" % [map, _i + 1, maps.size()]
			if _t >= SETTLE:
				_phase = "run"
				_t = 0.0
				_times = PackedFloat32Array(); _gpu = PackedFloat32Array(); _cpu = PackedFloat32Array()
		"run":
			if not is_instance_valid(_main) or _main.get("world") == null:
				_note("the round ended early"); _leave(); return
			_fly(_t / secs)
			var rid := get_tree().root.get_viewport_rid()
			var g := RenderingServer.viewport_get_measured_render_time_gpu(rid)
			var c := RenderingServer.viewport_get_measured_render_time_cpu(rid)
			_times.append(dt); _gpu.append(g); _cpu.append(c)
			if _csv: _csv.store_line("%s,%d,%.4f,%.3f,%.3f,%.3f" % [map, _times.size(), _t, dt * 1000.0, g, c])
			_status.text = "Benchmark: %s  (%d / %d)  %d / %d s   %d FPS" % [map, _i + 1, maps.size(), int(_t), int(secs), roundi(1.0 / maxf(dt, 1e-6))]
			if _t >= secs:
				var s: Dictionary = PERF.summary(_times, _gpu, _cpu)
				var vs := Vector2(DisplayServer.window_get_size()) # the real pixels the 3D is drawn at (the 2D is 1280x720 stretched)
				var sc := Gfx.render_scale()
				rows.append({"map": map, "ok": true, "avg": s.avg, "low1": s.low1, "min": s.min, "gpu": s.gpu, "cpu": s.cpu,
					"frames": s.frames, "res": "%dx%d" % [roundi(vs.x * sc), roundi(vs.y * sc)]})
				_leave()

## The camera, along this map's arc: t 0 .. 1. Head height over the ground, a quarter of the way in
## from the edge, looking along the way it goes and a little down; the same on every run.
func _fly(t: float) -> void:
	var cam: Camera3D = _main.get("main_cam") if is_instance_valid(_main) else null
	var w = _main.get("world") if is_instance_valid(_main) else null
	if cam == null or w == null: return
	if t <= 0.0 and is_nan(_cam_y):
		var r := RandomNumberGenerator.new()
		r.seed = hash(str(maps[_i])) ^ 4343
		_a0 = r.randf() * TAU
	var rad := NightWorld.HALF * 0.38
	var a := _a0 + t * TAU * 0.6
	var p := Vector3(cos(a) * rad, 0.0, sin(a) * rad)
	var gy: float = w.call("height", p.x, p.z)
	_cam_y = gy + 2.6 if is_nan(_cam_y) else lerpf(_cam_y, gy + 2.6, 0.08)
	p.y = _cam_y
	var ahead := Vector3(cos(a + 0.12) * rad, _cam_y - 1.2, sin(a + 0.12) * rad)
	cam.current = true
	cam.global_position = p
	cam.look_at(ahead, Vector3.UP)

func _leave() -> void:
	_cam_y = NAN
	if is_instance_valid(_main): _main.call("_to_menu")
	_main = null
	_next()

func _note(why: String) -> void:
	var map: String = str(maps[_i]) if _i >= 0 and _i < maps.size() else "?"
	print("bench: %s %s" % [map, why])
	rows.append({"map": map, "ok": false, "why": why})

func table() -> String:
	var lines := ["NightFall PC benchmark — %s" % Time.get_datetime_string_from_system(false, true),
		"GPU %s   preset %s   %d s a map   extreme fog %s" % [RenderingServer.get_video_adapter_name(), PERF.preset_name(), int(secs), "on" if Gfx.xfog else "off"],
		"", "%-10s %8s %8s %8s %8s %8s  %s" % ["map", "avg fps", "1% low", "min", "GPU ms", "CPU ms", "resolution"]]
	var sum := 0.0
	var n := 0
	for r in rows:
		if bool(r.ok):
			lines.append("%-10s %8d %8d %8d %8.2f %8.2f  %s" % [r.map, roundi(r.avg), roundi(r.low1), roundi(r.min), r.gpu, r.cpu, r.res])
			sum += float(r.avg); n += 1
		else:
			lines.append("%-10s  skipped: %s" % [r.map, r.why])
	if n > 0: lines.append("\naverage of %d maps: %d FPS" % [n, roundi(sum / n)])
	lines.append("files: %s\n       %s" % [ProjectSettings.globalize_path(TXT), ProjectSettings.globalize_path(CSV)])
	return "\n".join(lines)

func _finish() -> void:
	if done: return
	done = true
	_phase = "done"
	_status.text = ""
	if _csv: _csv.close(); _csv = null
	var txt := table()
	var f := FileAccess.open(TXT, FileAccess.WRITE)
	if f: f.store_string(txt + "\n"); f.close()
	print(txt)
	if quit_after:
		get_tree().quit()
		return
	_show(txt)

func _show(txt: String) -> void:
	_panel = CanvasLayer.new()
	_panel.layer = 40
	add_child(_panel)
	var bg := ColorRect.new()
	bg.color = Color(0, 0, 0, 0.82)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(bg)
	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	_panel.add_child(box)
	var l := Label.new()
	l.text = txt
	l.add_theme_font_size_override("font_size", 18)
	var mono := SystemFont.new()
	mono.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "DejaVu Sans Mono", "monospace"])
	l.add_theme_font_override("font", mono)
	l.add_theme_color_override("font_color", Color(0.95, 0.95, 0.95))
	box.add_child(l)
	var close := Button.new()
	close.text = "Close"
	close.custom_minimum_size = Vector2(200, 48)
	close.pressed.connect(queue_free)
	box.add_child(close)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
