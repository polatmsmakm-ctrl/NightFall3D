extends SkeletonModifier3D
## The face (PC only): blinks, the eyes looking about, the brows and the jaw, on the face bones that
## tools/add_face.py added under the head (NF_LidL/R, NF_EyeL/R, NF_BrowL/R, NF_Jaw). Our faces are
## painted sculpts, so a blink squashes the eye opening onto the lash line and a look slides the
## iris; the bones' own axes are the bind pose's (x across, y up, z forward).
## Reads the rig it belongs to: `current` (the clip), meta "hurt" and meta "fear" (0..1, set by main
## from the danger), so nothing else has to drive it.

var rig: Node = null
var _b := {}            # bone name -> id
var _rest := {}         # bone id -> rest Transform3D
var _t := 0.0
var _next_blink := 2.0
var _blink := 0.0       # 0 open .. 1 shut
var _blink_t := -1.0    # time into the current blink, -1 none
var _double := false
var _look := Vector2.ZERO
var _look_to := Vector2.ZERO
var _next_look := 0.8
var _brow := 0.0        # + raised (fear), - lowered and drawn in (pain)
var _jaw := 0.0         # radians open
var _ph := 0.0
var runs := 0          # frames posed (the test reads these)
var shut_now := 0.0
var look_now := Vector2.ZERO

const EYE_X := 0.0016   # how far the iris may slide (m)
const EYE_Y := 0.0009
const BROW_UP := 0.0035
const JAW_MAX := 0.075  # ~4.3°: more stretches the lips (no inside to the mouth)

func _ready() -> void:
	_next_blink = randf_range(1.0, 4.0)

func _bones(sk: Skeleton3D) -> bool:
	if not _b.is_empty(): return _b.has("NF_LidL")
	for n in ["NF_LidL", "NF_LidR", "NF_EyeL", "NF_EyeR", "NF_BrowL", "NF_BrowR", "NF_Jaw"]:
		var id := sk.find_bone(n)
		if id >= 0:
			_b[n] = id
			_rest[id] = sk.get_bone_rest(id)
	if _b.is_empty(): _b["none"] = -1
	return _b.has("NF_LidL")

func _process_modification() -> void:
	var sk := get_skeleton()
	if sk == null or not _bones(sk): return
	var dt := get_process_delta_time() if is_inside_tree() else 0.016
	dt = clampf(dt, 0.0, 0.1)
	_t += dt
	runs += 1
	var anim := str(rig.get("current")) if rig and rig.get("current") != null else "idle"
	var hurt := bool(rig.get_meta("hurt", false)) if rig else false
	var fear := clampf(float(rig.get_meta("fear", 0.0)), 0.0, 1.0) if rig else 0.0
	var dead := anim == "dying"
	var pain := anim in ["hang", "impaled", "impaled_kick", "struggle", "hookhang", "crawl", "hit", "fall", "carried", "draped"]
	var effort := 1.0 if anim in ["sprint"] else (0.6 if anim in ["run", "climb", "struggle", "impaled_kick"] else (0.25 if hurt else 0.0))
	# blinks: every 2-6 s (faster when afraid or hurt), now and then two in a row
	if _blink_t < 0.0:
		_next_blink -= dt
		if _next_blink <= 0.0:
			_blink_t = 0.0
			_double = randf() < 0.18
	if _blink_t >= 0.0:
		_blink_t += dt
		var close := 0.075; var hold := 0.035; var open := 0.11
		var tt := _blink_t
		if tt < close: _blink = tt / close
		elif tt < close + hold: _blink = 1.0
		elif tt < close + hold + open: _blink = 1.0 - (tt - close - hold) / open
		else:
			_blink = 0.0
			_blink_t = -1.0
			if _double: _double = false; _next_blink = 0.09
			else: _next_blink = randf_range(2.0, 6.0) * (0.5 if fear > 0.5 or pain else 1.0)
	var shut := _blink
	if has_meta("pin_shut"): shut = float(get_meta("pin_shut")) # (the screenshots hold a blink)
	if dead: shut = 1.0
	elif pain: shut = maxf(shut, 0.35 + 0.15 * sin(_t * 1.7)) # screwed up against the pain
	elif effort > 0.5: shut = maxf(shut, 0.15)
	# the eyes: small jumps about (saccades); toward the camera when it is close and in front
	_next_look -= dt
	var head_g := sk.global_transform * sk.get_bone_global_pose(sk.get_bone_parent(_b["NF_LidL"]))
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var at_cam := false
	if cam:
		var local := head_g.affine_inverse() * cam.global_position
		# the head bone's own axes are not the face's; the lid bone's rest basis is (bind x, y, z)
		var rb: Basis = (_rest[_b["NF_LidL"]] as Transform3D).basis
		var f := rb.inverse() * local
		if f.z > 0.25 and f.length() < 4.5:
			var d := f.normalized()
			_look_to = Vector2(clampf(d.x * 2.2, -1.0, 1.0), clampf(d.y * 2.2, -1.0, 1.0))
			at_cam = true
	if not at_cam and _next_look <= 0.0:
		_look_to = Vector2(randf_range(-1.0, 1.0), randf_range(-0.6, 0.5)) * (0.4 if randf() < 0.5 else 1.0)
		_next_look = randf_range(0.5, 2.4) * (0.5 if fear > 0.5 else 1.0)
	_look = _look.lerp(_look_to, 1.0 - exp(-28.0 * dt)) # a saccade is quick
	# brows up with fear, down and in with pain; the jaw: breath when running, a gasp when hurt
	var want_brow := fear * 1.0 - (0.8 if pain else 0.0) - (0.3 if hurt else 0.0)
	_brow = lerpf(_brow, clampf(want_brow, -1.0, 1.0), 1.0 - exp(-6.0 * dt))
	_ph += dt * (3.2 + effort * 3.0)
	var want_jaw := effort * (0.45 + 0.55 * absf(sin(_ph))) * JAW_MAX + (0.35 * JAW_MAX if pain else 0.0)
	if dead: want_jaw = JAW_MAX * 0.5
	_jaw = lerpf(_jaw, want_jaw, 1.0 - exp(-10.0 * dt))
	shut_now = shut
	look_now = _look
	# pose the bones
	for side in ["L", "R"]:
		var lid: int = _b.get("NF_Lid" + side, -1)
		if lid >= 0:
			var r: Transform3D = _rest[lid]
			sk.set_bone_pose_position(lid, r.origin)
			sk.set_bone_pose_rotation(lid, r.basis.get_rotation_quaternion())
			sk.set_bone_pose_scale(lid, Vector3(1.0, maxf(0.06, 1.0 - 0.94 * shut), 1.0))
		var eye: int = _b.get("NF_Eye" + side, -1)
		if eye >= 0:
			var r: Transform3D = _rest[eye]
			sk.set_bone_pose_position(eye, r.origin + r.basis * Vector3(_look.x * EYE_X, _look.y * EYE_Y, 0.0))
		var brow: int = _b.get("NF_Brow" + side, -1)
		if brow >= 0:
			var r: Transform3D = _rest[brow]
			var inward := (-1.0 if side == "L" else 1.0) * minf(_brow, 0.0) * -0.0012 # pain draws them together
			sk.set_bone_pose_position(brow, r.origin + r.basis * Vector3(inward, _brow * BROW_UP, 0.0))
	var jaw: int = _b.get("NF_Jaw", -1)
	if jaw >= 0:
		var r: Transform3D = _rest[jaw]
		sk.set_bone_pose_rotation(jaw, r.basis.get_rotation_quaternion() * Quaternion(Vector3.RIGHT, _jaw))
