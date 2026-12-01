extends Node
## The PC's 3D audio (scripts/audio_pc.gd), NF_PC=1: a wall between the camera and a sound muffles
## it and taking the wall away clears it; the reverb on the SFX bus follows the place (the car park's
## hall, its roof, the Moon, the forest, a house); footsteps get wood on the pier, water in the
## lagoon, metal on a car, snow in the snow; the settings switch takes it all off.

var fails := 0

func ok(c: bool, what: String) -> void:
	print(("ok   " if c else "FAIL ") + what)
	if not c: fails += 1

func _stub() -> Node3D:
	var s := GDScript.new()
	s.source_code = "extends Node3D\nvar world\nvar body\n"
	s.reload()
	var n := Node3D.new()
	n.set_script(s)
	return n

func _wall(at: Vector3) -> StaticBody3D:
	var b := StaticBody3D.new()
	var c := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(8, 6, 0.4)
	c.shape = sh
	b.add_child(c)
	b.position = at
	add_child(b)
	return b

func _tone() -> AudioStreamWAV:
	var w := AudioStreamWAV.new()
	w.format = AudioStreamWAV.FORMAT_16_BITS
	w.mix_rate = 22050
	var data := PackedByteArray()
	data.resize(22050 * 2)
	for i in 22050:
		var v := int(sin(float(i) * 0.12) * 8000.0)
		data.encode_s16(i * 2, v)
	w.data = data
	w.loop_mode = AudioStreamWAV.LOOP_FORWARD
	w.loop_end = 22050
	return w

