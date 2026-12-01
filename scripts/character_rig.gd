class_name CharacterRig
extends Node3D
## Loads a rigged character GLB and attaches Mixamo animations (separate GLBs) to it.
const FACE_MOD := preload("res://scripts/face_mod.gd")
const FOOT_IK := preload("res://scripts/foot_ik.gd")

## The clips a player's rig asks for. Anything missing from assets/anims is simply skipped, so
## the list can name clips the owner has not supplied yet: drop sprint.glb / hit.glb / fall.glb /
## standup.glb / cheer.glb in and the game starts using them with no code change.
const ANIMS := ["idle", "walk", "run", "sprint", "crouchwalk", "hide", "attack", "injured", "dying",
	"vault", "carry", "carried", "hang", "crawl", "repair", "hit", "fall", "standup", "slump", "drive", "hookhang", "struggle", "unhook", "draped", "impaled", "impaled_kick", "float"]
const ONCE := ["hit", "fall", "attack", "vault", "standup", "unhook"] # played through once, then back to the state pose
const LOOPING := ["float", "impaled", "impaled_kick", "draped", "dance_pop", "dance_funny", "dance_break", "dance_mom", "hookhang", "struggle", "crawl_back", "reach_help", "injured_walk", "climb_wall", "climb", "idle", "walk", "run", "sprint", "crouchwalk", "hide", "injured", "carry", "carried", "hang", "crawl", "repair", "campfire", "wave", "clap", "dance", "cheer", "slump", "drive"]
## Campfire emotes. There is no Mixamo clip for these in assets/anims, so they are posed here on the
## same skeleton: drop wave.glb / clap.glb / dance.glb in and the real clip is used instead.
const EMOTES := {"wave": 2.4, "clap": 2.2, "dance": 4.0, "slump": 3.0, "drive": 3.0, "draped": 2.6, "impaled": 3.4, "impaled_kick": 0.9, "float": 3.2}
const EMOTE_BONES := ["mixamorig_Hips", "mixamorig_Spine", "mixamorig_Spine1", "mixamorig_Spine2",
	"mixamorig_Neck", "mixamorig_Head",
	"mixamorig_LeftShoulder", "mixamorig_LeftArm", "mixamorig_LeftForeArm", "mixamorig_LeftHand",
	"mixamorig_RightShoulder", "mixamorig_RightArm", "mixamorig_RightForeArm", "mixamorig_RightHand",
	"mixamorig_LeftUpLeg", "mixamorig_LeftLeg", "mixamorig_RightUpLeg", "mixamorig_RightLeg"]

var model: Node3D
var flier := false # the Violet Wraith: «float» in place of the walk and run, and hovering
var _fly_t := 0.0
var skeleton: Skeleton3D
var hunch: NFHunch # «الوحش» only
var player := AnimationPlayer.new()
var current := ""
var foot: Node = null # the PC's foot IK (scripts/foot_ik.gd)
var failed := ""   # the model file that would not load ("" when it did)
const Crumbs := preload("res://scripts/crumbs.gd")

# ---------------- what has been loaded already (shared by every rig, kept across rounds) ----------------
# A character the first time is a second or two of reading its model and maps (and a few tens of ms
# turning every Mixamo clip onto its skeleton): every swipe on the character stand, every friend sitting
# down at the fire and every player of a round paid it again, because nothing held on to the model once
# its rig was freed. Now the last few models stay loaded and each model's clips are made once.
static var _scenes := {}         # model path -> PackedScene (the last few, see _keep)
static var _order: Array = []    # least recently used first
static var _libs := {}           # "<model path>|<clips>" -> AnimationLibrary (shared: nobody edits it)

static func _keep() -> int:
	return 4 if Gfx.weak else 8 # 4096 maps on the close-ups: fewer on the older phones

static func scene_of(path: String) -> PackedScene:
	if _scenes.has(path):
		_order.erase(path)
		_order.push_back(path)
		return _scenes[path]
	if not ResourceLoader.exists(path): return null
	var ps := load(path) as PackedScene
	if ps == null: return null
	_scenes[path] = ps
	_order.push_back(path)
	while _order.size() > _keep(): _scenes.erase(_order.pop_front())
	return ps

## Load a character's model now (e.g. the next one along the carousel while nobody is touching), so
## its rig later is quick. `close_up` the same as setup's.
static func warm(char_name: String, close_up := false) -> void:
	var p := "res://assets/chars/%s%s.glb" % [char_name, "_hi" if close_up else ""]
	if not ResourceLoader.exists(p): p = "res://assets/chars/%s.glb" % char_name
	scene_of(p)

static func is_warm(char_name: String, close_up := false) -> bool:
	var p := "res://assets/chars/%s%s.glb" % [char_name, "_hi" if close_up else ""]
	if not ResourceLoader.exists(p): p = "res://assets/chars/%s.glb" % char_name
	return _scenes.has(p)

