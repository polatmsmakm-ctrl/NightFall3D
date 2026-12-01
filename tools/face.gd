extends Node
## The face bones (tools/add_face.py) and their driver (scripts/face_mod.gd): run with NF_PC=1.
## Every character file has the seven bones; on the PC a rig gets the modifier, it blinks within a
## few seconds, the eyes move, «dying» keeps them shut; the Moon's own-head copy keeps the face.

var fails := 0

func ok(c: bool, what: String) -> void:
	print(("ok   " if c else "FAIL ") + what)
	if not c: fails += 1

func _ready() -> void:
	var ids := ["survivor1", "survivor2", "survivor3", "survivor4", "survivor5", "survivor6", "survivor7",
		"survivor8", "survivor9", "survivor10", "killer", "gorilla"]
	for id in ids:
		for f in [id, id + "_hi"]:
			if not ResourceLoader.exists("res://assets/chars/%s.glb" % f): continue
			var inst := (load("res://assets/chars/%s.glb" % f) as PackedScene).instantiate()
			var sk := inst.find_children("*", "Skeleton3D", true, false)[0] as Skeleton3D
			var n := 0
			for b in ["NF_LidL", "NF_LidR", "NF_EyeL", "NF_EyeR", "NF_BrowL", "NF_BrowR", "NF_Jaw"]:
				if sk.find_bone(b) >= 0 and sk.get_bone_name(sk.get_bone_parent(sk.find_bone(b))) in ["mixamorig_Head", "NF_LidL", "NF_LidR"]: n += 1
			ok(n == 7, "%s has the seven face bones under the head" % f)
			inst.free()
	ok(Gfx.pc, "running as the PC (NF_PC=1)")
	var cam := Camera3D.new()
	add_child(cam)
	var rig := CharacterRig.new()
	add_child(rig)
	rig.setup("survivor9", ["idle", "dying"], false, false)
	var sk := rig.skeleton
	var fm: Node = null
	for c in sk.get_children():
		if c.get_script() == CharacterRig.FACE_MOD: fm = c
	ok(fm != null, "the PC rig has the face modifier")
	cam.global_position = rig.global_position + Vector3(0, 1.75, 1.2)
	cam.look_at(rig.global_position + Vector3(0, 1.75, 0))
	var lid := sk.find_bone("NF_LidL")
	var eye := sk.find_bone("NF_EyeL")
	var min_s := 1.0
	var eye_moved := 0.0
	var eye0 := sk.get_bone_rest(eye).origin
	for i in 480: # 8 s
		await get_tree().process_frame
		min_s = minf(min_s, 1.0 - 0.94 * float(fm.shut_now))
		eye_moved = maxf(eye_moved, (fm.look_now as Vector2).length() * 0.0016)
	ok(min_s < 0.3, "it blinked (lid down to %.2f)" % min_s)
	ok(eye_moved > 0.0003, "the eyes moved (%.1f mm)" % (eye_moved * 1000.0))
	rig.play("dying")
	for i in 30: await get_tree().process_frame
	ok(float(fm.shut_now) > 0.99, "dying: the eyes stay shut")
	ok(int(fm.runs) > 400, "posed every frame (%d)" % int(fm.runs))
	# the bones really move: a sample while it is posing
	var got := [1.0]
	fm.connect("modification_processed", func(): got[0] = sk.get_bone_pose_scale(lid).y)
	await get_tree().process_frame
	await get_tree().process_frame
	ok(float(got[0]) < 0.1, "the lid bone is scaled shut (%.2f)" % float(got[0]))
	# the Moon: the own-head copy carries the face triangles too
	var r2 := CharacterRig.new()
	add_child(r2)
	var ph := (load("res://assets/chars/survivor9.glb") as PackedScene).instantiate()
	add_child(ph)
	var tris := 0
	var tris_noface := 0
	for mi in ph.find_children("*", "MeshInstance3D", true, false):
		var hm: ArrayMesh = r2._head_mesh(mi as MeshInstance3D)
		if hm:
			for s in hm.get_surface_count(): tris += (hm.surface_get_arrays(s)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		var m := (mi as MeshInstance3D).mesh as ArrayMesh
		var bi := CharacterRig._bind_of(mi, (mi as MeshInstance3D).skin, "mixamorig_Head")
		for s in m.get_surface_count(): tris_noface += CharacterRig._tris_of(m.surface_get_arrays(s), bi, true, 1).size() / 3
	ok(tris > tris_noface + 50, "the Moon's own head keeps the face (%d triangles, %d without the face bones)" % [tris, tris_noface])
	# not on the phone
	Gfx.pc = false
	var r3 := CharacterRig.new()
	add_child(r3)
	r3.setup("survivor9", ["idle"], false, false)
	var has := false
	for c in r3.skeleton.get_children(): if c.get_script() == CharacterRig.FACE_MOD: has = true
	ok(not has, "the phone gets no face modifier")
	Gfx.pc = true
	print("FACE %s" % ("PASS" if fails == 0 else "FAIL %d" % fails))
	get_tree().quit(1 if fails else 0)