func _ready() -> void:
	ok(Gfx.pc, "running as the PC")
	Gfx.audio3d = true
	var main := _stub()
	add_child(main)
	var w := NightWorld.new()
	w.configure("garage", 7, "normal")
	main.world = w
	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.global_position = Vector3(0, 1.6, 0)
	var src := AudioStreamPlayer3D.new()
	src.stream = _tone()
	src.bus = Aud.SFX
	main.add_child(src)
	src.global_position = Vector3(0, 1.5, 12)
	src.play()
	var base_cut := src.attenuation_filter_cutoff_hz
	var ap: Node = (load("res://scripts/audio_pc.gd") as GDScript).new()
	ap.main = main
	add_child(ap)
	var verb_on := false
	var bi := AudioServer.get_bus_index(Aud.SFX)
	for i in AudioServer.get_bus_effect_count(bi): if AudioServer.get_bus_effect(bi, i) is AudioEffectReverb: verb_on = true
	ok(verb_on, "a reverb is on the SFX bus")
	for i in 30: await get_tree().process_frame
	ok(absf(src.attenuation_filter_cutoff_hz - base_cut) < 50.0, "nothing in between: the sound is clear (%d Hz)" % int(src.attenuation_filter_cutoff_hz))
	var wall := _wall(Vector3(0, 1.5, 6))
	for i in 3: await get_tree().physics_frame
	for i in 70: await get_tree().process_frame
	ok(src.attenuation_filter_cutoff_hz < 1500.0, "a wall in between muffles it (%d Hz)" % int(src.attenuation_filter_cutoff_hz))
	ok(src.attenuation_filter_db < -24.0 - 5.0, "and takes a few dB off (%.1f)" % src.attenuation_filter_db)
	ok(int(ap.rays) > 0, "rays cast (%d)" % int(ap.rays))
	wall.queue_free()
	for i in 3: await get_tree().physics_frame
	for i in 70: await get_tree().process_frame
	ok(absf(src.attenuation_filter_cutoff_hz - base_cut) < 300.0, "wall gone: clear again (%d Hz)" % int(src.attenuation_filter_cutoff_hz))
	# reverb by place
	ok(str(ap._place_of(Vector3(0, 1.6, 0))) == "hall", "under the car park's slab: a concrete hall")
	ok(str(ap._place_of(Vector3(0, NightWorld.GAR_ROOF + 1.0, 0))) == "open", "on its roof: open air")
	for i in 120: await get_tree().process_frame
	ok(ap.verb.wet > 0.2 and ap.verb.room_size > 0.7, "the hall's reverb: big and wet (room %.2f, wet %.2f)" % [ap.verb.room_size, ap.verb.wet])
	var wm := NightWorld.new(); wm.configure("moon", 7, "normal"); main.world = wm
	ok(str(ap._place_of(Vector3(0, 1.6, 0))) == "moon", "the Moon: no reverb")
	var wf := NightWorld.new(); wf.configure("forest", 7, "normal"); main.world = wf
	ok(str(ap._place_of(Vector3(0, 1.6, 0))) in ["forest", "room", "street"], "the forest: its own scatter (%s)" % str(ap._place_of(Vector3(0, 1.6, 0))))
	if not wf.buildings.is_empty():
		var b: Array = wf.buildings[0]
		ok(str(ap._place_of(Vector3(b[0], 1.6, b[1]))) == "room", "inside a shack: a small room")
	# footsteps by surface
	var wb := NightWorld.new(); wb.configure("beach", 7, "normal"); main.world = wb
	ok(str(ap.surface(Vector3(0, NightWorld.PIER_Y, NightWorld.PIER_FROM + 5.0), "sand")) == "wood", "on the pier: wood")
	ok(str(ap.surface(Vector3(20, -0.4, NightWorld.BEACH_SHORE + 4.0), "sand")) == "water", "in the lagoon: water")
	var ws := NightWorld.new(); ws.configure("forest", 7, "snow"); main.world = ws
	ok(str(ap.surface(Vector3(300, 0, 300), "grass")) == "snow", "snow on the ground: snow")
	var roof := StaticBody3D.new()
	var rc := CollisionShape3D.new(); var rs := BoxShape3D.new(); rs.size = Vector3(2, 0.2, 4); rc.shape = rs; roof.add_child(rc)
	roof.set_meta("metal", true)
	add_child(roof)
	roof.global_position = Vector3(40, 1.3, 0)
	for i in 3: await get_tree().physics_frame
	ok(str(ap.surface(Vector3(40, 1.4, 0), "grass")) == "metal", "on a car's roof: metal")
	var st := AudioStreamPlayer3D.new()
	add_child(st)
	st.pitch_scale = 1.0; st.volume_db = 0.0
	ap.step_tune(st, "wood", true, "")
	ok(st.pitch_scale < 0.9 and st.has_meta("pc_cut"), "wood steps are lower and duller (pitch %.2f)" % st.pitch_scale)
	# off
	var wall2 := _wall(Vector3(0, 1.5, 6))
	main.world = w
	for i in 3: await get_tree().physics_frame
	for i in 60: await get_tree().process_frame
	Gfx.audio3d = false
	for i in 5: await get_tree().process_frame
	verb_on = false
	for i in AudioServer.get_bus_effect_count(bi): if AudioServer.get_bus_effect(bi, i) is AudioEffectReverb: verb_on = true
	ok(not verb_on, "switched off: the reverb is gone")
	ok(absf(src.attenuation_filter_cutoff_hz - base_cut) < 1.0, "and the sounds are as the game set them")
	ok(str(ap.surface(Vector3(0, NightWorld.PIER_Y, 40), "sand")) == "sand", "and the steps are the phone's again")
	Gfx.audio3d = true
	wall2.queue_free()
	ap.queue_free()
	await get_tree().process_frame
	verb_on = false
	for i in AudioServer.get_bus_effect_count(bi): if AudioServer.get_bus_effect(bi, i) is AudioEffectReverb: verb_on = true
	ok(not verb_on, "the round over: the bus is left clean")
	for x in [w, wm, wf, wb, ws]: x.free()
	print("AUDIO_PC %s" % ("PASS" if fails == 0 else "FAIL %d" % fails))
	get_tree().quit(1 if fails else 0)