## `close_up` loads <char>_hi.glb when the owner has made one: the same sculpt at four or five
## times the detail, for the character select and the results stage where the camera is right in
## front of the character. The round itself always uses the small one.
func setup(char_name: String, anims: Array = ANIMS, close_up := false, sss := true, suit := false) -> void:
	var own := char_name
	if suit and ResourceLoader.exists("res://assets/chars/suit.glb"): char_name = "suit" # «The Moon»: the owner's space suit, their own head in a glass dome
	else: suit = false
	var body_path := "res://assets/chars/%s%s.glb" % [char_name, "_hi" if close_up else ""]
	if not ResourceLoader.exists(body_path): body_path = "res://assets/chars/%s.glb" % char_name
	var ps := scene_of(body_path)
	if ps == null and not close_up and ResourceLoader.exists("res://assets/chars/%s_hi.glb" % char_name):
		body_path = "res://assets/chars/%s_hi.glb" % char_name
		ps = scene_of(body_path)
	if ps == null:
		# the release engine crashes (no error) on .instantiate() of nothing: this is what the
		# "second generator" crash was — the gorilla's model would not load on the phone
		failed = body_path
		Crumbs.mark("model failed to load: " + body_path)
		if not (char_name.begins_with("survivor") or char_name.begins_with("killer")): return
		body_path = "res://assets/chars/survivor1.glb"
		ps = scene_of(body_path)
		if ps == null: return
	model = ps.instantiate()
	add_child(model)
	# skin that lets light through, on Forward+ — on the stand and in the victory shot only. In the
	# round (sss = false) it was a full-screen pass every frame, and a separate specular buffer
	# for everything drawn, for a glow nobody sees at that distance. The materials are shared with
	# the stand's copy of the model, so it is switched off explicitly.
	if sss: NFLook.skin(model, body_path.get_file().get_basename())
	else: NFLook.no_skin(model)
	# anisotropic filtering on the character's maps: Godot's glTF materials default to plain trilinear,
	# which smears the face, the fishnet and the buckles as soon as they are seen at an angle
	# (the level comes from Gfx: the viewport is set to 16x on «فائق», 4x below it)
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var mesh := (mi as MeshInstance3D).mesh
		for s in (mesh.get_surface_count() if mesh else 0):
			var mat := (mi as MeshInstance3D).get_active_material(s) as BaseMaterial3D
			if mat: mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	skeleton = model.find_children("*", "Skeleton3D", true, false)[0]
	if suit: _wear_head(own)
	flier = char_name == "killer4"
	# the face (PC only): blinks, eyes, brows, jaw on the face bones (tools/add_face.py)
	if Gfx.pc and skeleton.find_bone("NF_LidL") >= 0 and not suit:
		var fm := FACE_MOD.new()
		fm.rig = self
		skeleton.add_child(fm)
	if char_name == "killer2": # «الوحش»: hunched over whatever clip plays (the first modifier, before the IK)
		hunch = NFHunch.new()
		skeleton.add_child(hunch)
		skeleton.move_child(hunch, 0)
	if Gfx.pc: # feet on the ground they stand on (slopes, kerbs, steps)
		foot = FOOT_IK.new()
		foot.rig = self
		skeleton.add_child(foot)
	player.name = "Anim"
	model.add_child(player)
	player.root_node = player.get_path_to(model)
	var lib_key := "%s|%s" % [body_path, ",".join(anims)]
	if _libs.has(lib_key): # this model's clips are made already
		player.add_animation_library("", _libs[lib_key])
		play("idle")
		return
	var lib := AnimationLibrary.new()
	var skel_path := str(model.get_path_to(skeleton))
	var char_rest := skeleton.get_bone_rest(skeleton.find_bone("mixamorig_Hips")).origin
	for a in anims:
		var path := "res://assets/anims/%s.glb" % a
		var res = load(path) if ResourceLoader.exists(path) else null
		if res == null:
			if EMOTES.has(a): lib.add_animation(a, _emote_anim(a, skel_path, char_rest)) # posed in code
			continue
		if not (res is PackedScene):
			Crumbs.mark("clip failed to load: " + path)
			continue
		var inst: Node = (res as PackedScene).instantiate()
		var src_player: AnimationPlayer = inst.find_children("*", "AnimationPlayer", true, false)[0]
		var src: Animation = src_player.get_animation(src_player.get_animation_list()[0])
		var anim_hips := inst.find_child("mixamorig_Hips", true, false) as Node3D
		var ratio := 1.0
		var anim_rest := Vector3.ZERO
		if anim_hips and anim_hips.position.length() > 0.0001:
			anim_rest = anim_hips.position
			ratio = char_rest.length() / anim_rest.length()
		var out := Animation.new()
		out.length = src.length
		out.loop_mode = Animation.LOOP_LINEAR if a in LOOPING else Animation.LOOP_NONE
		for t in src.get_track_count():
			var p := str(src.track_get_path(t))
			var bone := p.get_slice("/", p.get_slice_count("/") - 1).get_slice(":", 0)
			if skeleton.find_bone(bone) < 0: continue
			var ty := src.track_get_type(t)
			var is_hips := bone == "mixamorig_Hips"
			if ty == Animation.TYPE_POSITION_3D and not is_hips: continue
			var nt := out.add_track(ty)
			out.track_set_path(nt, NodePath("%s:%s" % [skel_path, bone]))
			for k in src.track_get_key_count(t):
				var time := src.track_get_key_time(t, k)
				var v = src.track_get_key_value(t, k)
				if ty == Animation.TYPE_POSITION_3D:
					# hips local space: z is vertical. Keep only the vertical bob (in place, no root motion).
					v = char_rest + Vector3(0, 0, ((v as Vector3).z - anim_rest.z) * ratio)
				out.track_insert_key(nt, time, v)
		lib.add_animation(a, out)
		inst.queue_free()
	if lib.has_animation("walk") and not lib.has_animation("climb"): # going up stairs (the sniper's tower)
		lib.add_animation("climb", _climb_anim(lib.get_animation("walk")))
	_libs[lib_key] = lib
	player.add_animation_library("", lib)
	play("idle")

# ---------------- the space suit (the Moon) ----------------
var suited := ""        # whose head is in the suit's dome ("" when this rig is not a suit)
static var _cut_cache := {}  # the suit's mesh -> the same with its helmet off (made once a launch, shared)
static var _head_cache := {} # a character -> their head's meshes (made once a launch, shared)
var dome: MeshInstance3D

