extends Node
## PC animation shots (NF_PC=1 NF_SHOTS=dir): faces in the engine (open, mid-blink, shut, looking at
## the camera) and a character standing with one foot on a step, foot IK off and on.

var dir := ""

func _stage(size: Vector2i) -> SubViewport:
	var vp := SubViewport.new()
	vp.size = size
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.1, 0.1, 0.12)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.55, 0.6)
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	vp.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_energy = 1.3
	vp.add_child(key)
	key.rotation_degrees = Vector3(-30, 25, 0)
	return vp

func _snap(vp: SubViewport, name: String) -> void:
	for i in 3: await get_tree().process_frame
	await RenderingServer.frame_post_draw
	vp.get_texture().get_image().save_png("%s/%s.png" % [dir, name])

func _ready() -> void:
	dir = OS.get_environment("NF_SHOTS")
	Gfx.pc = true # the face and the feet are the PC's
	for id in ["survivor9", "survivor6", "survivor1", "killer"]:
		var vp := _stage(Vector2i(420, 420))
		var rig := CharacterRig.new()
		vp.add_child(rig)
		rig.setup(id, ["idle"], true, true)
		rig.play("idle")
		for i in 10: await get_tree().process_frame
		var head: Vector3 = rig.bone_at("mixamorig_Head")
		var cam := Camera3D.new()
		cam.fov = 22.0
		vp.add_child(cam)
		cam.current = true
		var face := head + Vector3(0, 0.08, 0)
		cam.position = face + (rig.global_basis.z).normalized() * 0.75
		cam.look_at(face)
		var fm: Node = null
		for c in rig.skeleton.get_children(): if c.get_script() == CharacterRig.FACE_MOD: fm = c
		if fm == null:
			print("no face on ", id)
			continue
		fm.set("_next_blink", 99.0)
		fm.set("_next_look", 99.0)
		await _snap(vp, "face_%s_open" % id)
		for shut in [0.5, 1.0]: # hold the blink at that point
			fm.set("_blink_t", -1.0)
			fm.set("_blink", shut)
			rig.set_meta("fear", 0.0)
			fm.set("_next_blink", 99.0)
			# the driver eases nothing for the blink: pin it through the meta the test reads
			fm.set_meta("pin_shut", shut)
			await _snap(vp, "face_%s_shut%d" % [id, int(shut * 100)])
		fm.remove_meta("pin_shut")
		rig.set_meta("fear", 1.0)
		for i in 30: await get_tree().process_frame
		await _snap(vp, "face_%s_fear" % id)
		vp.queue_free()
		await get_tree().process_frame
	# feet on a step
	for on in [false, true]:
		var vp := _stage(Vector2i(560, 560))
		var floor := StaticBody3D.new()
		for b in [[Vector3(0, -0.5, 0), Vector3(10, 1, 10)], [Vector3(0.45, 0.11, 0), Vector3(0.8, 0.22, 3)]]:
			var c := CollisionShape3D.new()
			var sh := BoxShape3D.new(); sh.size = b[1]; c.shape = sh; c.position = b[0]
			floor.add_child(c)
			var m := MeshInstance3D.new(); var bm := BoxMesh.new(); bm.size = b[1]; m.mesh = bm; m.position = b[0]
			var mat := StandardMaterial3D.new(); mat.albedo_color = Color(0.45, 0.45, 0.47); bm.material = mat
			floor.add_child(m)
		vp.add_child(floor)
		var rig := CharacterRig.new()
		vp.add_child(rig)
		rig.setup("survivor1", ["idle"], false, false)
		rig.play("idle")
		if not on and rig.foot: rig.foot.process_mode = Node.PROCESS_MODE_DISABLED; rig.foot.active = false
		var cam := Camera3D.new()
		cam.fov = 35.0
		vp.add_child(cam)
		cam.current = true
		cam.position = Vector3(0.2, 0.7, 2.6)
		cam.look_at(Vector3(0.1, 0.45, 0))
		for i in 60: await get_tree().physics_frame
		await _snap(vp, "feet_%s" % ("ik" if on else "off"))
		vp.queue_free()
		await get_tree().process_frame
	get_tree().quit()
