extends Node
## The PC version (run with NF_PC=1): keyboard / controller actions reach the same buttons a finger
## would press, holds end when the key is let go, signals by number, the map, sprint held on Shift,
## the car's camera on Circle, the button hints, and the Epic graphics settings.
## `NF_PC=1 godot --headless --path . res://tools/pc.tscn`
var tree: SceneTree
var bad := 0

func frames(n: int) -> void:
	for i in n: await tree.physics_frame

func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok: bad += 1

func key(k: Key, down: bool) -> InputEventKey:
	var e := InputEventKey.new()
	e.physical_keycode = k
	e.keycode = k
	e.pressed = down
	return e

func pad(b: JoyButton, down: bool) -> InputEventJoypadButton:
	var e := InputEventJoypadButton.new()
	e.button_index = b
	e.pressed = down
	return e

func feed(m, e: InputEvent) -> void:
	var a := Pad.action_of(e)
	if not a.is_empty(): m._pc_action(a[0], a[1])

func _ready() -> void:
	tree = get_tree()
	check(Pad.pc and Gfx.pc, "NF_PC=1: the PC version")
	check(Gfx.preset == 4 and Gfx.shadows == 3 and Gfx.effects == 3 and Gfx.pc_aa == 4, "first launch on the PC: Epic, 8K shadows, Epic effects, FSR 2")
	check(Gfx.strong and Gfx.maxed(), "the PC counts as a strong device (full-detail models for everyone)")
	check(Gfx.view_dist() >= 400.0 or not Gfx.engine_hd(), "view distance 400 m on Epic (%.0f, renderer %s)" % [Gfx.view_dist(), RenderingServer.get_current_rendering_method()])
	# the actions
	check(Pad.action_of(key(KEY_E, true)) == ["use", true], "E is use")
	check(Pad.action_of(key(KEY_SPACE, true)) == ["jump", true], "Space is jump")
	check(Pad.action_of(pad(JOY_BUTTON_X, true)) == ["use", true], "Square is use")
	check(Pad.action_of(pad(JOY_BUTTON_A, true)) == ["jump", true], "Cross is jump")
	check(Pad.device == "pad" and Pad.glyph("use") == "□", "the hints follow the controller")
	Pad.action_of(key(KEY_E, false))
	check(Pad.device == "keys" and Pad.glyph("use") == "E", "and back to the keyboard")
	var tr := InputEventJoypadMotion.new()
	tr.axis = JOY_AXIS_TRIGGER_RIGHT; tr.axis_value = 0.9
	check(Pad.action_of(tr) == ["attack", true], "R2 past half way is attack")
	tr.axis_value = 0.1
	check(Pad.action_of(tr) == ["attack", false], "and let go")
	# a round
	var m = load("res://scenes/main.tscn").instantiate()
	tree.root.add_child.call_deferred(m)
	for i in 10: await tree.process_frame
	m._start({"map": "forest", "me": "P", "offline": true, "players": [
		{"name": "P", "role": "survivor", "char": "survivor2", "slot": 0},
		{"name": "D", "role": "survivor", "char": "survivor1", "slot": 1, "dummy": true},
		{"name": "K", "role": "killer", "char": "killer", "slot": 2}]})
	for i in 900:
		await tree.process_frame
		if m.world != null and m.world.ready_done and not m._starting: break
	await frames(30)
	check(Pad.round_live, "the round is live (the mouse is caught on a real PC)")
	# Extreme Fog Mode: on by default on the PC, never on the Moon, off puts the map's own air back
	var w = m.world
	check(Gfx.xfog and w.xfog_on and w.xfog_vol != null and w.xfog_vol.visible, "Extreme Fog is on over the forest")
	check(w.env.volumetric_fog_enabled and absf(w.env.volumetric_fog_density - 0.042) < 0.001 and w.env.fog_sky_affect > 0.8, "thick volumetric fog (%.3f), the sky behind it" % w.env.volumetric_fog_density)
	check(not Gfx.xfog_active("moon") and Gfx.xfog_active("kuwait") and Gfx.xfog_active("rubkhali"), "every map but the Moon")
	Gfx.xfog_density = 2.0
	Gfx.look_changed.emit()
	check(absf(w.env.volumetric_fog_density - 0.084) < 0.001, "the density slider works live")
	Gfx.xfog_density = 1.0
	var before_vol: float = w._xf_saved.vol
	Gfx._on_select(0, "xfog")
	check(not w.xfog_on and not w.xfog_vol.visible and absf(w.env.volumetric_fog_density - before_vol) < 0.0001, "off: the map's own fog comes back (%.3f)" % w.env.volumetric_fog_density)
	Gfx._on_select(1, "xfog")
	check(w.xfog_on, "and on again")
	# sprint held on Shift
	feed(m, key(KEY_SHIFT, true))
	check(m.sprint, "Shift held: running")
	feed(m, key(KEY_SHIFT, false))
	check(not m.sprint, "let go: walking")
	feed(m, pad(JOY_BUTTON_B, true))
	check(m.crouch, "Circle: crouch")
	feed(m, key(KEY_C, true))
	check(not m.crouch, "C: up again")
	feed(m, key(KEY_F, true))
	check(m.light_on, "F: torch on")
	feed(m, key(KEY_F, true))
	check(not m.light_on, "F again: off")
	feed(m, key(KEY_TAB, true))
	check(m.big_map, "Tab: the big map")
	feed(m, key(KEY_TAB, true))
	check(not m.big_map, "and closed")
	# signals: Q then 2
	feed(m, key(KEY_Q, true))
	check(m.sig_open, "Q opens the signals")
	feed(m, key(KEY_2, true))
	check(not m.sig_open, "2 sends the second one")
	feed(m, pad(JOY_BUTTON_DPAD_UP, true))
	check(m.sig_open, "D-pad up opens them")
	feed(m, pad(JOY_BUTTON_DPAD_LEFT, true))
	check(not m.sig_open, "D-pad left sends the first")
	# a generator: walk to it, hold E, let go
	var c = null
	for gp in m.world.gen_points: # the first generator with nothing else (a pallet, a locker) in reach
		for off in [Vector3(1.3, 0.5, 0), Vector3(-1.3, 0.5, 0), Vector3(0, 0.5, 1.3), Vector3(0, 0.5, -1.3)]:
			m.body.position = gp + off
			await frames(12)
			c = m.ctx.get("interact")
			if c != null and str(c.kind) == "rep": break
		if c != null and str(c.kind) == "rep": break
	check(c != null and str(c.kind) == "rep", "beside a generator the use button is repair (%s)" % [c])
	feed(m, key(KEY_E, true))
	await frames(5)
	check(not m.hold.is_empty() and m.hold.kind == "rep", "E held: repairing")
	feed(m, key(KEY_E, false))
	await frames(2)
	check(m.hold.is_empty(), "E let go: the repair stops")
	feed(m, pad(JOY_BUTTON_X, true))
	await frames(3)
	check(not m.hold.is_empty(), "Square held: repairing")
	feed(m, pad(JOY_BUTTON_X, false))
	await frames(2)
	check(m.hold.is_empty(), "Square let go: stops")
	# the hints
	Pad._set_device("keys")
	m.ui.queue_redraw()
	await frames(3)
	check(Pad.glyph("use") == "E" and Pad.glyph("attack") == "LMB", "keyboard hints")
	# Esc: the settings, the PC rows
	feed(m, key(KEY_ESCAPE, true))
	m._pc_input(key(KEY_ESCAPE, true))
	await frames(2)
	check(Gfx.menu_open, "Esc opens the settings")
	check(Gfx._opts.has("pc_aa") and Gfx._opts.has("vsync") and Gfx._opts.has("disp") and Gfx._opts.has("mblur") and Gfx._opts.has("gi") and not Gfx._opts.has("engine"), "the PC's rows (FSR 2, VSync, display), no phone-only rows")
	m._pc_input(key(KEY_ESCAPE, true))
	await frames(2)
	check(not Gfx.menu_open, "Esc again closes them")
	# every setting on its own
	Gfx._on_select(2, "mblur")
	await frames(3)
	check(m.mblur_quad != null and m.mblur_quad.visible, "motion blur on: the blur pass is on the camera")
	Gfx._on_select(0, "mblur")
	check(not m.mblur_quad.visible, "and off")
	Gfx.view_m = 200.0
	check(Gfx.view_dist() == 200.0, "view distance slider")
	Gfx._on_select(0, "gi")
	check(not m.world.env.sdfgi_enabled, "global illumination off on its own")
	Gfx._on_select(1, "gi")
	Gfx._on_select(0, "parts")
	check(is_equal_approx(Gfx.particles_k(), 0.5), "particles low")
	Gfx._on_select(3, "parts")
	Gfx._on_select(1, "dynres")
	check(Gfx.dynres, "dynamic resolution on")
	Gfx.dyn_scale = 1.0
	Gfx._dynres(1.0 / 20.0)
	check(Gfx.dyn_scale < 1.0 and Gfx.render_scale() < 1.0, "a slow frame takes the render size down (%.2f)" % Gfx.render_scale())
	Gfx._on_select(0, "dynres")
	# a preset change keeps Epic only on Epic
	Gfx._on_select(2, "preset")
	check(Gfx.shadows <= 2 and Gfx.effects <= 2 and Gfx.pc_aa == 4, "Ultra: no Epic passes, FSR 2")
	Gfx._on_select(4, "preset")
	check(Gfx.shadows == 3 and Gfx.effects == 3, "Epic again")
	check(Gfx.target_fps() >= 60, "frame rate from the monitor (%d)" % Gfx.target_fps())
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Gfx.PATH)) # the phone tests start from a clean slate
	print("PC done, %d failed" % bad)
	tree.quit(1 if bad > 0 else 0)