## The suit's own helmet comes off (its triangles, the ones that belong to the head bone, are not drawn:
## the file keeps them) and the character's own head goes in its place — the triangles of their own
## model that belong to their head bone, held on the suit's head bone — under a clear glass dome, with
## a white collar ring over the seam. So the players know each other on the Moon.
func _wear_head(own: String) -> void:
	suited = own
	var head_bone := skeleton.find_bone("mixamorig_Head")
	if head_bone < 0: return
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		_cut_bone(mi as MeshInstance3D, "mixamorig_Head", false) # the helmet off
	if not _head_cache.has(own):
		var hl := []
		var src := load("res://assets/chars/%s.glb" % own) as PackedScene
		if src:
			var inst := src.instantiate() as Node3D
			for mi in inst.find_children("*", "MeshInstance3D", true, false):
				var hm0 := _head_mesh(mi as MeshInstance3D)
				if hm0: hl.append(hm0)
			inst.free()
		_head_cache[own] = hl
	var head := Node3D.new()
	head.name = "OwnHead"
	var box := AABB()
	var first := true
	for hm in _head_cache[own]:
		var h := MeshInstance3D.new()
		h.mesh = hm
		h.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		head.add_child(h)
		box = (hm as ArrayMesh).get_aabb() if first else box.merge((hm as ArrayMesh).get_aabb())
		first = false
	if first: return
	var att := BoneAttachment3D.new()
	att.bone_name = "mixamorig_Head"
	skeleton.add_child(att)
	att.add_child(head)
	# the glass dome, round the head (its own size: some have a lot of hair) and the collar
	var c := box.get_center()
	var rad := clampf(maxf(box.size.x, maxf(box.size.y, box.size.z)) * 0.58 + 0.025, 0.15, 0.24)
	dome = MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = rad; sm.height = rad * 2.0; sm.radial_segments = 40; sm.rings = 20
	dome.mesh = sm
	var gm := StandardMaterial3D.new()
	gm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gm.albedo_color = Color(0.75, 0.88, 1.0, 0.14)
	gm.roughness = 0.03
	gm.metallic = 0.2
	gm.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
	gm.rim_enabled = true
	gm.rim = 0.6
	gm.rim_tint = 0.3
	gm.cull_mode = BaseMaterial3D.CULL_BACK
	gm.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	sm.material = gm
	dome.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	dome.position = c + Vector3(0, 0.01, 0)
	att.add_child(dome)
	var ring := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = rad * 0.62; tm.outer_radius = rad * 1.12; tm.rings = 32; tm.ring_segments = 12
	var rm := StandardMaterial3D.new()
	rm.albedo_color = Color(0.86, 0.88, 0.9)
	rm.roughness = 0.35
	rm.metallic = 0.4
	rm.emission_enabled = true
	rm.emission = Color(0.2, 0.55, 1.0)
	rm.emission_energy_multiplier = 0.35
	tm.material = rm
	ring.mesh = tm
	ring.position = c - Vector3(0, rad * 0.78, 0)
	att.add_child(ring)

## The triangles of a skinned mesh that belong mostly to `bone`, as a static mesh in that bone's own
## space (the head, from the character's own model). Null when it has none.
func _head_mesh(mi: MeshInstance3D) -> ArrayMesh:
	var mesh := mi.mesh as ArrayMesh
	var skin := mi.skin
	if mesh == null or skin == null: return null
	var bi := _bind_of(mi, skin, "mixamorig_Head")
	if bi < 0: return null
	var ib := skin.get_bind_pose(bi) # model space -> the head bone's space
	var out := ArrayMesh.new()
	for si in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(si)
		var keep := _tris_of(arr, bi, true, 1, _face_binds(mi, skin))
		if keep.is_empty(): continue
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		var nrm: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
		var a2 := []
		a2.resize(Mesh.ARRAY_MAX)
		var nv := PackedVector3Array(); var nn := PackedVector3Array()
		nv.resize(verts.size()); nn.resize(verts.size())
		for v in verts.size():
			nv[v] = ib * verts[v]
			if nrm.size() > v: nn[v] = (ib.basis * nrm[v]).normalized()
		a2[Mesh.ARRAY_VERTEX] = nv
		if nrm.size() == verts.size(): a2[Mesh.ARRAY_NORMAL] = nn
		for k in [Mesh.ARRAY_TANGENT, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_COLOR]:
			if arr[k] != null: a2[k] = arr[k]
		a2[Mesh.ARRAY_INDEX] = keep
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a2)
		out.surface_set_material(out.get_surface_count() - 1, mi.get_active_material(si))
	return out if out.get_surface_count() > 0 else null

## Hide (keep = false) or keep only (true) the triangles of a skinned mesh that belong mostly to `bone`.
func _cut_bone(mi: MeshInstance3D, bone: String, keep: bool) -> void:
	var mesh := mi.mesh as ArrayMesh
	var skin := mi.skin
	if mesh == null or skin == null: return
	var key := "%d:%s:%s" % [mesh.get_instance_id(), bone, keep]
	if _cut_cache.has(key):
		mi.mesh = _cut_cache[key]
		return
	var bi := _bind_of(mi, skin, bone)
	if bi < 0: return
	var out := ArrayMesh.new()
	for si in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(si)
		arr[Mesh.ARRAY_INDEX] = _tris_of(arr, bi, keep, 2 if keep else 1, _face_binds(mi, skin) if bone == "mixamorig_Head" else PackedInt32Array())
		if (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).is_empty(): continue
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, mesh.surface_get_format(si) & Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS)
		out.surface_set_material(out.get_surface_count() - 1, mi.get_active_material(si))
	_cut_cache[key] = out
	mi.mesh = out

## Which of a skin's binds is `bone` (by its name, or by the skeleton's bone it points at).
static func _bind_of(mi: MeshInstance3D, skin: Skin, bone: String) -> int:
	var sk: Skeleton3D = null
	var up: Node = mi
	while up and sk == null:
		for ch in up.get_children():
			if ch is Skeleton3D: sk = ch
		if up is Skeleton3D: sk = up
		up = up.get_parent()
	for b in skin.get_bind_count():
		var nm := str(skin.get_bind_name(b))
		if nm == "" and sk and skin.get_bind_bone(b) >= 0: nm = sk.get_bone_name(skin.get_bind_bone(b))
		if nm.replace(":", "_") == bone: return b
	return -1

