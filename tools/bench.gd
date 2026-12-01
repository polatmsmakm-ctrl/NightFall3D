extends Node
## The PC's benchmark and overlay (NF_PC=1): two maps at NF_BENCH_SECS (1 s by default here) through
## the real main scene, the CSV and the summary written, the overlay's numbers.
## NF_BENCH_MAPS="forest village" picks the maps.

class Checker extends Node:
	var bench: Node
	var fails := 0
	var t := 0.0
	func ok(c: bool, what: String) -> void:
		print(("ok   " if c else "FAIL ") + what)
		if not c: fails += 1
	func _ready() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		ok(Gfx.pc, "running as the PC")
		ok(Gfx._perf_pc != null, "the PC has the performance overlay")
		var maps := OS.get_environment("NF_BENCH_MAPS").split(" ", false)
		if maps.is_empty(): maps = PackedStringArray(["forest", "village"])
		var secs := float(OS.get_environment("NF_BENCH_SECS")) if OS.get_environment("NF_BENCH_SECS") != "" else 1.0
		bench = Gfx.BENCH.begin(get_tree(), Array(maps), secs, false)
	func _process(dt: float) -> void:
		t += dt
		if t > 900.0:
			ok(false, "the benchmark finished within 15 minutes")
			_end()
		if bench == null or not is_instance_valid(bench) or not bool(bench.done): return
		var rows: Array = bench.rows
		ok(rows.size() == bench.maps.size(), "a row a map (%d)" % rows.size())
		for r in rows:
			ok(bool(r.ok) and float(r.avg) > 0.0 and int(r.frames) > 5, "%s measured (%s)" % [r.map, ("%d FPS, %d frames" % [roundi(r.avg), r.frames]) if r.ok else str(r.why)])
		var txt := FileAccess.get_file_as_string(Gfx.BENCH.TXT)
		ok(txt.find("forest") >= 0 and txt.find("1% low") >= 0, "bench.txt written")
		var csv := FileAccess.get_file_as_string(Gfx.BENCH.CSV).split("\n", false)
		ok(csv.size() > 10 and csv[0].begins_with("map,frame"), "bench.csv written (%d lines)" % csv.size())
		var ov: CanvasLayer = Gfx._perf_pc
		ok(ov.times.size() > 30, "the overlay keeps frame times (%d)" % ov.times.size())
		ov.set_shown(true)
		var s: String = ov.text()
		ok(s.find("1% low") >= 0 and s.find("draw calls") >= 0 and s.find("preset") >= 0, "the overlay's text:\n" + s)
		var sum: Dictionary = Gfx.PERF_PC.summary(PackedFloat32Array([0.01, 0.01, 0.01, 0.05]), PackedFloat32Array([1, 1, 1, 1]), PackedFloat32Array([2, 2, 2, 2]))
		ok(absf(float(sum.avg) - 50.0) < 0.1 and absf(float(sum.low1) - 20.0) < 0.1, "avg %.1f and 1%% low %.1f from known frames" % [sum.avg, sum.low1])
		ov.set_shown(Gfx.perf_pc)
		_end()
	func _end() -> void:
		print("BENCH %s" % ("PASS" if fails == 0 else "FAIL %d" % fails))
		get_tree().quit(1 if fails else 0)

func _ready() -> void:
	var c := Checker.new()
	get_tree().root.add_child.call_deferred(c)
	get_tree().change_scene_to_file.call_deferred("res://scenes/main.tscn")
