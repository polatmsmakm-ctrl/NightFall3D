extends Node
## The PC's foot IK (scripts/foot_ik.gd), NF_PC=1: a character standing with the left foot over a
## 20 cm step and the right on the floor gets the left foot lifted onto it; on a slope both feet
## follow it and the hips drop; on flat ground nothing moves; the phone has no foot IK.

var fails := 0

func ok(c: bool, what: String) -> void:
	print(("ok   " if c else "FAIL ") + what)
	if not c: fails += 1

func _box(at: Vector3, size: Vector3, rot := Vector3.ZERO) -> void:
	var b := StaticBody3D.new()
	var c := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = size
	c.shape = sh
	b.add_child(c)
	b.position = at
	b.rotation = rot
	add_child(b)

func _ankles(rig: CharacterRig) -> Array:
	var sk := rig.skeleton
	var out := []
	var got := [false]
	var f := func():
		out.clear()
		for s in ["Left", "Right"]:
			out.append(sk.global_transform * sk.get_bone_global_pose(sk.find_bone("mixamorig_%sFoot" % s)).origin)
		got[0] = true
	rig.foot.connect("modification_processed", f)
	for i in 6: await get_tree().physics_frame
	for i in 40: await get_tree().process_frame
	rig.foot.disconnect("modification_processed", f)
	if out.is_empty(): # nothing to move: the pose as animated
		for s in ["Left", "Right"]:
			out.append(sk.global_transform * sk.get_bone_global_pose(sk.find_bone("mixamorig_%sFoot" % s)).origin)
	return out

func _ready() -> void:
	ok(Gfx.pc, "running as the PC")
	var cam := Camera3D.new()
	add_child(cam)
	cam.position = Vector3(0, 1.5, 4)
	_box(Vector3(0, -0.5, 0), Vector3(20, 1, 20)) # the floor
	var rig := CharacterRig.new()
	add_child(rig)
	rig.setup("survivor1", ["idle"], false, false)
	rig.play("idle")
	ok(rig.foot != null, "the PC rig has foot IK")
	for i in 20: await get_tree().process_frame
	var flat: Array = await _ankles(rig)
	ok(absf(float(rig.foot.offs[0])) < 0.01 and absf(float(rig.foot.offs[1])) < 0.01, "flat ground: nothing moves (%.3f, %.3f)" % [rig.foot.offs[0], rig.foot.offs[1]])
	# a 20 cm step under the left foot only
	var lx: float = (flat[0] as Vector3).x
	var rx: float = (flat[1] as Vector3).x
	var mid := (lx + rx) * 0.5
	var step_x := lx + signf(lx - rx) * 0.2 # a block 0.8 wide under the left foot, its edge between the feet
	_box(Vector3(step_x, 0.1, 0), Vector3(0.8, 0.2, 2))
	for i in 40: await get_tree().physics_frame
	var st: Array = await _ankles(rig)
	var lift := (st[0] as Vector3).y - (flat[0] as Vector3).y
	var stay := (st[1] as Vector3).y - (flat[1] as Vector3).y
	ok(lift > 0.15 and lift < 0.25, "the left foot is up on the step (%.3f m)" % lift)
	ok(absf(stay) < 0.03, "the right foot stays on the floor (%.3f m)" % stay)
	ok(int(rig.foot.runs) > 0, "it posed (%d)" % int(rig.foot.runs))
	print("  (step at x %.2f, feet %.2f / %.2f, mid %.2f)" % [step_x, lx, rx, mid])
	# a hole under the right foot: the hips drop and it reaches down
	var r2 := CharacterRig.new()
	add_child(r2)
	r2.position = Vector3(6, 0.0, 0)
	r2.setup("survivor1", ["idle"], false, false)
	r2.play("idle")
	_box(Vector3(6, -0.5, 4), Vector3(2, 1, 2)) # (not under it)
	var slope_root := Vector3(-15, 0, 0)
	r2.position = slope_root
	_box(Vector3(-15, -0.6, 0), Vector3(3, 1, 3), Vector3(0, 0, deg_to_rad(12.0))) # a 12° side slope
	cam.position = Vector3(-15, 1.5, 4)
	for i in 40: await get_tree().physics_frame
	await _ankles(r2)
	var o: Array = r2.foot.offs
	ok(absf(float(o[0]) - float(o[1])) > 0.03, "on a slope the feet go to different heights (%.3f, %.3f)" % [o[0], o[1]])
	ok(float(r2.foot.drop) < -0.01, "and the hips drop to let the low foot reach (%.3f)" % float(r2.foot.drop))
	Gfx.pc = false
	var r3 := CharacterRig.new()
	add_child(r3)
	r3.setup("survivor1", ["idle"], false, false)
	ok(r3.foot == null, "the phone has no foot IK")
	Gfx.pc = true
	print("FEET %s" % ("PASS" if fails == 0 else "FAIL %d" % fails))
	get_tree().quit(1 if fails else 0)
