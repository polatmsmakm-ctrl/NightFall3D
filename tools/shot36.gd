extends Node
## The launch, photographed (over tools/fly_mock.gd): the startup panel at T-9, the hold, the
## ignition from my seat, the navigation screen in flight with danger ahead, a strike.
var tree: SceneTree
var dir := ""
var ui: Control
var m

func shot(name: String) -> void:
	ui.queue_redraw()
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/36_%s.png" % [dir, name])
	print("shot ", name)

func _ready() -> void:
	tree = get_tree()
	dir = OS.get_environment("NF_SHOTS")
	if dir == "": dir = "user://shots"
	DirAccess.make_dir_recursive_absolute(dir)
	m = load("res://tools/fly_mock.gd").new()
	add_child(m)
	m.setup(4242)
	var cl := CanvasLayer.new()
	add_child(cl)
	ui = Control.new()
	ui.set_anchors_preset(Control.PRESET_FULL_RECT)
	ui.draw.connect(_draw)
	cl.add_child(ui)
	var f: NFFlight = m.flight
	if OS.get_environment("NF_CREW") != "0": m.crew()
	m.rules.powered = true
	m.rules.fl.st = 1
	m.rules.fl.t = 9.0
	m.rules.fl.who = m.rules.fl.who if (m.rules.fl.who as Array).size() > 0 else ["P", "B"]
	m.rules.fl.pil = "P"; m.rules.fl.bst = "B"
	m.rules.fl.sys = 3
	m.over_hold = true
	for i in 30: await tree.process_frame
	await shot("startup")
	m.rules.fl.t = 0.0
	for i in 6: await tree.process_frame
	await shot("hold")
	m.rules.fl.sys = 15
	m.rules.fl.st = 2
	m.rules.fl.c = 1.5
	f.clk = 1.5
	for i in 6: await tree.process_frame
	await shot("ignition")
	m.rules.fl.c = 6.0
	f.clk = 6.0
	for i in 6: await tree.process_frame
	await shot("liftoff")
	m.over_hold = false
	m.fly(12.0)
	m.rules.fl.who = ["P", "B", "C", "D", "E", "F", "G", "H"] if m.remotes.size() > 0 else ["P", "B"]
	f.clk = 12.0
	f.throttle = 1.0
	f.r_vel = Vector3(0, 0, 220.0)
	f.r_loc = Vector3(0, 0, 5200.0)
	for i in 60: await tree.physics_frame
	# put a meteor dead ahead so the computer sees danger
	var tgt := -1
	for i in f.met.size():
		var e: Array = f.met[i]
		if int(e[4]) == 0 and float(e[0]) > f.r_loc.z + 700.0 and float(e[0]) < f.r_loc.z + 1300.0: tgt = i; break
	if tgt >= 0:
		var mp: Array = f.meteor_at(tgt, f.clk)
		f.r_loc.x = mp[0].x + 3.0; f.r_loc.y = mp[0].y
	for i in 8: await tree.physics_frame
	await shot("nav_danger")
	f.inside = false
	for i in 4: await tree.physics_frame
	await shot("nav_outside")
	f.inside = true
	f.on_event({"k": "mhit", "m": tgt if tgt >= 0 else 5, "n": "P"})
	for i in 3: await tree.process_frame
	await shot("strike")
	tree.quit()

func _draw() -> void:
	var vs := ui.get_viewport_rect().size
	m.flight.draw_hud(ui, vs)
	for b in m.flight.buttons(vs): # the switches, drawn simply (main draws them in the game)
		var on: bool = b[4]
		ui.draw_circle(b[0], b[1], Color(0.05, 0.06, 0.08, 0.85))
		ui.draw_arc(b[0], b[1], 0, TAU, 48, Color(1.0, 0.25, 0.2) if on else Color(0.4, 0.9, 0.5), 4.0, true)
		NFIcons.draw(ui, str(b[5]), b[0], b[1] * 0.8, Color(1, 1, 1, 1.0 if on else 0.5))
		ui.draw_string(Net.font, b[0] + Vector2(-80, b[1] + 18), str(b[2]), HORIZONTAL_ALIGNMENT_CENTER, 160, 14, Color(1, 1, 1))
