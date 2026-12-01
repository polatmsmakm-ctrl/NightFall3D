extends SkeletonModifier3D
## Foot IK (PC only): each foot finds the ground under it (a ray in the physics step) and the leg is
## bent by two-bone IK so the foot stands on it, the hips drop when one foot has to reach lower (a
## slope, a kerb, a step, a rock) and the foot tilts to the ground's slope. On flat ground it changes
## nothing. Only while standing, walking, running slowly, crouching or repairing; the rig's origin is
## where the body stands.

var rig: Node3D = null
var exclude: Array[RID] = []    # the player's own body
var runs := 0                    # posed frames (the test reads these)
var offs := [0.0, 0.0]           # how far each foot was moved up (+) or down (-), last frame
var drop := 0.0                  # how far the hips were lowered
var _leg := []                   # [[thigh, shin, foot, toe] left, right]
var _hips := -1
var _ground := [NAN, NAN]        # world y of the ground under each foot (NAN: nothing near)
var _normal := [Vector3.UP, Vector3.UP]
var _off := [0.0, 0.0]           # eased offsets
var _w := 0.0                    # eased weight
const REACH := 0.42              # the most a foot is moved up or down
const POSES := {"idle": 1.0, "hide": 1.0, "repair": 1.0, "walk": 0.9, "crouchwalk": 0.9, "injured": 0.9,
	"injured_walk": 0.9, "run": 0.55, "climb": 0.0, "campfire": 1.0, "wave": 1.0, "clap": 1.0, "cheer": 0.8}

func _bones(sk: Skeleton3D) -> bool:
	if _hips >= 0: return true
	_hips = sk.find_bone("mixamorig_Hips")
	_leg = []
	for side in ["Left", "Right"]:
		_leg.append([sk.find_bone("mixamorig_%sUpLeg" % side), sk.find_bone("mixamorig_%sLeg" % side),
			sk.find_bone("mixamorig_%sFoot" % side), sk.find_bone("mixamorig_%sToeBase" % side)])
	for l in _leg:
		if (l[0] as int) < 0 or (l[1] as int) < 0 or (l[2] as int) < 0: _hips = -1
	return _hips >= 0

func _want() -> float:
	if rig == null or not rig.is_visible_in_tree(): return 0.0
	var anim := str(rig.get("current"))
	if bool(rig.get("flier")): return 0.0
	return float(POSES.get(anim, 0.0))

func _physics_process(_dt: float) -> void:
	var sk := get_skeleton()
	if sk == null or not _bones(sk) or _want() <= 0.0:
		_ground = [NAN, NAN]
		return
	var cam := get_viewport().get_camera_3d()
	if cam and cam.global_position.distance_to(rig.global_position) > 30.0: # too far to see it
		_ground = [NAN, NAN]
		return
	var space := sk.get_world_3d().direct_space_state
	var root_y := rig.global_position.y
	for i in 2:
		var f := sk.global_transform * sk.get_bone_global_pose(_leg[i][2]).origin
		var q := PhysicsRayQueryParameters3D.create(Vector3(f.x, root_y + 0.6, f.z), Vector3(f.x, root_y - 0.6, f.z), 1)
		q.exclude = exclude
		q.hit_back_faces = false
		var r := space.intersect_ray(q)
		if r.is_empty() or (r.normal as Vector3).y < 0.55: # nothing, or a wall
			_ground[i] = NAN
		else:
			_ground[i] = (r.position as Vector3).y
			_normal[i] = r.normal