## The face bones (tools/add_face.py: NF_Eye / Lid / Brow / Jaw, children of the head): the head's
## triangles include theirs.
static func _face_binds(mi: MeshInstance3D, skin: Skin) -> PackedInt32Array:
	var out := PackedInt32Array()
	for nm in ["NF_EyeL", "NF_EyeR", "NF_LidL", "NF_LidR", "NF_BrowL", "NF_BrowR", "NF_Jaw"]:
		var b := _bind_of(mi, skin, nm)
		if b >= 0: out.append(b)
	return out

## The triangles with at least `need` corners carrying more than half their weight on bind `bi`
## (and `also`) (want = true), or the rest (want = false).
static func _tris_of(arr: Array, bi: int, want: bool, need := 2, also := PackedInt32Array()) -> PackedInt32Array:
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
	var bones = arr[Mesh.ARRAY_BONES]
	var wts = arr[Mesh.ARRAY_WEIGHTS]
	var n: int = (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	if bones == null or wts == null: return idx
	var per: int = (bones as Array).size() / maxi(n, 1) if bones is Array else (bones.size() / maxi(n, 1))
	var on := PackedByteArray()
	on.resize(n)
	for v in n:
		var w := 0.0
		for k in per:
			var bk := int(bones[v * per + k])
			if bk == bi or (not also.is_empty() and also.has(bk)): w += float(wts[v * per + k])
		on[v] = 1 if w > 0.5 else 0
	var out := PackedInt32Array()
	for t in range(0, idx.size(), 3):
		var c := int(on[idx[t]]) + int(on[idx[t + 1]]) + int(on[idx[t + 2]])
		if (c >= need) == want:
			out.append(idx[t]); out.append(idx[t + 1]); out.append(idx[t + 2])
	return out

## Climbing stairs, made from the walk (there is no stair clip): every knee lifts higher (the thigh
## swings forward further, the knee bends deeper — never past straight) and the hips bob more with
## each step up. A `climb.glb` dropped into assets/anims takes over (it is loaded like any clip).
func _climb_anim(walk: Animation) -> Animation:
	var out := walk.duplicate(true) as Animation
	out.loop_mode = Animation.LOOP_LINEAR
	for t in out.get_track_count():
		var p := str(out.track_get_path(t))
		var bone := p.get_slice(":", p.get_slice_count(":") - 1)
		var ty := out.track_get_type(t)
		var n := out.track_get_key_count(t)
		if ty == Animation.TYPE_POSITION_3D and bone == "mixamorig_Hips" and n > 0:
			var mean := Vector3.ZERO
			for k in n: mean += out.track_get_key_value(t, k)
			mean /= float(n)
			for k in n:
				var v: Vector3 = out.track_get_key_value(t, k)
				out.track_set_key_value(t, k, mean + (v - mean) * 1.6)
			continue
		if ty != Animation.TYPE_ROTATION_3D or n == 0: continue
		var gain := 0.0
		if bone.ends_with("UpLeg"): gain = 1.55
		elif bone.ends_with("Leg") and not bone.ends_with("UpLeg"): gain = 1.7
		if gain == 0.0: continue
		var bi := skeleton.find_bone(bone)
		var rest := skeleton.get_bone_rest(bi).basis.get_rotation_quaternion() if bi >= 0 else Quaternion.IDENTITY
		var ref: Quaternion
		if bone.ends_with("UpLeg"): # the thigh swings both ways about its average
			var acc := Vector4.ZERO
			var first: Quaternion = out.track_get_key_value(t, 0)
			for k in n:
				var q: Quaternion = out.track_get_key_value(t, k)
				if q.dot(first) < 0.0: q = -q
				acc += Vector4(q.x, q.y, q.z, q.w)
			ref = Quaternion(acc.x, acc.y, acc.z, acc.w).normalized()
		else: # the knee bends one way: from its straightest moment
			var best := INF
			ref = out.track_get_key_value(t, 0)
			for k in n:
				var q: Quaternion = out.track_get_key_value(t, k)
				var a := (rest.inverse() * q).get_angle()
				if a < best:
					best = a
					ref = q
		for k in n:
			var q: Quaternion = out.track_get_key_value(t, k)
			var d := ref.inverse() * q
			var ang := d.get_angle()
			if ang > PI: ang -= TAU
			if absf(ang) < 0.0001: continue
			out.track_set_key_value(t, k, (ref * Quaternion(d.get_axis(), ang * gain)).normalized())
	return out

# ---------------- hand-posed emotes ----------------
## The Mixamo rest pose these characters carry is a T-pose in a Z-down skeleton space:
## up is -Z, the character faces +Y, the right arm lies along -X. (tools/bones.tscn prints it.)
const UP := Vector3(0, 0, -1)
const FWD := Vector3(0, 1, 0)
const R_LIFT := Vector3(0, -1, 0)  # turning the RIGHT arm about this raises it
const L_LIFT := Vector3(0, 1, 0)   # and this one raises the LEFT arm
const R_AXIS := Vector3(-1, 0, 0)  # along the right arm: spinning it rolls the hand
const KNEE := Vector3(1, 0, 0)     # bends a knee backwards

static func _w(axis: Vector3, angle: float) -> Quaternion:
	return Quaternion(axis.normalized(), angle)

## Where a bone should point during an emote, in skeleton space (identity = leave it at rest).
## Arms must always be posed: at rest they stick straight out in a T.
func _emote_world(a: String, bone: String, ph: float) -> Quaternion:
	var side := Vector3(1, 0, 0) # lean forward / back, nod
	match a:
		"wave":
			# a big friendly wave: up on the toes, the whole arm swinging from the shoulder, the
			# body leaning into it, the other hand on the hip
			var swing := sin(ph * TAU * 3.0)
			var slow := sin(ph * TAU)
			match bone:
				"mixamorig_Hips": return _w(FWD, 0.05 * slow)
				"mixamorig_Spine": return _w(FWD, -0.06 - 0.03 * slow)
				"mixamorig_Spine1": return _w(UP, -0.1) * _w(FWD, -0.05)
				"mixamorig_Spine2": return _w(FWD, -0.04 * swing)
				"mixamorig_Neck": return _w(FWD, 0.06)
				"mixamorig_Head": return _w(FWD, 0.1 + 0.06 * swing) * _w(side, -0.06)
				"mixamorig_RightShoulder": return _w(R_LIFT, 0.1)
				"mixamorig_RightArm": return _w(UP, -0.1) * _w(R_LIFT, 1.25 + 0.08 * swing)    # elbow out at the shoulder
				"mixamorig_RightForeArm": return _w(R_LIFT, 0.55 + 0.5 * swing)               # the forearm swings side to side
				"mixamorig_RightHand": return _w(R_LIFT, 0.25 * swing)
				"mixamorig_LeftArm": return _w(L_LIFT, -0.85)                          # hand on the hip
				"mixamorig_LeftForeArm": return _w(L_LIFT, -1.45)
				"mixamorig_RightUpLeg": return _w(R_AXIS, 0.05 * maxf(slow, 0.0))
				"mixamorig_LeftUpLeg": return _w(R_AXIS, 0.05 * maxf(-slow, 0.0))
		"clap":
			# four claps to the loop, over the head on the last two, bouncing on the knees
			var beat := absf(sin(ph * TAU * 2.0))
			var open := 0.34 * (1.0 - beat)
			var high: float = clampf((ph - 0.42) * 6.0, 0.0, 1.0) * clampf((0.98 - ph) * 12.0, 0.0, 1.0)
			var turn := sin(ph * TAU)
			match bone:
				"mixamorig_Hips": return _w(UP, 0.12 * turn)
				"mixamorig_Spine": return _w(side, 0.05 * beat)
				"mixamorig_Spine1": return _w(UP, 0.1 * turn) * _w(side, 0.05 * beat - 0.1 * high)
				"mixamorig_Head": return _w(side, 0.1 * beat - 0.12 * high) * _w(FWD, 0.06 * turn)
				"mixamorig_RightArm": return _w(UP, 1.15 - open * 0.4) * _w(R_LIFT, -0.45 + 1.55 * high)
				"mixamorig_LeftArm": return _w(UP, -1.15 + open * 0.4) * _w(L_LIFT, -0.45 + 1.55 * high)
				"mixamorig_RightForeArm": return _w(UP, 1.5 - open - 0.55 * high)
				"mixamorig_LeftForeArm": return _w(UP, -1.5 + open + 0.55 * high)
				"mixamorig_RightUpLeg": return _w(KNEE, -0.12 * beat)
				"mixamorig_LeftUpLeg": return _w(KNEE, -0.12 * beat)
				"mixamorig_RightLeg": return _w(KNEE, 0.24 * beat)
				"mixamorig_LeftLeg": return _w(KNEE, 0.24 * beat)
		"dance":
			# two moves to the loop, blended: hands in the air with the hips swinging, then the
			# arms rolling in front of the chest while the feet step; the head keeps the beat
			var sway := sin(ph * TAU * 2.0)
			var beat2 := sin(ph * TAU * 4.0)
			var mix: float = 0.5 - 0.5 * cos(ph * TAU)      # 0 at the ends of the loop, 1 in the middle
			mix = mix * mix * (3.0 - 2.0 * mix)
			var step := sin(ph * TAU * 4.0)
			match bone:
				"mixamorig_Hips": return _w(UP, 0.3 * sway) * _w(FWD, 0.13 * sway)
				"mixamorig_Spine": return _w(FWD, -0.08 * sway)
				"mixamorig_Spine1": return _w(UP, -0.2 * sway) * _w(side, 0.06 * mix)
				"mixamorig_Spine2": return _w(FWD, -0.1 * sway) * _w(UP, -0.1 * sway)
				"mixamorig_Neck": return _w(side, 0.05 * beat2)
				"mixamorig_Head": return _w(FWD, 0.14 * sway) * _w(side, 0.1 * beat2)
				"mixamorig_RightShoulder": return _w(R_LIFT, 0.15 * (1.0 - mix))
				"mixamorig_LeftShoulder": return _w(L_LIFT, 0.15 * (1.0 - mix))
				"mixamorig_RightArm":
					return (_w(UP, 0.12) * _w(R_LIFT, 1.55 + 0.34 * sway)).slerp(_w(UP, 1.0 + 0.14 * beat2) * _w(R_LIFT, -0.2 + 0.26 * step), mix)
				"mixamorig_LeftArm":
					return (_w(UP, -0.12) * _w(L_LIFT, 1.55 - 0.34 * sway)).slerp(_w(UP, -1.0 + 0.14 * beat2) * _w(L_LIFT, -0.2 - 0.26 * step), mix)
				"mixamorig_RightForeArm":
					return _w(R_LIFT, 0.6 + 0.4 * beat2).slerp(_w(UP, 1.35 + 0.3 * step), mix)
				"mixamorig_LeftForeArm":
					return _w(L_LIFT, 0.6 - 0.4 * beat2).slerp(_w(UP, -1.35 + 0.3 * step), mix)
				"mixamorig_RightHand": return _w(R_AXIS, 0.3 * beat2)
				"mixamorig_LeftHand": return _w(R_AXIS, -0.3 * beat2)
				"mixamorig_RightUpLeg": return _w(KNEE, -0.34 * maxf(step, 0.0))
				"mixamorig_LeftUpLeg": return _w(KNEE, -0.34 * maxf(-step, 0.0))
				"mixamorig_RightLeg": return _w(KNEE, 0.62 * maxf(step, 0.0))
				"mixamorig_LeftLeg": return _w(KNEE, 0.62 * maxf(-step, 0.0))
		"slump":
			# knocked out in the car's passenger seat: reclined against the seat back, knees up in
			# the footwell, hands fallen in the lap, the head dropped onto one shoulder; only the
			# breath moves. (Checked offline on every character: at most 0.81 m from the hips to the
			# top of the head; at NFCar.VICTIM_SCALE 0.72 with the hips at 0.95 m that is 1.53 m,
			# under the 1.645 m headliner, and the feet stay on the floor.)
			var br := sin(ph * TAU)
			match bone:
				"mixamorig_Hips": return _w(side, -0.42)
				"mixamorig_Spine": return _w(side, -0.04 + 0.02 * br)
				"mixamorig_Spine1": return _w(side, 0.02)
				"mixamorig_Spine2": return _w(side, 0.06) * _w(FWD, 0.06)
				"mixamorig_Neck": return _w(side, 0.40) * _w(FWD, 0.18)
				"mixamorig_Head": return _w(side, 0.50) * _w(FWD, 0.50)
				"mixamorig_RightShoulder": return _w(R_LIFT, -0.10)
				"mixamorig_LeftShoulder": return _w(L_LIFT, -0.10)
				"mixamorig_RightArm": return _w(UP, 0.45) * _w(R_LIFT, -1.25)
				"mixamorig_LeftArm": return _w(UP, -0.45) * _w(L_LIFT, -1.25)
				"mixamorig_RightForeArm": return _w(UP, 0.80)
				"mixamorig_LeftForeArm": return _w(UP, -0.80)
				"mixamorig_RightUpLeg": return _w(KNEE, -1.30) * _w(FWD, -0.14)
				"mixamorig_LeftUpLeg": return _w(KNEE, -1.30) * _w(FWD, 0.14)
				"mixamorig_RightLeg": return _w(KNEE, 1.75)
				"mixamorig_LeftLeg": return _w(KNEE, 1.75)
		"float":
			# the Violet Wraith (killer4) never walks: she hangs in the air, leaning in, both clawed
			# hands reaching out in front of her, the legs trailing slack under the rags, swaying
			var sw := sin(ph * TAU)
			var sw2 := sin(ph * TAU * 2.0 + 1.1)
			match bone:
				"mixamorig_Hips": return _w(side, 0.10 + 0.03 * sw)
				"mixamorig_Spine": return _w(side, 0.08)
				"mixamorig_Spine1": return _w(side, 0.06) * _w(UP, 0.04 * sw)
				"mixamorig_Spine2": return _w(side, 0.05)
				"mixamorig_Neck": return _w(side, -0.05)
				"mixamorig_Head": return _w(side, -0.08 + 0.04 * sw2)
				"mixamorig_RightShoulder": return _w(R_LIFT, 0.08)
				"mixamorig_LeftShoulder": return _w(L_LIFT, 0.08)
				"mixamorig_RightArm": return _w(UP, 1.3 + 0.06 * sw2) * _w(R_LIFT, -0.12 + 0.05 * sw)
				"mixamorig_LeftArm": return _w(UP, -1.3 - 0.06 * sw2) * _w(L_LIFT, -0.12 - 0.05 * sw)
				"mixamorig_RightForeArm": return _w(UP, 0.22 + 0.05 * sw)
				"mixamorig_LeftForeArm": return _w(UP, -0.22 - 0.05 * sw)
				"mixamorig_RightHand": return _w(R_LIFT, -0.25)
				"mixamorig_LeftHand": return _w(L_LIFT, -0.25)
				"mixamorig_RightUpLeg": return _w(KNEE, -0.18 - 0.05 * sw) * _w(FWD, -0.05)
				"mixamorig_LeftUpLeg": return _w(KNEE, -0.12 + 0.05 * sw) * _w(FWD, 0.05)
				"mixamorig_RightLeg": return _w(KNEE, 0.35)
				"mixamorig_LeftLeg": return _w(KNEE, 0.3)
				"mixamorig_RightFoot": return _w(KNEE, -0.5)
				"mixamorig_LeftFoot": return _w(KNEE, -0.5)
		"impaled":
			# hung on the hook through the chest (scripts/hook_pose.gd lifts them onto it and puts the
			# hands round the point): slumped a little forward round it, the head hanging, the legs
			# loose with the toes down, the whole body turning slowly on the hook
			var sw := sin(ph * TAU)
			var sw2 := sin(ph * TAU * 2.0 + 0.7)
			match bone:
				"mixamorig_Hips": return _w(UP, 0.05 * sw)
				"mixamorig_Spine": return _w(side, 0.10)
				"mixamorig_Spine1": return _w(side, 0.08)
				"mixamorig_Spine2": return _w(side, 0.06)
				"mixamorig_Neck": return _w(side, 0.3)
				"mixamorig_Head": return _w(side, 0.38 + 0.05 * sw2) * _w(FWD, 0.18 + 0.06 * sw)
				"mixamorig_RightArm": return _w(UP, 0.6) * _w(R_LIFT, -0.6)
				"mixamorig_LeftArm": return _w(UP, -0.6) * _w(L_LIFT, -0.6)
				"mixamorig_RightForeArm": return _w(UP, 1.2)
				"mixamorig_LeftForeArm": return _w(UP, -1.2)
				"mixamorig_RightUpLeg": return _w(KNEE, -0.38 - 0.06 * sw) * _w(FWD, -0.14)
				"mixamorig_LeftUpLeg": return _w(KNEE, -0.22 + 0.06 * sw) * _w(FWD, 0.12)
				"mixamorig_RightLeg": return _w(KNEE, 0.75 + 0.08 * sw2)
				"mixamorig_LeftLeg": return _w(KNEE, 0.55 - 0.08 * sw2)
		"impaled_kick":
			# fighting the hook: legs kicking one after the other, the body twisting and arching back,
			# the head up with the effort (the hands pull at the point: hook_pose.gd)
			var k := sin(ph * TAU)
			var k2 := sin(ph * TAU + PI)
			match bone:
				"mixamorig_Hips": return _w(UP, 0.18 * k)
				"mixamorig_Spine": return _w(side, -0.06) * _w(UP, -0.08 * k)
				"mixamorig_Spine1": return _w(side, -0.04)
				"mixamorig_Spine2": return _w(side, 0.02)
				"mixamorig_Neck": return _w(side, -0.05)
				"mixamorig_Head": return _w(side, -0.12 + 0.08 * k) * _w(FWD, 0.1 * k2)
				"mixamorig_RightArm": return _w(UP, 0.6) * _w(R_LIFT, -0.5)
				"mixamorig_LeftArm": return _w(UP, -0.6) * _w(L_LIFT, -0.5)
				"mixamorig_RightForeArm": return _w(UP, 1.3)
				"mixamorig_LeftForeArm": return _w(UP, -1.3)
				"mixamorig_RightUpLeg": return _w(KNEE, -0.3 - 0.9 * maxf(k, 0.0)) * _w(FWD, -0.12)
				"mixamorig_LeftUpLeg": return _w(KNEE, -0.3 - 0.9 * maxf(k2, 0.0)) * _w(FWD, 0.12)
				"mixamorig_RightLeg": return _w(KNEE, 0.4 + 1.3 * maxf(k, 0.0))
				"mixamorig_LeftLeg": return _w(KNEE, 0.4 + 1.3 * maxf(k2, 0.0))
		"draped":
			# over the killer's shoulder (scripts/carry_pose.gd turns the whole body): folded at the
			# hips, the back bent down, the head and the arms hanging, knees a little bent; everything
			# loose swings slowly with her steps
			var sw := sin(ph * TAU)
			var sw2 := sin(ph * TAU + 1.3)
			match bone:
				"mixamorig_Spine": return _w(side, 0.5)
				"mixamorig_Spine1": return _w(side, 0.5 + 0.03 * sw)
				"mixamorig_Spine2": return _w(side, 0.38)
				"mixamorig_Neck": return _w(side, 0.25)
				"mixamorig_Head": return _w(side, 0.25 + 0.06 * sw2) * _w(FWD, 0.08 * sw)
				"mixamorig_RightShoulder": return _w(R_LIFT, 0.2)
				"mixamorig_LeftShoulder": return _w(L_LIFT, 0.2)
				"mixamorig_RightArm": return _w(UP, 0.2 + 0.08 * sw) * _w(R_LIFT, 1.3 + 0.1 * sw2)
				"mixamorig_LeftArm": return _w(UP, -0.2 + 0.08 * sw) * _w(L_LIFT, 1.3 - 0.1 * sw2)
				"mixamorig_RightForeArm": return _w(UP, 0.25 + 0.1 * sw2)
				"mixamorig_LeftForeArm": return _w(UP, -0.25 - 0.1 * sw2)
				"mixamorig_RightUpLeg": return _w(KNEE, -1.2 - 0.05 * sw) * _w(FWD, -0.06)
				"mixamorig_LeftUpLeg": return _w(KNEE, -1.2 + 0.05 * sw) * _w(FWD, 0.06)
				"mixamorig_RightLeg": return _w(KNEE, 0.5 + 0.08 * sw2)
				"mixamorig_LeftLeg": return _w(KNEE, 0.5 - 0.08 * sw2)
		"drive":
			# the killer at the wheel: sitting up against the reclined seat back, the head level, knees
			# toward the pedals. The arms are only a starting point: NFReach puts the hands on the rim.
			var br := sin(ph * TAU)
			match bone:
				# (leaning in toward the wheel: at 0.72 her arms are only ~40 cm long)
				"mixamorig_Hips": return _w(side, -0.04)
				"mixamorig_Spine": return _w(side, 0.08 + 0.01 * br)
				"mixamorig_Spine1": return _w(side, 0.10)
				"mixamorig_Spine2": return _w(side, 0.12)
				"mixamorig_Neck": return _w(side, -0.12)
				"mixamorig_Head": return _w(side, -0.12)
				"mixamorig_RightArm": return _w(UP, 0.45) * _w(R_LIFT, -1.1)
				"mixamorig_LeftArm": return _w(UP, -0.45) * _w(L_LIFT, -1.1)
				"mixamorig_RightForeArm": return _w(UP, 0.9)
				"mixamorig_LeftForeArm": return _w(UP, -0.9)
				"mixamorig_RightUpLeg": return _w(KNEE, -1.22) * _w(FWD, -0.08)
				"mixamorig_LeftUpLeg": return _w(KNEE, -1.22) * _w(FWD, 0.08)
				"mixamorig_RightLeg": return _w(KNEE, 1.15)
				"mixamorig_LeftLeg": return _w(KNEE, 1.15)
	return Quaternion.IDENTITY

## Bake an emote into a looping Animation on this character's skeleton.
func _emote_anim(a: String, skel_path: String, char_rest: Vector3) -> Animation:
	var out := Animation.new()
	out.length = EMOTES[a]
	out.loop_mode = Animation.LOOP_LINEAR
	var steps := 48
	for bone in EMOTE_BONES:
		var bi := skeleton.find_bone(bone)
		if bi < 0: continue
		var rest := skeleton.get_bone_rest(bi)
		var rest_q := rest.basis.get_rotation_quaternion()
		# a rotation written in model space becomes a local one by conjugating with the bone's global rest
		var gq := skeleton.get_bone_global_rest(bi).basis.get_rotation_quaternion()
		var gq_inv := gq.inverse()
		var keys := []
		var moves := false
		for k in steps + 1:
			var w := _emote_world(a, bone, float(k) / steps)
			if not w.is_equal_approx(Quaternion.IDENTITY): moves = true
			keys.append(rest_q * (gq_inv * w * gq))
		if not moves: continue
		var tr := out.add_track(Animation.TYPE_ROTATION_3D)
		out.track_set_path(tr, NodePath("%s:%s" % [skel_path, bone]))
		for k in steps + 1:
			out.rotation_track_insert_key(tr, out.length * float(k) / steps, keys[k])
	# the hop: in hips local space z is the vertical axis and -z is up
	var dip := {"dance": [3.0, 4.0], "clap": [0.0, 1.0], "wave": [1.2, 3.0], "slump": [0.0, 1.0], "drive": [0.0, 1.0], "draped": [0.0, 1.0], "impaled": [0.0, 1.0], "impaled_kick": [0.0, 1.0], "float": [0.0, 1.0]}
	if float(dip[a][0]) > 0.0:
		var tr := out.add_track(Animation.TYPE_POSITION_3D)
		out.track_set_path(tr, NodePath("%s:mixamorig_Hips" % skel_path))
		for k in steps + 1:
			var ph := float(k) / steps
			out.position_track_insert_key(tr, out.length * ph, char_rest + Vector3(0, 0, -float(dip[a][0]) * absf(sin(ph * PI * float(dip[a][1])))))
	return out

var reach_mod: NFReach

## Hands to two world points (wrists), elbows toward two poles, after the animation; `hide_head`
## for the driver's own first-person view from the seat. Called every frame while driving.
func reach(left: Vector3, right: Vector3, left_pole: Vector3, right_pole: Vector3, hide_head := false) -> void:
	if skeleton == null: return
	if reach_mod == null:
		reach_mod = NFReach.new()
		reach_mod.name = "Reach"
		skeleton.add_child(reach_mod)
	reach_mod.engaged = true
	reach_mod.targets = [left, right]
	reach_mod.poles = [left_pole, right_pole]
	reach_mod.hide_head = hide_head

func reach_clear() -> void:
	if reach_mod:
		reach_mod.engaged = false
		reach_mod.use = [true, true]
		reach_mod.grip = [0.0, 0.0]
		reach_mod.aims = [Vector3.ZERO, Vector3.ZERO]

## The gun hold: one or both arms to their targets, the hands turned along `aim_l` / `aim_r`.
## Close the hands (0 open .. 1 a fist) round what they hold, after reach_arms(). The fist is the
## attack clip's own clenched hand, taken once per character.
func grip(left: float, right: float) -> void:
	if reach_mod == null: return
	if reach_mod.fist.is_empty(): reach_mod.fist = fist()
	reach_mod.grip = [left, right]

var _fist := {}
func fist() -> Dictionary:
	if not _fist.is_empty() or skeleton == null or not player.has_animation("attack"): return _fist
	var a := player.get_animation("attack")
	var idx := -1
	var tracks := {}
	for t in a.get_track_count():
		if a.track_get_type(t) != Animation.TYPE_ROTATION_3D: continue
		var p := str(a.track_get_path(t))
		var bone := p.get_slice(":", p.get_slice_count(":") - 1)
		var b := skeleton.find_bone(bone)
		if b < 0 or not (bone.contains("Hand") and (bone.contains("Thumb") or bone.contains("Index") or bone.contains("Middle") or bone.contains("Ring") or bone.contains("Pinky"))): continue
		tracks[b] = t
		if bone == "mixamorig_RightHandIndex2": idx = t
	if idx < 0: return _fist
	# the moment the index finger is bent furthest: that is the fist
	var best := 0.0
	var at := 0.0
	var rest := skeleton.get_bone_rest(skeleton.find_bone("mixamorig_RightHandIndex2")).basis.get_rotation_quaternion()
	for k in 24:
		var time := a.length * k / 24.0
		var ang := (rest.inverse() * a.rotation_track_interpolate(idx, time)).get_angle()
		if ang > best:
			best = ang
			at = time
	for b in tracks: _fist[b] = a.rotation_track_interpolate(tracks[b], at)
	return _fist

func reach_arms(left: Vector3, right: Vector3, left_pole: Vector3, right_pole: Vector3, use_left: bool, aim_l: Vector3, aim_r: Vector3) -> void:
	reach(left, right, left_pole, right_pole)
	if reach_mod == null: return
	reach_mod.use = [use_left, true]
	reach_mod.aims = [aim_l, aim_r]

## Where a bone is in the world (the gun hold reads the shoulders), or the rig's origin if missing.
func bone_at(bone: String) -> Vector3:
	if skeleton == null: return global_position
	var b := skeleton.find_bone(bone)
	if b < 0: return global_position
	return skeleton.global_transform * skeleton.get_bone_global_pose(b).origin

## Is this clip actually available on this character? (false until the GLB is dropped in)
func has(anim: String) -> bool:
	return player.has_animation(anim)

## Animation throttling (the optimisation pass): a character far away or off screen does not need
## its skeleton posed sixty times a second. main.gd sets `every` per remote: 1 near and in view,
## 2 at a distance, 4 far, 6 behind the camera. The clip still runs at its own speed: the skipped
## time is handed to the next update, so nothing drifts out of step.
var anim_every := 1
var _anim_acc := 0.0
var _anim_n := 0
func set_anim_rate(every: int) -> void:
	every = maxi(every, 1)
	if every == anim_every or player == null: return
	anim_every = every
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL if every > 1 else AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_IDLE
	_anim_acc = 0.0
	_anim_n = 0

func _process(dt: float) -> void:
	if flier and model: # half a metre off the ground, rising and sinking slowly
		_fly_t += dt
		model.position.y = 0.5 + 0.12 * sin(_fly_t * 1.7)
	if anim_every <= 1 or player == null: return
	_anim_acc += dt
	_anim_n += 1
	if _anim_n >= anim_every:
		player.advance(_anim_acc)
		_anim_acc = 0.0
		_anim_n = 0

const FLOAT_OVER := ["idle", "walk", "run", "sprint", "crouchwalk", "injured", "carry", "climb", "crawl"]
func play(anim: String, speed := 1.0) -> void:
	if anim == "carried" and player.has_animation("draped"): anim = "draped" # over her shoulder now
	if flier and anim in FLOAT_OVER: # the Violet Wraith floats wherever the others would walk or run
		speed = 1.0
		anim = "float"
	if current == anim and player.speed_scale == speed: return
	if not player.has_animation(anim): return
	current = anim
	if hunch: hunch.want = 0.0 if anim in ["drive", "slump", "hang", "carried", "draped", "impaled", "impaled_kick", "dying", "crawl", "hide"] else 1.0
	player.speed_scale = speed
	player.play(anim, 0.3 if Gfx.pc else 0.2) # the PC blends a little longer: no snap between clips