func _process_modification() -> void:
	var sk := get_skeleton()
	if sk == null or not _bones(sk): return
	var dt := clampf(get_process_delta_time(), 0.0, 0.1)
	var want := _want()
	_w = move_toward(_w, want, dt * 4.0)
	var root_y := rig.global_position.y if rig else 0.0
	for i in 2:
		var o := 0.0
		if not is_nan(float(_ground[i])): o = clampf(float(_ground[i]) - root_y, -REACH, REACH)
		_off[i] = lerpf(float(_off[i]), o, 1.0 - exp(-14.0 * dt))
	offs = [float(_off[0]) * _w, float(_off[1]) * _w]
	if _w <= 0.001 or (absf(float(_off[0])) < 0.004 and absf(float(_off[1])) < 0.004): return
	runs += 1
	var G := sk.global_transform
	var inv := G.affine_inverse()
	var up := (inv.basis * Vector3.UP) # one world metre up, in the skeleton's space
	# the animated ankles and knees first (before the hips move)
	var ank := []
	var knee := []
	for i in 2:
		ank.append(sk.get_bone_global_pose(_leg[i][2]).origin)
		knee.append(sk.get_bone_global_pose(_leg[i][1]).origin)
	drop = minf(0.0, minf(float(offs[0]), float(offs[1])))
	if drop < 0.0:
		var hp := sk.get_bone_global_pose(_hips)
		hp.origin += up * drop
		sk.set_bone_global_pose(_hips, hp)
	var fwd := inv.basis * (rig.global_basis.z if rig else Vector3.FORWARD)
	for i in 2:
		var target: Vector3 = (ank[i] as Vector3) + up * float(offs[i])
		var th := sk.get_bone_global_pose(_leg[i][0]).origin
		var k: Vector3 = knee[i]
		var mid := th.lerp(target, 0.5)
		var bend := (k - mid)
		if bend.length() < 0.01: bend = fwd
		_two_bone(sk, _leg[i][0], _leg[i][1], _leg[i][2], target, k + bend.normalized() * 0.5)
		# the foot along the slope, as long as it is on the ground (not in the air of a step)
		var f := sk.get_bone_global_pose(_leg[i][2])
		var above := (G * f.origin).y - (root_y + float(offs[i]))
		var plant := clampf(1.0 - (above - 0.08) / 0.12, 0.0, 1.0) * _w
		if plant > 0.0 and not is_nan(float(_ground[i])):
			var n := (inv.basis * (_normal[i] as Vector3)).normalized()
			var u := up.normalized()
			var q := Quaternion(u, n)
			q = Quaternion.IDENTITY.slerp(q, clampf(plant * 0.8, 0.0, 1.0))
			sk.set_bone_global_pose(_leg[i][2], Transform3D(Basis(q) * f.basis, f.origin))

## Hip a, knee b, ankle c; t and pole in skeleton space (scripts/reach_mod.gd's, for the legs).
func _two_bone(sk: Skeleton3D, a: int, b: int, c: int, t: Vector3, pole: Vector3) -> void:
	var A := sk.get_bone_global_pose(a)
	var pa := A.origin
	var pb := sk.get_bone_global_pose(b).origin
	var pc := sk.get_bone_global_pose(c).origin
	var l1 := pa.distance_to(pb)
	var l2 := pb.distance_to(pc)
	if l1 < 1e-5 or l2 < 1e-5: return
	var to := t - pa
	var d := clampf(to.length(), absf(l1 - l2) + 1e-4, l1 + l2 - 1e-4)
	var dir := to.normalized()
	var side := pole - pa
	side = side - dir * side.dot(dir)
	if side.length() < 1e-5: side = Vector3.UP.cross(dir)
	side = side.normalized()
	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var knee := pa + dir * (l1 * cos_a) + side * (l1 * sqrt(maxf(0.0, 1.0 - cos_a * cos_a)))
	var foot := pa + dir * d
	var q1 := Quaternion((pb - pa).normalized(), (knee - pa).normalized())
	sk.set_bone_global_pose(a, Transform3D(Basis(q1) * A.basis, pa))
	var B := sk.get_bone_global_pose(b)
	var pc2 := sk.get_bone_global_pose(c).origin
	var q2 := Quaternion((pc2 - B.origin).normalized(), (foot - B.origin).normalized())
	var keep := sk.get_bone_global_pose(c).basis # the foot keeps its own angle while the shin turns
	sk.set_bone_global_pose(b, Transform3D(Basis(q2) * B.basis, B.origin))
	var C := sk.get_bone_global_pose(c)
	sk.set_bone_global_pose(c, Transform3D(keep, C.origin))
