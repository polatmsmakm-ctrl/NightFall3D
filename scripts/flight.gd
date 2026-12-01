class_name NFFlight
extends Node3D
## «The Moon», stage 2: the rocket chase. Everything happens here, far above the map (FLY_O): the
## flight runs along -z from the Moon to the Earth, FLY_LEN metres (Rules.FLY_LEN), through a field of
## meteors that every phone builds the same from the room's seed and moves by the same clock (the
## rules' `fl.c`), so nothing about them is ever sent: the phone that sees its own ship touch one says so
## (`mhit`) and the meteor is gone everywhere.
## The rocket belongs to its pilot's phone (the first one aboard steers it with the stick; its position
## is the pilot's `st`), the boost to the second one aboard (a button: `boost`), her ship to the
## killer's phone. Everyone else follows the positions they are sent, a little ahead of them.

const FLY_O := Vector3(0.0, 20000.0, 0.0)
const TUBE_X := 70.0        # how far off the line a ship may stray, side to side
const TUBE_Y := 46.0        # and up and down
const CRUISE := 235.0       # the rocket without the boost (m/s; the HUD shows it as it is)
const ROCKET_MAX := 300.0   # with the boost
const KILLER_MAX := 280.0   # her ship: faster than the rocket cruising, slower than its boost
const DMG_MUL := 0.5        # a damaged engine: this much of the speed
const LIFT := 4.0           # (the meteors' timing: about when the rocket leaves the pad)
const LIFT_Z := 180.0       # metres climbed off the pad by the end of the ignition
const IGNITE := 8.0         # the ignition: held down on the pad (HOLD_DOWN s), then climbing; 12 s of startup + 8 = 20 s
const HOLD_DOWN := 3.0
const SYS_NAMES := ["Main Power", "Fuel Pumps", "Navigation", "Ignition Arm"]
const SYS_ICONS := ["bolt", "gear", "star", "nitro"]
const NAV_AHEAD := 1600.0   # the navigation screen looks this far down the line
const R_ACC := 18.0         # the rocket gathers speed this fast (m/s²): 0 to cruise in about 13 s
const R_DEC := 12.0         # its retro-thrusters: slower to shed speed than the main engines are to gain it
# ---- the flight model (the owner: "more realistic"): momentum, thrusters, fuel, mass ----
const SPOOL_UP := 0.9       # the engines take this long to come up to thrust (s)…
const SPOOL_DOWN := 0.45    # …and this long to die back
const RCS_A := 34.0         # the side thrusters: sideways push (m/s²); nothing slows the drift but them
const RCS_DAMP := 22.0      # the flight computer's stability assist: kills the drift when the stick is let go
const SIDE_MAX := 46.0      # the fastest it can slide sideways
const FUEL_BURN := 0.45     # % of the tank a second at full throttle (about 130 s at full = 58%)
const FUEL_BOOST := 0.9     # % more a second while the boost burns
const FUEL_RETRO := 0.35    # % a second while the retro-thrusters slow it
const MASS_GAIN := 0.3      # an empty tank: this much more push for the same thrust (lighter)
const G0 := 9.81
const WOBBLE_DECAY := 1.6   # a strike's wobble dies down this fast
const K_ACC := 16.0         # her ship
const SEAT_S := 0.85        # the riders in the cabin, at this scale
const EYE_UP := 0.6         # the inside camera: this far over the seat's hips
const K_LIFT := 3.0         # and her ship's
const WASH_L := 160.0       # her ship in the rocket's exhaust: this far behind it
const WASH_R := 14.0        # and this near its line, it slows her down: she has to come alongside
const WASH_MUL := 0.82
const R_ROCKET := 3.4       # the rocket's radius (meteors, the ram) and half its length
const ROCKET_HALF := 11.0
const R_KSHIP := 3.8
const RAM_D := Rules.CATCH_D # her ship this near the rocket: caught
const VIEW := 3800.0        # meteors drawn this far ahead
const SPAN_X := 170.0       # meteors crossing the line wrap round out here
const SPAN_Y := 120.0
const BIG_R := 12.0         # a meteor this big is announced
const WARN_D := 1800.0      # this far ahead

var m: Node                 # main
var met: Array = []         # every meteor: [z, x0, y0, r, kind, speed, phase, mesh, spin, t0]
var clk := 0.0              # the flight's clock, kept smooth between snapshots
var cam: Camera3D
var rocket: Node3D          # the rocket in flight (his model, nose down the line)
var kship: Node3D           # her ship in flight
var r_loc := Vector3.ZERO   # the rocket: x, y off the line, z metres flown
var r_vel := Vector3.ZERO   # sideways, up, forward
var k_loc := Vector3(0, 0, -400)
var k_vel := Vector3.ZERO
var k_on := false           # her ship is out here
var k_t := -1.0             # seconds since she took off (her phone and every other one)
var r_sample := {}          # the last position each followed ship was sent: {p, v, t}
var k_sample := {}
var trauma := 0.0           # the flight camera's shake
var look := Vector2.ZERO    # the camera swung round by a drag
var look_idle := 0.0
var flames_r: Array = []    # the rocket's five flames
var flames_k: Array = []
var r_light: OmniLight3D
var k_light: OmniLight3D
var mm: Array = []          # one MultiMesh per rock model
var mm_base: Array = []     # [the mesh's own transform, its size]
var streaks: MultiMeshInstance3D
var streak_p: PackedVector3Array = PackedVector3Array()
var gone := {}              # meteors already hit (the rules' list, and mine on their way to it)
var sent := {}              # meteors I reported
var warned := {}            # big meteors already announced
var warn_t := 0.0           # the big-meteor alarm on screen
var warn_at := Vector3.INF  # where it is
var hit_flash := 0.0
var dmg_fx: GPUParticles3D  # sparks and smoke off a damaged engine
var k_dmg_fx: GPUParticles3D
var eng: AudioStreamPlayer
var wind: AudioStreamPlayer
var sky_set := false        # the sky is turned toward the Earth on this phone
var landed := false
var sent_land := false
var sent_kland := false # her ship reached the Earth (she wins the race)
var sent_ram := false
var pass_cd := 0.0
var r_lift := 0.0           # the rocket on the pad: how far it has risen
var k_lift_n: Node3D        # her ship rising off the pad (every phone)
var shown := false          # the flight's own camera is in use on this phone
var bot_k := false          # trial mode: the computer killer flies (this phone flies her)
var bot_wait := -1.0
var throttle := 0.0         # the pilot's lever, 0..1 of the cruise speed
var fuel := 100.0           # % in the rocket's tank (on the pilot's phone; the others see it coast)
var r_spool := 0.0          # the rocket's engines: how much of their thrust they give right now
var k_spool := 0.0
var r_acc := Vector3.ZERO   # how it is being pushed, worked out from its motion (every phone: flames, thrusters, G)
var k_acc := Vector3.ZERO
var r_prev := Vector3.ZERO
var k_prev := Vector3.ZERO
var r_wob := 0.0            # a strike's wobble (roll and yaw shaking it about), dying down
var k_wob := 0.0
var rcs: Array = []         # the rocket's side-thruster puffs: [node, direction it pushes the ship]
var gee := 0.0              # what the crew feels (G), smoothed
var lever_id := -2          # the touch on the lever (-1 the mouse, -2 none)
var inside := true          # the camera in the cabin, at my seat: first person, the default aboard
var cabin: Node3D           # the cabin inside the rocket: eight seats
var count_s := -1           # the last second of the countdown announced
var r_body: Node3D          # the rocket's own model in flight (hidden while I look from the cabin)
var pad_ext: Array = []     # the pad rocket's own model pieces (hidden while I look from the cabin on the pad)
var handed := false         # the pilot has been given the throttle after the ignition
var jolt := 0.0             # a meteor strike: the camera thrown hard, then settling
var jolt_dir := Vector2.ZERO
var danger := 0             # what the navigation computer sees: 0 clear, 1 danger ahead, 2 critical
var danger_was := 0
var threats: Array = []     # [meteor index, its place, radius, seconds away] in the tube ahead
var warn_loop: AudioStreamPlayer
var launch_snd: AudioStreamPlayer
var launch_3d: AudioStreamPlayer3D
var rumble_t := 0.0
var nav_vp: SubViewport     # the cockpit's navigation screen (the same picture as the one on the HUD)
var nav_ui: Control

func setup(main: Node, seed: int) -> void:
	m = main
	name = "Flight"
	_gen_meteors(seed)
	cam = Camera3D.new()
	cam.far = 6000.0
	cam.near = 0.2
	cam.fov = 70.0
	add_child(cam)
	rocket = _make_rocket()
	add_child(rocket)
	rocket.visible = false
	cabin = _make_shuttle() if ResourceLoader.exists(SHUTTLE + "cockpit.glb") else _make_cabin()
	rocket.add_child(cabin)
	kship = _make_kship()
	add_child(kship)
	kship.visible = false
	for name_k in ["moon_rock1", "moon_rock2"]:
		var mi := MultiMeshInstance3D.new()
		var mmesh := MultiMesh.new()
		mmesh.transform_format = MultiMesh.TRANSFORM_3D
		var mt: Array = m.world._rock_mesh(name_k) if m.world.has_method("_rock_mesh") else []
		if mt.is_empty():
			var sm := SphereMesh.new()
			sm.radius = 0.5; sm.height = 1.0
			mt = [sm, Transform3D()]
		mmesh.mesh = mt[0]
		mmesh.instance_count = 180
		mmesh.visible_instance_count = 0
		mi.multimesh = mmesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5)) # its instances are all over the line
		add_child(mi)
		mm.append(mi)
		var ab: AABB = (mt[1] as Transform3D) * (mt[0] as Mesh).get_aabb()
		mm_base.append([mt[1], maxf(ab.size.x, maxf(ab.size.y, ab.size.z))])
	_build_streaks()
	dmg_fx = _sparks()
	rocket.add_child(dmg_fx)
	dmg_fx.position = Vector3(0, 0, ROCKET_HALF - 2.0)
	k_dmg_fx = _sparks()
	kship.add_child(k_dmg_fx)
	k_dmg_fx.position = Vector3(0, 1.2, 5.0)
	warn_loop = _loop("res://assets/sfx/danger_warn.ogg", -60.0) # his: the danger-ahead alarm
	launch_snd = AudioStreamPlayer.new() # his: the launch, heard aboard
	launch_snd.bus = Aud.SFX
	launch_snd.volume_db = 2.0
	if ResourceLoader.exists("res://assets/sfx/rocket_launch.ogg"): launch_snd.stream = load("res://assets/sfx/rocket_launch.ogg")
	add_child(launch_snd)
	launch_3d = AudioStreamPlayer3D.new() # and from the pad, by anyone left on the Moon
	launch_3d.bus = Aud.SFX
	launch_3d.stream = launch_snd.stream
	launch_3d.unit_size = 40.0
	launch_3d.max_distance = 900.0
	launch_3d.max_db = 6.0
	add_child(launch_3d)
	_build_nav_screen()
	eng = _loop("res://assets/sfx/engine.ogg", -60.0)
	wind = _loop("res://assets/sfx/heli.ogg", -60.0)
	visible = true

func _loop(path: String, db: float) -> AudioStreamPlayer:
	var a := AudioStreamPlayer.new()
	a.bus = Aud.SFX
	if ResourceLoader.exists(path):
		var st = load(path)
		if st is AudioStreamOggVorbis: (st as AudioStreamOggVorbis).loop = true
		a.stream = st
	a.volume_db = db
	add_child(a)
	return a

# ---------------- the meteors ----------------
## The same field on every phone: denser, faster and bigger the nearer the Earth.
## kind 0 drifts where it is, 1 crosses the line from the side, 2 comes at you down the line,
## 3 falls across it from above.
func _gen_meteors(seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = absi(seed) * 7919 + 1969
	var z := 1500.0
	while z < Rules.FLY_LEN - 600.0:
		var f := z / Rules.FLY_LEN
		z += lerpf(95.0, 34.0, f) * rng.randf_range(0.5, 1.5)
		var w := rng.randf()
		var kind := 0
		if w < 0.2 + 0.12 * f: kind = 1
		elif w < 0.33 + 0.24 * f: kind = 2
		elif w < 0.38 + 0.3 * f: kind = 3
		var big := rng.randf() < 0.03 + 0.05 * f
		var r := rng.randf_range(BIG_R + 1.0, 26.0) if big else rng.randf_range(1.4, 3.2) * (1.0 + rng.randf() * rng.randf() * 2.4)
		var sp := 0.0
		match kind:
			1: sp = rng.randf_range(20.0, 46.0) * (1.0 + 0.6 * f) * (1.0 if rng.randf() < 0.5 else -1.0)
			2: sp = rng.randf_range(30.0, 80.0) * (1.0 + 0.5 * f)
			3: sp = rng.randf_range(16.0, 38.0) * (1.0 + 0.5 * f)
		# where the line will be when the rocket gets here, give or take: kind 2 is at z then
		var t0 := LIFT + 6.5 + z / CRUISE # (the rocket gathers speed for ~13 s, then cruises)
		met.append([z, rng.randf_range(-TUBE_X - 12.0, TUBE_X + 12.0), rng.randf_range(-TUBE_Y - 8.0, TUBE_Y + 8.0), r, kind, sp,
			rng.randf() * TAU, rng.randi() % 2, rng.randf_range(0.1, 0.9) * (1.0 if rng.randf() < 0.5 else -1.0), t0])

func meteor_count() -> int:
	return met.size()

## Where meteor i is at flight time t, in the flight's frame (x, y off the line, z metres along it),
## and how big it is drawn there (meteors wrapping round fade out at the far edges).
func meteor_at(i: int, t: float) -> Array:
	var e: Array = met[i]
	var x: float = e[1]; var y: float = e[2]; var z: float = e[0]
	var k := 1.0
	match int(e[4]):
		0:
			x += 5.0 * sin(t * 0.3 + float(e[6])); y += 4.0 * cos(t * 0.23 + float(e[6]))
		1:
			x = wrapf(x + float(e[5]) * t, -SPAN_X, SPAN_X)
			k = smoothstep(SPAN_X, SPAN_X - 30.0, absf(x))
		2:
			z += float(e[5]) * (float(e[9]) - t)
		3:
			y = wrapf(y - float(e[5]) * t, -SPAN_Y, SPAN_Y)
			k = smoothstep(SPAN_Y, SPAN_Y - 25.0, absf(y))
	return [Vector3(x, y, z), float(e[3]) * k]

static func to_world(l: Vector3) -> Vector3:
	return FLY_O + Vector3(l.x, l.y, -l.z)

static func to_flight(w: Vector3) -> Vector3:
	return Vector3(w.x - FLY_O.x, w.y - FLY_O.y, -(w.z - FLY_O.z))

static func in_space(w: Vector3) -> bool:
	return w.y > FLY_O.y - 2000.0

# ---------------- the ships ----------------
func _flame_mat(core: Color, tail: Color, s: float) -> ShaderMaterial:
	var fm := ShaderMaterial.new()
	fm.shader = load("res://shaders/flame.gdshader")
	fm.set_shader_parameter("core", core)
	fm.set_shader_parameter("tail", tail)
	fm.set_shader_parameter("seed", s)
	return fm

## A cone of fire pointing back (+z) out of a nozzle at `at`, `r` wide at the nozzle and `l` long.
func _flame(parent: Node3D, at: Vector3, r: float, l: float, mat: ShaderMaterial) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r; cm.bottom_radius = 0.04; cm.height = l; cm.radial_segments = 20; cm.rings = 1
	cm.cap_top = false; cm.cap_bottom = false
	cm.material = mat
	mi.mesh = cm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.rotation.x = -PI / 2.0 # its axis along +z: the wide top (UV.y 0) at the nozzle, the tip behind
	mi.position = at + Vector3(0, 0, l / 2.0)
	mi.set_meta("base", [at, r, l])
	parent.add_child(mi)
	return mi

## His Escape Rocket on its side, nose down the line (-z), its middle on the node.
func _make_rocket() -> Node3D:
	var n := Node3D.new()
	n.name = "Rocket"
	var ps: PackedScene = load("res://assets/props/moon_rocket_ship.glb") if ResourceLoader.exists("res://assets/props/moon_rocket_ship.glb") else null
	var body := Node3D.new()
	body.rotation.x = -PI / 2.0 # its nose (+y in the model) down the line (-z)
	n.add_child(body)
	r_body = body
	if ps:
		var mdl := ps.instantiate() as Node3D
		mdl.position = Vector3(-0.15, -13.5, 0.5) # the model's axis on the node, its middle at the node
		body.add_child(mdl)
	else:
		var cyl := MeshInstance3D.new()
		var cm := CylinderMesh.new()
		cm.top_radius = 1.9; cm.bottom_radius = 2.2; cm.height = 24.0
		cyl.mesh = cm
		body.add_child(cyl)
	# five nozzles at its foot: the core and the four boosters round it
	var tail := ROCKET_HALF + 1.6
	var fm := _flame_mat(Color(0.8, 0.9, 1.0), Color(1.0, 0.45, 0.1), 0.0)
	flames_r.append(_flame(n, Vector3(0, 0, tail), 1.5, 16.0, fm))
	for k in 4:
		var a := PI / 4.0 + k * PI / 2.0
		flames_r.append(_flame(n, Vector3(cos(a) * 2.5, sin(a) * 2.5, tail - 1.2), 0.9, 11.0, _flame_mat(Color(0.85, 0.9, 1.0), Color(1.0, 0.5, 0.12), float(k + 1))))
	r_light = OmniLight3D.new()
	r_light.light_color = Color(1.0, 0.6, 0.3)
	r_light.light_energy = 6.0
	r_light.omni_range = 45.0
	r_light.position = Vector3(0, 0, tail + 6.0)
	n.add_child(r_light)
	_build_rcs(n)
	var key := OmniLight3D.new() # a soft light on its body so it reads against the black
	key.light_color = Color(0.75, 0.82, 1.0)
	key.light_energy = 1.2
	key.omni_range = 30.0
	key.position = Vector3(6.0, 9.0, -4.0)
	n.add_child(key)
	return n

## The side thrusters: cold-gas puffs at the nose and the tail on all four sides. A jet pushes the ship
## the other way, so the ones on its left fire when it slides right.
func _build_rcs(n: Node3D) -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = Color(0.85, 0.92, 1.0, 0.0)
	mat.no_depth_test = false
	var g := Gradient.new()
	g.set_color(0, Color(1, 1, 1, 1)); g.set_color(1, Color(1, 1, 1, 0))
	var gt := GradientTexture2D.new()
	gt.gradient = g; gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5); gt.fill_to = Vector2(0.5, 0.0)
	gt.width = 64; gt.height = 64
	mat.albedo_texture = gt
	for z in [-ROCKET_HALF + 2.5, ROCKET_HALF - 2.0]:
		for d in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 1, 0), Vector3(0, -1, 0)]:
			var q := MeshInstance3D.new()
			var qm := QuadMesh.new()
			qm.size = Vector2(2.4, 2.4)
			q.mesh = qm
			q.material_override = mat.duplicate()
			q.position = Vector3(0, 0, z) - d * 2.6 # on the side away from where it pushes
			q.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			n.add_child(q)
			rcs.append([q, d])

func _rcs(dt: float) -> void:
	var lat := Vector2(r_acc.x, r_acc.y)
	for j in rcs:
		var d: Vector3 = j[1]
		var want := clampf(Vector2(d.x, d.y).dot(lat) / RCS_A, 0.0, 1.0) if rocket.visible else 0.0
		var mt: StandardMaterial3D = (j[0] as MeshInstance3D).material_override
		var a := lerpf(mt.albedo_color.a, want * randf_range(0.6, 1.0), 1.0 - exp(-18.0 * dt))
		mt.albedo_color.a = a
		(j[0] as Node3D).scale = Vector3.ONE * (0.5 + a)
		(j[0] as Node3D).position = Vector3(0, 0, (j[0] as Node3D).position.z) - d * (2.6 + a * 1.2)

## The eight seats, in the rocket's own frame (nose toward -z, up +y): four rows of two inside the core,
## where his model is widest (about 1.85 m round the axis there; the cabin is 1.55 m round, so all of
## it, seats and riders, is inside the hull). Each is where a rider's hips sit.
const CAB_R := 1.55
const CAB_FRONT := -3.4
const CAB_BACK := 3.4
const CAB_FLOOR := -0.95
const SEATS := [Vector3(-0.55, -0.42, -2.4), Vector3(0.55, -0.42, -2.4), Vector3(-0.55, -0.42, -0.8), Vector3(0.55, -0.42, -0.8),
	Vector3(-0.55, -0.42, 0.8), Vector3(0.55, -0.42, 0.8), Vector3(-0.55, -0.42, 2.4), Vector3(0.55, -0.42, 2.4)]

func _cab_mat(part: int) -> ShaderMaterial:
	var sm := ShaderMaterial.new()
	sm.shader = load("res://shaders/cabin.gdshader")
	sm.set_shader_parameter("part", part)
	sm.set_shader_parameter("radius", CAB_R)
	return sm

func _box(parent: Node3D, size: Vector3, at: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = at
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

## The cabin: a round shell with a porthole by every seat, a floor, a wide window in the front bulkhead,
## a console under it, light strips overhead and the eight seats. Built in code.
func _make_cabin() -> Node3D:
	var c := Node3D.new()
	c.name = "Cabin"
	# the shell along z: a tube, its normals inward
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SEG := 40
	var zs := [CAB_FRONT, -1.7, 0.0, 1.7, CAB_BACK]
	for i in SEG:
		var a0 := TAU * float(i) / SEG
		var a1 := TAU * float(i + 1) / SEG
		for j in zs.size() - 1:
			var p := [Vector3(cos(a0) * CAB_R, sin(a0) * CAB_R, zs[j]), Vector3(cos(a1) * CAB_R, sin(a1) * CAB_R, zs[j]),
				Vector3(cos(a1) * CAB_R, sin(a1) * CAB_R, zs[j + 1]), Vector3(cos(a0) * CAB_R, sin(a0) * CAB_R, zs[j + 1])]
			for q in [0, 1, 2, 0, 2, 3]:
				var v: Vector3 = p[q]
				st.set_normal(-Vector3(v.x, v.y, 0.0).normalized())
				st.add_vertex(v)
	var shell := MeshInstance3D.new()
	shell.mesh = st.commit()
	shell.material_override = _cab_mat(0)
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	c.add_child(shell)
	# the two bulkheads: discs (the front one has the window)
	for k in 2:
		var dz: float = CAB_FRONT if k == 0 else CAB_BACK
		var ds := SurfaceTool.new()
		ds.begin(Mesh.PRIMITIVE_TRIANGLES)
		for i in SEG:
			var a0 := TAU * float(i) / SEG
			var a1 := TAU * float(i + 1) / SEG
			for v in [Vector3(0, 0, dz), Vector3(cos(a0) * CAB_R, sin(a0) * CAB_R, dz), Vector3(cos(a1) * CAB_R, sin(a1) * CAB_R, dz)]:
				ds.set_normal(Vector3(0, 0, 1.0 if k == 0 else -1.0))
				ds.add_vertex(v)
		var disc := MeshInstance3D.new()
		disc.mesh = ds.commit()
		disc.material_override = _cab_mat(1 if k == 0 else 2)
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c.add_child(disc)
	var floor_m := StandardMaterial3D.new()
	floor_m.albedo_color = Color(0.2, 0.21, 0.23)
	floor_m.roughness = 0.8
	var half := sqrt(CAB_R * CAB_R - CAB_FLOOR * CAB_FLOOR) - 0.04
	_box(c, Vector3(half * 2.0, 0.04, CAB_BACK - CAB_FRONT - 0.04), Vector3(0, CAB_FLOOR, 0), floor_m)
	var stripe := StandardMaterial3D.new()
	stripe.albedo_color = Color(0.95, 0.55, 0.15)
	stripe.emission_enabled = true
	stripe.emission = Color(0.95, 0.5, 0.12)
	stripe.emission_energy_multiplier = 0.6
	_box(c, Vector3(0.06, 0.012, CAB_BACK - CAB_FRONT - 0.2), Vector3(0, CAB_FLOOR + 0.026, 0), stripe) # down the aisle
	# the console under the front window, its screens lit
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.2, 0.21, 0.24)
	dark.roughness = 0.4
	dark.metallic = 0.4
	_box(c, Vector3(2.1, 0.55, 0.5), Vector3(0, -0.45, CAB_FRONT + 0.27), dark, Vector3(-0.35, 0, 0))
	var scr := StandardMaterial3D.new()
	scr.albedo_color = Color(0.1, 0.5, 0.6)
	scr.emission_enabled = true
	scr.emission = Color(0.25, 0.85, 1.0)
	scr.emission_energy_multiplier = 1.4
	for x in [-0.62, 0.62]:
		_box(c, Vector3(0.42, 0.26, 0.02), Vector3(x, -0.3, CAB_FRONT + 0.47), scr, Vector3(-0.35, 0, 0))
	var nav := _box(c, Vector3(0.3, 0.4, 0.02), Vector3(0.0, -0.28, CAB_FRONT + 0.47), scr, Vector3(-0.35, 0, 0)) # the navigation screen
	nav.name = "NavScreen"
	# light strips overhead and two soft lights
	var lamp := StandardMaterial3D.new()
	lamp.albedo_color = Color(1, 1, 1)
	lamp.emission_enabled = true
	lamp.emission = Color(0.85, 0.92, 1.0)
	lamp.emission_energy_multiplier = 2.5
	for x in [-0.38, 0.38]:
		_box(c, Vector3(0.1, 0.03, CAB_BACK - CAB_FRONT - 0.6), Vector3(x, sqrt(CAB_R * CAB_R - x * x) - 0.05, 0), lamp)
	for z in [-2.4, 0.0, 2.4]:
		var ol := OmniLight3D.new()
		ol.light_color = Color(0.88, 0.92, 1.0)
		ol.light_energy = 1.5
		ol.omni_range = 3.8
		ol.position = Vector3(0, 1.0, z)
		c.add_child(ol)
	# the seats: a cushion, a reclined back, a headrest (orange), all on a pedestal; facing the nose
	var seat_m := StandardMaterial3D.new()
	seat_m.albedo_color = Color(0.3, 0.31, 0.35)
	seat_m.roughness = 0.75
	var head_m := StandardMaterial3D.new()
	head_m.albedo_color = Color(0.85, 0.38, 0.12)
	head_m.roughness = 0.6
	for sp in SEATS:
		var p: Vector3 = sp
		_box(c, Vector3(0.52, 0.1, 0.5), p + Vector3(0, -0.14, 0.02), seat_m)
		_box(c, Vector3(0.52, 0.78, 0.09), p + Vector3(0, 0.27, 0.3), seat_m, Vector3(-0.2, 0, 0))
		_box(c, Vector3(0.3, 0.2, 0.09), p + Vector3(0, 0.76, 0.4), head_m, Vector3(-0.2, 0, 0))
		_box(c, Vector3(0.2, -CAB_FLOOR + p.y - 0.19, 0.2), Vector3(p.x, (CAB_FLOOR + p.y - 0.19) / 2.0, p.z + 0.05), dark)
	return c

## The cockpit's own navigation screen: the same picture as the HUD's, drawn into a small viewport and
## shown on the console's middle screen.
func _build_nav_screen() -> void:
	nav_vp = SubViewport.new()
	nav_vp.size = Vector2i(300, 400)
	nav_vp.transparent_bg = false
	nav_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(nav_vp)
	nav_ui = Control.new()
	nav_ui.size = Vector2(300, 400)
	nav_ui.draw.connect(func() -> void: draw_nav(nav_ui, Rect2(Vector2.ZERO, Vector2(300, 400)), true))
	nav_vp.add_child(nav_ui)
	var scr := cabin.find_child("NavScreen", true, false) as MeshInstance3D
	if scr:
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = nav_vp.get_texture()
		mat.emission_enabled = true
		mat.emission_texture = nav_vp.get_texture()
		mat.emission_energy_multiplier = 1.2
		scr.material_override = mat

## Where rider k sits, as a transform for their character's root (it faces +z, so turned to the nose).
func seat_xf(k: int) -> Transform3D:
	var sp: Vector3 = seats[clampi(k, 0, seats.size() - 1)]
	var local := Transform3D(Basis(Vector3.UP, PI).scaled(Vector3.ONE * seat_s), sp - Vector3(0, NFCar.HIPS_Y * seat_s, 0))
	return cabin.global_transform * local

## Everyone aboard in their seat while the rocket is out in the flight (inside the hull, so from the
## chase camera nobody shows; from the cabin camera they do). My own character too, unless I am
## looking out of my own eyes.
func _seat_riders() -> void:
	var f := _fl()
	var on: bool = cabin.visible
	if not on: return
	var who: Array = f.who
	for k in who.size():
		var n := str(who[k])
		var nd: Node3D = null
		var rg: CharacterRig = null
		if n == m.my_name:
			rg = m.get("rig")
			if rg == null: continue
			rg.global_transform = seat_xf(k)
			rg.visible = not (inside and shown)
		elif m.remotes.has(n):
			var r = m.remotes[n]
			nd = r.node
			rg = r.rig
			if nd == null or rg == null: continue
			nd.global_transform = seat_xf(k)
			nd.visible = true
			rg.position = Vector3.ZERO
			rg.rotation = Vector3.ZERO
			if r.get("torch") != null: (r.torch as Node3D).visible = false
			if r.get("gun") != null: (r.gun as Node3D).visible = false
		else: continue
		rg.reach_clear()
		rg.play("drive")

## The shuttle's cabin from his three models (assets/props/shuttle/, baked at 400k each with his yes):
## the Command Center at the front — two pilot seats, the console and the canopy — then two of the Command
## Deck's rows of three seats, all on his deck plating, inside a round hull with ribs, portholes, pipes,
## lockers, oxygen tanks, cargo, screens and light strips. Eight seats. Built to a real cabin's size
## (it is only drawn while someone looks from inside it). Nose toward -z, floor at SH_FLOOR.
const SHUTTLE := "res://assets/props/shuttle/"
const SH_FLOOR := -1.0
const SH_R := 3.15           # the hull round the cabin's axis
const SH_AXIS := 0.5         # the axis this far over the cabin's origin
const SH_FRONT := -4.6
const SH_BACK := 3.7
const SH_COCKPIT_Z := -3.27  # his cockpit's middle (5.4 x 2.58 x 2.66 m)
const SH_DECK_Z := -0.1     # his Command Deck's middle: two rows of three seats on it (3.4 x 3.44 m)
const SH_ROWS := [-1.08, 0.8] # those two rows (the hips' z, turned to face the nose)
var seats: Array = SEATS    # where each rider's hips are (the small code-built cabin until the shuttle's is built)
var seat_s := SEAT_S
var eye_up := EYE_UP

func _prop(parent: Node3D, file: String, at: Vector3, yaw := 0.0, k := 1.0) -> Node3D:
	var ps := load(SHUTTLE + file) as PackedScene
	if ps == null: return null
	var n := ps.instantiate() as Node3D
	n.position = at
	n.rotation.y = yaw
	n.scale = Vector3.ONE * k
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		(mi as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(n)
	return n

func _mat(col: Color, rough := 0.5, metal := 0.4, glow := Color(0, 0, 0), glow_e := 0.0) -> StandardMaterial3D:
	var m2 := StandardMaterial3D.new()
	m2.albedo_color = col
	m2.roughness = rough
	m2.metallic = metal
	if glow_e > 0.0:
		m2.emission_enabled = true
		m2.emission = glow
		m2.emission_energy_multiplier = glow_e
	return m2

func _cyl(parent: Node3D, r: float, h: float, at: Vector3, rot: Vector3, mat: Material, seg := 12) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = r; cm.bottom_radius = r; cm.height = h; cm.radial_segments = seg; cm.rings = 1
	mi.mesh = cm
	mi.material_override = mat
	mi.position = at
	mi.rotation = rot
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi

func _make_shuttle() -> Node3D:
	var c := Node3D.new()
	c.name = "Cabin"
	# his deck plating: two across, three along, its top at the floor
	for ix in 2: # (his plate is 3.4 x 2.56 m: at 0.853, two across fill the floor's width, four along its length)
		for iz in 4:
			var fl := _prop(c, "floor.glb", Vector3(-1.45 + 2.9 * ix, SH_FLOOR, -3.31 + 2.18 * iz), 0.0, 2.9 / 3.4)
			if fl:
				var ab := _aabb(fl)
				fl.position.y = SH_FLOOR - (ab.end.y - fl.position.y)
	# his Command Center at the front, his rows of seats behind it (turned to face the nose)
	_prop(c, "cockpit.glb", Vector3(0, SH_FLOOR, SH_COCKPIT_Z))
	_prop(c, "seats.glb", Vector3(0, SH_FLOOR, SH_DECK_Z), PI)
	# the eight seats: the pilot's two, then each row left to right
	seats = [Vector3(-1.27, SH_FLOOR + 0.66, SH_COCKPIT_Z + 0.68), Vector3(1.27, SH_FLOOR + 0.66, SH_COCKPIT_Z + 0.68)]
	for rz in SH_ROWS:
		for x in SEAT_ROW_X: seats.append(Vector3(x, SH_FLOOR + SEAT_ROW_HIP, float(rz)))
	seat_s = 1.0
	eye_up = 0.7
	# the hull: a round shell with a porthole by each row, open at the front (the canopy looks out)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	const SEG := 48
	var zs := [SH_FRONT + 0.8, -2.0, 0.0, 2.0, SH_BACK]
	for i in SEG:
		var a0 := TAU * float(i) / SEG
		var a1 := TAU * float(i + 1) / SEG
		for j in zs.size() - 1:
			var pts := [Vector3(cos(a0) * SH_R, SH_AXIS + sin(a0) * SH_R, zs[j]), Vector3(cos(a1) * SH_R, SH_AXIS + sin(a1) * SH_R, zs[j]),
				Vector3(cos(a1) * SH_R, SH_AXIS + sin(a1) * SH_R, zs[j + 1]), Vector3(cos(a0) * SH_R, SH_AXIS + sin(a0) * SH_R, zs[j + 1])]
			for q in [0, 1, 2, 0, 2, 3]:
				var v: Vector3 = pts[q]
				st.set_normal(-Vector3(v.x, v.y - SH_AXIS, 0.0).normalized())
				st.add_vertex(v)
	var shell := MeshInstance3D.new()
	shell.mesh = st.commit()
	var sm := _cab_mat(0)
	sm.set_shader_parameter("radius", SH_R)
	sm.set_shader_parameter("row0", float(SH_ROWS[0]) + 0.1)
	sm.set_shader_parameter("pitch", float(SH_ROWS[1]) - float(SH_ROWS[0]))
	sm.set_shader_parameter("rows", 2.0)
	sm.set_shader_parameter("win_y", 0.25 - SH_AXIS)
	sm.set_shader_parameter("win_r", 0.42)
	sm.set_shader_parameter("col", Color(0.42, 0.45, 0.5))
	sm.set_shader_parameter("axis_y", SH_AXIS)
	shell.material_override = sm
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	c.add_child(shell)
	# the rear bulkhead, with a hatch, and everything a crew carries
	var metal := _mat(Color(0.24, 0.26, 0.3), 0.45, 0.6)
	var dark := _mat(Color(0.1, 0.11, 0.13), 0.5, 0.5)
	var white := _mat(Color(0.82, 0.84, 0.86), 0.4, 0.2)
	var neon := _mat(Color(0.1, 0.45, 0.9), 0.3, 0.1, Color(0.2, 0.6, 1.0), 2.6)
	var amber := _mat(Color(0.9, 0.5, 0.1), 0.3, 0.1, Color(1.0, 0.55, 0.15), 2.2)
	var red := _mat(Color(0.75, 0.08, 0.06), 0.35, 0.3)
	var disc := CylinderMesh.new()
	disc.top_radius = SH_R; disc.bottom_radius = SH_R; disc.height = 0.12; disc.radial_segments = 48
	var bh := MeshInstance3D.new()
	bh.mesh = disc
	bh.material_override = metal
	bh.rotation.x = PI / 2.0
	bh.position = Vector3(0, SH_AXIS, SH_BACK)
	c.add_child(bh)
	_box(c, Vector3(1.4, 2.2, 0.1), Vector3(0, SH_FLOOR + 1.1, SH_BACK - 0.08), dark) # the hatch
	_box(c, Vector3(1.55, 0.06, 0.12), Vector3(0, SH_FLOOR + 2.24, SH_BACK - 0.1), neon)
	for sx in [-1.0, 1.0]:
		_box(c, Vector3(0.06, 2.2, 0.12), Vector3(sx * 0.76, SH_FLOOR + 1.1, SH_BACK - 0.1), neon)
		_cyl(c, 0.06, 0.5, Vector3(sx * 0.5, SH_FLOOR + 1.05, SH_BACK - 0.2), Vector3(0, 0, PI / 2.0), metal) # the wheel's spokes
	# lockers either side of the hatch, lit along their edges
	for sx in [-1.0, 1.0]:
		for k in 2:
			var lx: float = sx * (1.25 + 0.62 * k)
			_box(c, Vector3(0.58, 1.9, 0.5), Vector3(lx, SH_FLOOR + 0.95, SH_BACK - 0.3), metal)
			_box(c, Vector3(0.04, 1.8, 0.02), Vector3(lx - sx * 0.26, SH_FLOOR + 0.95, SH_BACK - 0.56), neon)
			_box(c, Vector3(0.3, 0.06, 0.02), Vector3(lx, SH_FLOOR + 1.5, SH_BACK - 0.56), amber)
	# oxygen tanks racked on the walls behind the second row
	for sx in [-1.0, 1.0]:
		for k in 3:
			_cyl(c, 0.13, 1.1, Vector3(sx * 2.3, SH_FLOOR + 0.7, 2.0 + k * 0.32), Vector3.ZERO, white, 16)
			_cyl(c, 0.05, 0.12, Vector3(sx * 2.3, SH_FLOOR + 1.31, 2.0 + k * 0.32), Vector3.ZERO, red, 8)
		_box(c, Vector3(0.08, 0.06, 1.1), Vector3(sx * 2.45, SH_FLOOR + 1.0, 2.32), metal)
	# cargo strapped down in the corners behind the rows
	for sx in [-1.0, 1.0]:
		_box(c, Vector3(0.9, 0.55, 0.7), Vector3(sx * 1.35, SH_FLOOR + 0.28, 2.75), _mat(Color(0.32, 0.34, 0.3), 0.7, 0.2))
		_box(c, Vector3(0.92, 0.05, 0.72), Vector3(sx * 1.35, SH_FLOOR + 0.42, 2.75), amber)
		_box(c, Vector3(0.6, 0.4, 0.55), Vector3(sx * 1.35, SH_FLOOR + 0.76, 2.75), white)
	# ribs round the hull, a pair of pipes along each side, handrails and light strips overhead
	for k in 6:
		var rz := SH_FRONT + 1.4 + k * 1.3
		var tor := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = SH_R - 0.14; tm.outer_radius = SH_R + 0.02; tm.rings = 48; tm.ring_segments = 8
		tor.mesh = tm
		tor.material_override = metal
		tor.rotation.x = PI / 2.0
		tor.position = Vector3(0, SH_AXIS, rz)
		tor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		c.add_child(tor)
		for sx in [-1.0, 1.0]: # a small lit panel on each rib, at shoulder height
			var a := deg_to_rad(18.0)
			_box(c, Vector3(0.05, 0.18, 0.3), Vector3(sx * (SH_R - 0.17) * cos(a), SH_AXIS + (SH_R - 0.17) * sin(a), rz), neon if k % 2 == 0 else amber)
	var plen := SH_BACK - SH_FRONT - 1.4
	for sx in [-1.0, 1.0]:
		for k in 2:
			var a := deg_to_rad(42.0 + 9.0 * k)
			_cyl(c, 0.055, plen, Vector3(sx * (SH_R - 0.2) * cos(a), SH_AXIS + (SH_R - 0.2) * sin(a), (SH_FRONT + SH_BACK) / 2.0 + 0.7), Vector3(PI / 2.0, 0, 0), white if k == 0 else _mat(Color(0.7, 0.55, 0.15), 0.4, 0.6), 10)
		_cyl(c, 0.03, plen, Vector3(sx * 0.7, SH_AXIS + SH_R - 0.55, (SH_FRONT + SH_BACK) / 2.0 + 0.7), Vector3(PI / 2.0, 0, 0), metal, 8) # handrails
		_box(c, Vector3(0.14, 0.03, plen), Vector3(sx * 0.32, SH_AXIS + SH_R - 0.2, (SH_FRONT + SH_BACK) / 2.0 + 0.7), _mat(Color(1, 1, 1), 0.2, 0.0, Color(0.82, 0.9, 1.0), 3.0))
	# screens on the walls beside each row: the flight data, glowing
	var scr := _mat(Color(0.05, 0.25, 0.35), 0.2, 0.0, Color(0.25, 0.85, 1.0), 1.6)
	for rz in SH_ROWS:
		for sx in [-1.0, 1.0]:
			var a := deg_to_rad(-8.0)
			var w := MeshInstance3D.new()
			var qm := QuadMesh.new()
			qm.size = Vector2(0.9, 0.5)
			w.mesh = qm
			w.material_override = scr
			w.position = Vector3(sx * (SH_R - 0.25) * cos(a), SH_AXIS + (SH_R - 0.25) * sin(a), float(rz) - 0.55)
			w.rotation.y = -sx * PI / 2.0
			c.add_child(w)
	# a fire extinguisher by the hatch and a first-aid case
	_cyl(c, 0.08, 0.5, Vector3(-0.95, SH_FLOOR + 0.6, SH_BACK - 0.2), Vector3.ZERO, red, 12)
	_box(c, Vector3(0.4, 0.3, 0.12), Vector3(0.98, SH_FLOOR + 1.45, SH_BACK - 0.16), white)
	_box(c, Vector3(0.18, 0.05, 0.02), Vector3(0.98, SH_FLOOR + 1.45, SH_BACK - 0.23), red)
	_box(c, Vector3(0.05, 0.18, 0.02), Vector3(0.98, SH_FLOOR + 1.45, SH_BACK - 0.23), red)
	# the aisle's floor lights
	_box(c, Vector3(2.2, 0.015, 0.05), Vector3(0, SH_FLOOR + 0.02, SH_DECK_Z + 1.9), neon) # the deck's edge, lit
	_box(c, Vector3(0.05, 0.015, SH_BACK - 1.9), Vector3(-0.5, SH_FLOOR + 0.02, (SH_BACK + 1.9) / 2.0), neon)
	_box(c, Vector3(0.05, 0.015, SH_BACK - 1.9), Vector3(0.5, SH_FLOOR + 0.02, (SH_BACK + 1.9) / 2.0), neon)
	# the navigation screen: on the console between the two pilots
	var nav := MeshInstance3D.new()
	var nq := QuadMesh.new()
	nq.size = Vector2(0.62, 0.82)
	nav.mesh = nq
	nav.name = "NavScreen"
	nav.position = Vector3(0.0, SH_FLOOR + NAV_AT.y, SH_COCKPIT_Z + NAV_AT.z)
	nav.rotation.x = -NAV_TILT
	c.add_child(nav)
	# light: cool overhead, warm and blue from the panels
	for z in [-3.0, -0.4, 2.4]:
		var ol := OmniLight3D.new()
		ol.light_color = Color(0.82, 0.88, 1.0)
		ol.light_energy = 1.4
		ol.omni_range = 5.0
		ol.position = Vector3(0, SH_AXIS + 1.6, z)
		c.add_child(ol)
	var console_glow := OmniLight3D.new()
	console_glow.light_color = Color(0.3, 0.65, 1.0)
	console_glow.light_energy = 1.2
	console_glow.omni_range = 3.0
	console_glow.position = Vector3(0, SH_FLOOR + 1.3, SH_COCKPIT_Z - 0.3)
	c.add_child(console_glow)
	return c

func _aabb(n: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for mi in n.find_children("*", "MeshInstance3D", true, false):
		var m3 := mi as MeshInstance3D
		var t := Transform3D()
		var up: Node = m3
		while up != null and up != n:
			t = (up as Node3D).transform * t
			up = up.get_parent()
		var b: AABB = (n.transform * t) * m3.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out

## His Command Deck's row of three (measured on the bake): where each seat's hips sit, turned to face
## the nose, from the row's middle.
const SEAT_ROW_X := [-0.95, 0.05, 1.05] # (his seats sit at -1.05, -0.05, 0.95 facing +z; turned round, x flips)
const SEAT_ROW_HIP := 0.58
const NAV_AT := Vector3(0, 1.05, -0.55) # the navigation screen on his console (from the cockpit's floor and middle)
const NAV_TILT := 0.45

## His spaceship for her, nose down the line, two blue engines.
func _make_kship() -> Node3D:
	var n := Node3D.new()
	n.name = "KillerShip"
	var ps: PackedScene = load("res://assets/props/moon_ship.glb") if ResourceLoader.exists("res://assets/props/moon_ship.glb") else null
	if ps:
		var mdl := ps.instantiate() as Node3D
		mdl.position = Vector3(0, -1.7, 0)
		mdl.scale = Vector3.ONE * 1.15
		n.add_child(mdl)
	var fm := _flame_mat(Color(0.75, 0.95, 1.0), Color(0.1, 0.55, 1.0), 3.0)
	for sx in [-1.0, 1.0]:
		flames_k.append(_flame(n, Vector3(sx * 3.95, 0.25, 7.7), 1.15, 12.0, fm))
	k_light = OmniLight3D.new()
	k_light.light_color = Color(0.35, 0.75, 1.0)
	k_light.light_energy = 5.0
	k_light.omni_range = 38.0
	k_light.position = Vector3(0, 0.5, 13.0)
	n.add_child(k_light)
	var red := OmniLight3D.new() # and something red on her, so she reads as the threat behind you
	red.light_color = Color(1.0, 0.12, 0.08)
	red.light_energy = 1.4
	red.omni_range = 16.0
	red.position = Vector3(0, 3.5, -2.0)
	n.add_child(red)
	return n

func _sparks() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 0, 1)
	pm.spread = 35.0
	pm.initial_velocity_min = 8.0; pm.initial_velocity_max = 26.0
	pm.gravity = Vector3.ZERO
	pm.scale_min = 0.5; pm.scale_max = 1.4
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 0.85, 0.4, 1.0))
	g.set_color(1, Color(0.25, 0.22, 0.2, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = g
	pm.color_ramp = gt
	p.process_material = pm
	var qm := QuadMesh.new()
	qm.size = Vector2(0.22, 0.22)
	var mat := StandardMaterial3D.new()
	var dot := GradientTexture2D.new()
	var dg := Gradient.new()
	dg.set_color(0, Color(1, 1, 1, 1)); dg.set_color(1, Color(1, 1, 1, 0))
	dot.gradient = dg
	dot.fill = GradientTexture2D.FILL_RADIAL
	dot.fill_from = Vector2(0.5, 0.5); dot.fill_to = Vector2(1.0, 0.5)
	dot.width = 32; dot.height = 32
	mat.albedo_texture = dot
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	qm.material = mat
	p.draw_pass_1 = qm
	p.amount = 60
	p.lifetime = 0.9
	p.emitting = false
	p.local_coords = false
	p.visibility_aabb = AABB(Vector3(-40, -40, -40), Vector3(80, 80, 80))
	return p

## Dust lit by the ships, streaming past the camera: how fast you are going.
func _build_streaks() -> void:
	streaks = MultiMeshInstance3D.new()
	var mmesh := MultiMesh.new()
	mmesh.transform_format = MultiMesh.TRANSFORM_3D
	var bm := BoxMesh.new()
	bm.size = Vector3(0.05, 0.05, 1.0)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.albedo_color = Color(0.7, 0.8, 1.0, 0.35)
	bm.material = mat
	mmesh.mesh = bm
	var n := 90 if Gfx.weak else 160
	mmesh.instance_count = n
	streaks.multimesh = mmesh
	streaks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	streaks.custom_aabb = AABB(Vector3(-1e5, -1e5, -1e5), Vector3(2e5, 2e5, 2e5))
	var rng := RandomNumberGenerator.new()
	rng.seed = 77
	for i in n: streak_p.append(Vector3(rng.randf_range(-70, 70), rng.randf_range(-45, 45), rng.randf_range(-400, 0)))
	add_child(streaks)

# ---------------- who is where ----------------
func _fl() -> Dictionary:
	return m.rules.fl

## What I am doing in it: "" not in it, "pad" aboard and waiting, "lift" the rocket lifting off,
## "fly" in the rocket, "klift" her ship lifting off, "kfly" flying her ship.
func me_mode() -> String:
	if m.rules == null or m.world == null or m.world.map_id != "moon": return ""
	var f := _fl()
	var st := int(f.st)
	if m.my_role == "killer":
		if bool(f.ks) and st == 2: return "klift" if k_t < K_LIFT else "kfly"
		return ""
	if not m.rules.in_rocket(m.my_name): return ""
	if st == 1: return "pad"
	return "lift" if lifting() else "fly"

## The rocket is still climbing off the pad (in the pilot's hands already, the pad camera watching).
func lifting() -> bool:
	return clk < IGNITE

## The ignition, the same on every phone from the flight clock: held down for HOLD_DOWN s, then
## climbing harder and harder until LIFT_Z at IGNITE.
static func ign_z(c: float) -> float:
	var a := 2.0 * LIFT_Z / pow(IGNITE - HOLD_DOWN, 2.0)
	var t := clampf(c - HOLD_DOWN, 0.0, IGNITE - HOLD_DOWN)
	return 0.5 * a * t * t

static func ign_v(c: float) -> float:
	var a := 2.0 * LIFT_Z / pow(IGNITE - HOLD_DOWN, 2.0)
	return a * clampf(c - HOLD_DOWN, 0.0, IGNITE - HOLD_DOWN)

func flying(mode := "") -> bool:
	var md := me_mode() if mode == "" else mode
	return md in ["fly", "kfly"]

func is_pilot() -> bool:
	return str(_fl().pil) == m.my_name

func is_boost() -> bool:
	var f := _fl()
	return str(f.bst) == m.my_name or (str(f.pil) == m.my_name and str(f.bst) == "")

func rocket_world() -> Vector3:
	return to_world(r_loc)

func kship_world() -> Vector3:
	return to_world(k_loc)

## The speed the rocket aims for: where the pilot holds the throttle, the boost on top, minus a damaged engine.
func rocket_target() -> float:
	var f := _fl()
	var v := throttle * CRUISE + ((ROCKET_MAX - CRUISE) if (bool(f.b) and float(f.e) > 0.0 and throttle > 0.05) else 0.0)
	if float(f.dm) > 0.0: v *= DMG_MUL
	return v

# ---------------- every frame ----------------
## Called by main every frame on the Moon.
func step(dt: float) -> void:
	var f := _fl()
	var st := int(f.st)
	# the flight's clock: the rules' one, kept smooth between snapshots
	if st == 2:
		var c := float(f.c)
		if m.offline or absf(clk - c) > 0.5: clk = c
		else: clk = lerpf(clk + dt, c, 1.0 - exp(-2.0 * dt))
	elif st < 2: clk = 0.0
	for h in f.hits:
		if not gone.has(int(h)):
			gone[int(h)] = true
	_bot_fly(dt)
	if st == 2 and clk < IGNITE: # the ignition: the same climb on every phone
		r_loc = Vector3(0, 0, ign_z(clk)); r_vel = Vector3(0, 0, ign_v(clk))
	_pad_rocket(dt)
	_pad_kship(dt)
	# the ships out here: mine I fly (step_me), the others follow what they are sent
	var md := me_mode()
	if st == 2:
		if not (md in ["fly", "lift"] and is_pilot()): _follow_rocket(dt)
		if bool(f.ks):
			if k_t < 0.0: k_t = 0.0
			k_t += dt
			if not (m.my_role == "killer" or bot_k): _follow_kship(dt)
		k_on = bool(f.ks) and k_t >= K_LIFT
	else:
		k_on = false
	rocket.visible = st == 2 and not lifting() and st != 4
	kship.visible = k_on and st == 2
	rocket.global_position = rocket_world()
	_motion(dt)
	_orient(rocket, r_vel, dt, 1.0, r_acc, r_wob)
	kship.global_position = kship_world()
	_orient(kship, k_vel, dt, 1.4, k_acc, k_wob)
	_flames(dt)
	_rcs(dt)
	_place_cabin()
	if nav_vp:
		var live: bool = cabin.visible and me_mode() == "fly"
		nav_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if live else SubViewport.UPDATE_DISABLED
		if live: nav_ui.queue_redraw()
	_seat_riders()
	_countdown()
	_launch_feel(dt)
	_danger(dt)
	var watch := _watch_point()
	var on_pad: bool = md in ["pad", "lift", "klift"]
	shown = watch != Vector3.INF
	visible = st >= 2 or shown
	if st == 2 or shown: _meteors(watch if shown else rocket_world())
	if shown:
		_camera(dt)
		_streaks(dt)
	elif on_pad: _pad_camera(dt, md)
	streaks.visible = shown
	_sky(shown)
	if not shown and not on_pad and cam.current and m.main_cam and m.get("ending") == null: m.main_cam.make_current()
	_sound(dt, shown)
	if st >= 3 and m.my_role == "killer" and in_space(m.body.position): # the flight is over: back on the pad
		m.body.position = m.world.kship_spot + Vector3(0, 0.5, 8.0)
	warn_t = maxf(warn_t - dt, 0.0)
	hit_flash = maxf(hit_flash - dt * 1.8, 0.0)
	pass_cd = maxf(pass_cd - dt, 0.0)
	dmg_fx.emitting = st == 2 and float(f.dm) > 0.0
	k_dmg_fx.emitting = k_on and float(f.kd) > 0.0

## The last five seconds on the pad: a beep and a buzz each second, aboard.
func _countdown() -> void:
	var f := _fl()
	if int(f.st) != 1 or not m.rules.in_rocket(m.my_name) or float(f.t) > 5.0 or float(f.t) <= 0.0:
		count_s = -1
		return
	var sec := ceili(float(f.t))
	if sec != count_s:
		count_s = sec
		m._sfx("chime", null, -3.0, 1.0 + 0.08 * float(5 - sec))
		NFHaptics.pulse("tick")
		trauma = maxf(trauma, 0.08 * float(6 - sec))

## Where this phone's flight camera looks from (INF: it is not in use). Mine, or the one I watch.
func _watch_point() -> Vector3:
	var md := me_mode()
	if md in ["fly"]: return rocket_world()
	if md == "kfly": return kship_world()
	var sp: String = m.spectating
	if sp != "" and int(_fl().st) == 2:
		if m.rules.in_rocket(sp) and not lifting(): return rocket_world()
		if sp == m.rules.killer and k_on: return kship_world()
	return Vector3.INF

## On the pad and lifting off: a camera off to one side of the rocket (or her ship), looking up at it.
func _pad_camera(dt: float, md: String) -> void:
	if md != "klift" and _inside_cam(dt): return # aboard: first person from my seat, lying back, looking up
	var w: NightWorld = m.world
	var tgt: Node3D = w.kship_node if md == "klift" else w.rocket
	if tgt == null: return
	if not cam.current: cam.make_current()
	var foot := w.kship_spot if md == "klift" else NightWorld.MOON_ROCKET
	var from := foot + Vector3(26.0, 5.0, 34.0)
	cam.global_position = cam.global_position.lerp(from, 1.0 - exp(-3.0 * dt)) if cam.global_position.distance_to(from) < 60.0 else from
	var aim := tgt.global_position + Vector3(0, 10.0 if md != "klift" else 1.0, 0)
	cam.look_at(aim, Vector3.UP)
	trauma = maxf(trauma - dt * 1.2, 0.0)
	if md != "pad": trauma = maxf(trauma, 0.35)
	var sh := trauma * trauma
	var tt := Time.get_ticks_msec() / 1000.0
	cam.rotate_object_local(Vector3(1, 0, 0), sh * 0.05 * sin(tt * 37.0))
	cam.rotate_object_local(Vector3(0, 0, 1), sh * 0.05 * sin(tt * 29.0 + 1.3))
	cam.fov = lerpf(cam.fov, 62.0 + Gfx.fov_add, 1.0 - exp(-3.0 * dt))

func cam_target() -> Node3D:
	var md := me_mode()
	if md == "kfly": return kship
	var sp: String = m.spectating
	if sp != "" and sp == m.rules.killer and k_on: return kship
	return rocket

## The rocket's pad: on the Moon it rises off its mount and climbs out of sight.
func _pad_rocket(dt: float) -> void:
	var w: NightWorld = m.world
	if w.rocket == null: return
	var st := int(_fl().st)
	var base := NightWorld.MOON_ROCKET + Vector3(0, 0.5, 0)
	if st >= 2:
		var h := r_loc.z if st == 2 else 5000.0 # it climbs as fast as the pilot pushes it
		# the pitch-over: straight up off the pad, then it leans into its flight path (toward -z, the way
		# the flight runs) the way a real launch turns over, drifting downrange as it goes
		var turn := smoothstep(70.0, LIFT_Z + 400.0, h) * 0.62
		w.rocket.rotation.x = -turn
		w.rocket.position = base + Vector3(0, h - h * (1.0 - cos(turn)) * 0.5, -h * sin(turn) * 0.55)
		w.rocket.visible = h < 3000.0
		if not w.rocket.has_meta("fire") and st == 2:
			w.rocket.set_meta("fire", true)
			var fm := _flame_mat(Color(0.85, 0.9, 1.0), Color(1.0, 0.45, 0.1), 9.0)
			for k in 5:
				var a := PI / 4.0 + k * PI / 2.0
				var at := Vector3(0.15, 1.2, -0.5) if k == 4 else Vector3(0.15 + cos(a) * 2.5, 1.2, -0.5 + sin(a) * 2.5)
				var fl := _flame(w.rocket, Vector3.ZERO, 1.5 if k == 4 else 0.9, 18.0 if k == 4 else 12.0, fm)
				fl.rotation = Vector3.ZERO # upright: the wide top at the nozzle, the tip pointing down
				fl.position = at - Vector3(0, (fl.get_meta("base") as Array)[2] / 2.0, 0)
			var pl := OmniLight3D.new()
			pl.light_color = Color(1.0, 0.6, 0.25)
			pl.light_energy = 12.0
			pl.omni_range = 90.0
			pl.position = Vector3(0, -4.0, 0)
			w.rocket.add_child(pl)
			NFDecor.burst(w, base, Vector3.UP, 60, 4.0, 3.5, Vector2(4.0, 14.0), 80.0, Vector3(0, -0.4, 0),
				Color(0.85, 0.82, 0.78, 0.8), Color(0.4, 0.38, 0.36, 0.0), false, 4.0)
	else:
		w.rocket.position = base
		w.rocket.visible = true

## Her ship parked on the pad: it lifts off when she takes it.
func _pad_kship(_dt: float) -> void:
	var w: NightWorld = m.world
	if w.kship_node == null: return
	var f := _fl()
	if bool(f.ks) and k_t >= 0.0:
		var h := 6.0 * k_t * k_t
		w.kship_node.position = w.kship_spot + Vector3(0, h + 1.2, 0)
		w.kship_node.visible = h < 1500.0
	else:
		w.kship_node.position = w.kship_spot + Vector3(0, 1.2, 0)
		w.kship_node.visible = true

## Nose down the line, banked into the turn, tipped up or down with the climb.
func _orient(n: Node3D, v: Vector3, dt: float, bank: float, acc := Vector3.ZERO, wob := 0.0) -> void:
	# the nose follows where it is really going (the drift included), it banks into the side push
	# like a craft leaning on its thrusters, and a strike leaves it shaking
	var fwd := maxf(v.z, 60.0)
	var pit := clampf(atan(v.y / fwd), -0.35, 0.35)
	var yw := clampf(atan(-v.x / fwd), -0.4, 0.4)
	var roll := clampf(-acc.x / 34.0, -1.0, 1.0) * 0.5 * bank + clampf(-v.x / 46.0, -1.0, 1.0) * 0.18 * bank
	var tt := Time.get_ticks_msec() / 1000.0
	roll += wob * 0.35 * sin(tt * 9.0)
	yw += wob * 0.08 * sin(tt * 6.3 + 1.0)
	pit += wob * 0.06 * sin(tt * 7.7 + 2.0)
	var want := Basis.from_euler(Vector3(pit, yw, roll))
	n.basis = n.basis.slerp(want, 1.0 - exp(-6.0 * dt)).orthonormalized()

## How each ship is being pushed, from how it moves (on every phone the same, whoever flies it): the
## flames, the side thrusters and the G the crew feel follow it.
func _motion(dt: float) -> void:
	if dt <= 0.0: return
	var ra := (r_vel - r_prev) / dt
	var ka := (k_vel - k_prev) / dt
	r_prev = r_vel; k_prev = k_vel
	if ra.length() > 400.0: ra = Vector3.ZERO # a jump (the launch handing over, a snap): not a push
	if ka.length() > 400.0: ka = Vector3.ZERO
	r_acc = r_acc.lerp(ra, 1.0 - exp(-6.0 * dt))
	k_acc = k_acc.lerp(ka, 1.0 - exp(-6.0 * dt))
	r_wob = maxf(r_wob - WOBBLE_DECAY * dt * maxf(r_wob, 0.3), 0.0)
	k_wob = maxf(k_wob - WOBBLE_DECAY * dt * maxf(k_wob, 0.3), 0.0)
	var felt := Vector3(r_acc.x, r_acc.y, r_acc.z).length() / G0
	if lifting(): felt = 1.0 + ign_v(clk) / maxf(IGNITE - HOLD_DOWN, 1.0) / G0
	gee = lerpf(gee, felt, 1.0 - exp(-3.0 * dt))

func _flames(_dt: float) -> void:
	var f := _fl()
	var boost := bool(f.b) and float(f.e) > 0.0
	# the flames follow the thrust: long and bright while it gathers speed, a low idle burn while it
	# holds it, out when it coasts on an empty tank
	var thr := clampf(r_acc.z / R_ACC, 0.0, 1.8)
	var idle := 0.0 if (is_pilot() and fuel <= 0.0) else 0.38
	var pw := 0.0
	if int(f.st) == 2: pw = maxf(thr, idle) * (1.3 if boost else 1.0) * (0.55 if float(f.dm) > 0.0 else 1.0)
	for fl in flames_r:
		var b: Array = fl.get_meta("base")
		var l := float(b[2]) * (0.45 + 0.6 * minf(pw, 1.6)) * (1.25 if boost else 1.0) * randf_range(0.92, 1.08)
		fl.scale = Vector3(1.0, l / float(b[2]), 1.0)
		fl.position = (b[0] as Vector3) + Vector3(0, 0, l / 2.0)
		(fl.mesh.material as ShaderMaterial).set_shader_parameter("power", pw)
		if boost: (fl.mesh.material as ShaderMaterial).set_shader_parameter("core", Color(0.6, 0.8, 1.0))
		else: (fl.mesh.material as ShaderMaterial).set_shader_parameter("core", Color(0.85, 0.9, 1.0))
	r_light.light_energy = 3.0 + 5.0 * pw
	var kp := (0.5 if float(f.kd) > 0.0 else 1.2) if k_on else 0.0
	for fl in flames_k:
		var b: Array = fl.get_meta("base")
		var l := float(b[2]) * (0.6 + 0.6 * kp) * randf_range(0.92, 1.08)
		fl.scale = Vector3(1.0, l / float(b[2]), 1.0)
		fl.position = (b[0] as Vector3) + Vector3(0, 0, l / 2.0)
		(fl.mesh.material as ShaderMaterial).set_shader_parameter("power", kp)
	k_light.light_energy = 2.0 + 4.0 * kp

## Draw the meteors near `at` and, for the ships flown on this phone, see whether they hit one.
func _meteors(at: Vector3) -> void:
	var a := to_flight(at)
	var lo := a.z - 250.0
	var hi := a.z + VIEW
	var cnt := [0, 0]
	var big_near := Vector3.INF
	var big_d := 1e9
	for i in met.size():
		if gone.has(i): continue
		var e: Array = met[i]
		# a cheap look first: where along the line it is
		var z: float = e[0]
		if int(e[4]) == 2: z += float(e[5]) * (float(e[9]) - clk)
		if z < lo or z > hi: continue
		var mp: Array = meteor_at(i, clk)
		var p: Vector3 = mp[0]
		var r: float = mp[1]
		if r < 0.05: continue
		var k := int(e[7])
		if cnt[k] < (mm[k] as MultiMeshInstance3D).multimesh.instance_count:
			var base: Array = mm_base[k]
			var s := r * 2.0 / maxf(float(base[1]), 0.01)
			var spin := float(e[8]) * clk + float(e[6])
			var b := Basis(Vector3(0.3, 1.0, 0.2).normalized(), spin).scaled(Vector3.ONE * s)
			(mm[k] as MultiMeshInstance3D).multimesh.set_instance_transform(cnt[k], Transform3D(b, to_world(p)) * (base[0] as Transform3D))
			cnt[k] += 1
		# the big ones ahead: an alarm, once each
		if r >= BIG_R and p.z > a.z + 60.0 and p.z - a.z < WARN_D and absf(p.x - a.x) < 90.0 and absf(p.y - a.y) < 70.0:
			if p.z - a.z < big_d:
				big_d = p.z - a.z; big_near = to_world(p)
			if not warned.has(i) and int(_fl().st) == 2 and (flying() or shown):
				warned[i] = true
				warn_t = 3.0
				if m.has_method("_sfx"): m._sfx("warn", null, -2.0, 0.9)
				NFHaptics.pulse("beat")
		# one going past close: the rush of it
		if flying() and pass_cd <= 0.0:
			var me := r_loc if m.my_role != "killer" else k_loc
			if absf(p.z - me.z) < 20.0 and Vector2(p.x - me.x, p.y - me.y).length() < r + 16.0:
				pass_cd = 0.6
				if m.has_method("_sfx"): m._sfx("car_pass", null, -6.0, randf_range(0.7, 0.9))
	warn_at = big_near
	for k in mm.size(): (mm[k] as MultiMeshInstance3D).multimesh.visible_instance_count = cnt[k]

## The meteors near a ship flown on this phone: did it touch one? (Every physics step, so a fast
## ship cannot pass through a small rock between two frames.)
func _collide(s: Vector3, sr: float, sl: float) -> void:
	for i in met.size():
		if gone.has(i) or sent.has(i): continue
		var e: Array = met[i]
		var z: float = e[0]
		if int(e[4]) == 2: z += float(e[5]) * (float(e[9]) - clk)
		if absf(z - s.z) > sl + float(e[3]) + sr + 2.0: continue
		var mp: Array = meteor_at(i, clk)
		_touch(i, mp[0], mp[1], s, sr, sl)

## Did the ship at `s` (radius sr, half length sl along the line) touch meteor i? Once each.
func _touch(i: int, p: Vector3, r: float, s: Vector3, sr: float, sl: float) -> void:
	if sent.has(i): return
	var dz := maxf(absf(p.z - s.z) - sl, 0.0)
	var dxy := Vector2(p.x - s.x, p.y - s.y).length()
	if sqrt(dxy * dxy + dz * dz) < r * 0.82 + sr:
		sent[i] = true
		m._ev({"k": "mhit", "m": i})

func _follow_rocket(dt: float) -> void:
	var pil := str(_fl().pil)
	var p := Vector3.INF
	if pil == m.my_name: p = m.body.position
	elif m.remotes.has(pil): p = m.remotes[pil].pos
	if p == Vector3.INF or not in_space(p):
		if p == Vector3.INF: r_loc = Vector3.ZERO; r_vel = Vector3.ZERO
		return
	var l := _predict(r_sample, to_flight(p))
	if l.distance_to(r_loc) > 300.0: r_loc = l
	else: r_loc = r_loc.lerp(l, 1.0 - exp(-9.0 * dt))
	r_vel = r_vel.lerp(r_sample.get("v", Vector3.ZERO), 1.0 - exp(-4.0 * dt))

func _follow_kship(dt: float) -> void:
	var kn: String = m.rules.killer
	if not m.remotes.has(kn): return
	var p: Vector3 = m.remotes[kn].pos
	if not in_space(p): return
	var l := _predict(k_sample, to_flight(p))
	if l.distance_to(k_loc) > 300.0: k_loc = l
	else: k_loc = k_loc.lerp(l, 1.0 - exp(-9.0 * dt))
	k_vel = k_vel.lerp(k_sample.get("v", Vector3.ZERO), 1.0 - exp(-4.0 * dt))

## A position that arrives ~15 times a second, run on by the speed it was going at (at most 0.3 s).
func _predict(sm: Dictionary, l: Vector3) -> Vector3:
	var now := Time.get_ticks_msec() / 1000.0
	if not sm.has("p") or (sm.p as Vector3) != l:
		if sm.has("p"):
			var gap := maxf(now - float(sm.t), 0.02)
			var v := (l - (sm.p as Vector3)) / gap
			if v.length() < 600.0: sm.v = (sm.get("v", v) as Vector3).lerp(v, 0.5)
		sm.p = l
		sm.t = now
	return (sm.p as Vector3) + (sm.get("v", Vector3.ZERO) as Vector3) * minf(now - float(sm.t), 0.3)

# ---------------- my own ship ----------------
## Called by main's physics step while I am in it: flies what is mine, puts my body where I am.
func step_me(dt: float) -> void:
	var md := me_mode()
	var f := _fl()
	var stick: Vector2 = m.stick_vec
	if stick == Vector2.ZERO:
		stick = Pad.move()
	match md:
		"pad": # inside the rocket on the pad (the camera watches it from outside)
			m.body.position = NightWorld.MOON_BOARD
			if is_pilot():
				r_loc = Vector3.ZERO; r_vel = Vector3.ZERO; throttle = 0.0
		"lift": # the ignition: it climbs off the pad by itself (step() sets where it is on every phone)
			handed = false
			m.body.position = rocket_world() if is_pilot() else NightWorld.MOON_BOARD
		"fly":
			if is_pilot():
				if not handed: # the ignition is over: the throttle is his, set where the climb left it
					handed = true
					throttle = clampf(ign_v(IGNITE) / CRUISE, 0.0, 1.0)
				_throttle_keys(dt)
				_fly(dt, stick, true)
				_collide(r_loc, R_ROCKET, ROCKET_HALF)
				if not sent_land and r_loc.z >= Rules.FLY_LEN:
					sent_land = true
					m._ev({"k": "rland"})
			m.body.position = rocket_world()
		"klift":
			m.body.position = m.world.kship_spot
			k_loc = Vector3(0, 0, -60.0)
			k_vel = Vector3(0, 0, 50.0)
		"kfly":
			_fly(dt, stick, false)
			_collide(k_loc, R_KSHIP, 6.0)
			m.body.position = kship_world()
			_ram_check()
			if not sent_kland and k_loc.z >= Rules.FLY_LEN: # she got to the Earth first: she wins the race
				sent_kland = true
				m._ev({"k": "kland"})
	m.body.velocity = Vector3.ZERO

## Desktop: W/S steer up and down, R / F push the throttle up and back.
func _throttle_keys(dt: float) -> void:
	if Input.is_key_pressed(KEY_R): throttle = minf(throttle + dt * 0.6, 1.0)
	if Input.is_key_pressed(KEY_F): throttle = maxf(throttle - dt * 0.6, 0.0)
	# a controller: R2 pushes the lever up, L2 pulls it back, as far as each trigger is pressed
	var pt := Pad.trigger(true) - Pad.trigger(false)
	if absf(pt) > 0.05: throttle = clampf(throttle + pt * dt * 0.6, 0.0, 1.0)

## Fly a ship: the stick moves it about the line; forward the rocket goes as fast as its throttle says
## (gathering speed slowly from nothing), her ship runs up to its top speed by itself.
func _fly(dt: float, stick: Vector2, is_rocket: bool) -> void:
	var f := _fl()
	var loc := r_loc if is_rocket else k_loc
	var vel := r_vel if is_rocket else k_vel
	var top: float
	var acc: float
	var side: float
	var side_a: float
	if is_rocket:
		top = rocket_target()
		var boosting := bool(f.b) and float(f.e) > 0.0
		acc = (R_ACC * (1.7 if boosting else 1.0)) if top > vel.z else R_DEC
		side = 36.0; side_a = 80.0
	else:
		top = KILLER_MAX * (DMG_MUL if float(f.kd) > 0.0 else 1.0)
		# right in the rocket's exhaust: it throws her about and holds her back
		var d := r_loc - loc
		if d.z > 0.0 and d.z < WASH_L and Vector2(d.x, d.y).length() < WASH_R and rocket.visible:
			top *= WASH_MUL
			trauma = maxf(trauma, 0.25)
		acc = K_ACC if top > vel.z else 60.0
		side = 38.0; side_a = 42.0 # heavier: she cannot jink like the rocket
	if m.rules.over: stick = Vector2.ZERO
	# forward: the engines come up to thrust (and die back) over a moment, and a lighter rocket — less
	# fuel in it — is pushed harder; above the speed asked for, the retro-thrusters take it off slowly;
	# with the tank empty nothing changes it: it coasts
	var want_up := top > vel.z + 0.5
	var sp := r_spool if is_rocket else k_spool
	sp = move_toward(sp, 1.0 if want_up else 0.0, dt / (SPOOL_UP if want_up else SPOOL_DOWN))
	var mass_k := 1.0 + MASS_GAIN * (1.0 - fuel / 100.0) if is_rocket else 1.0
	if is_rocket and fuel <= 0.0: sp = 0.0
	if want_up: vel.z = minf(vel.z + acc * sp * mass_k * dt, top)
	elif vel.z > top + 0.5 and not (is_rocket and fuel <= 0.0):
		vel.z = maxf(vel.z - acc * dt, top)
		if is_rocket: fuel = maxf(fuel - FUEL_RETRO * dt, 0.0)
	if is_rocket and fuel > 0.0:
		var boosting2 := bool(f.b) and float(f.e) > 0.0 and throttle > 0.05
		fuel = maxf(fuel - (FUEL_BURN * sp * maxf(throttle, 0.25) + (FUEL_BOOST if boosting2 else 0.0)) * dt, 0.0)
	if is_rocket: r_spool = sp
	else: k_spool = sp
	# sideways: the stick fires the side thrusters, and the ship keeps whatever drift it has; the
	# stability assist brakes the drift where the stick is not pushing (so a let-go stick settles it)
	var push := Vector2(stick.x, -stick.y * 0.8)
	var lat := Vector2(vel.x, vel.y)
	var a_side := (RCS_A if is_rocket else side_a) # her ship is heavier: slower to throw about
	var dv := push * a_side * dt
	for ax in 2:
		var pv: float = push[ax]
		var v0: float = lat[ax]
		if absf(pv) < 0.15 or signf(pv) != signf(v0): # not pushing this way: the assist brakes the drift
			var brake := RCS_DAMP * (0.6 if not is_rocket else 1.0) * dt
			dv[ax] += -signf(v0) * minf(absf(v0), brake)
	lat += dv
	lat = lat.limit_length(SIDE_MAX if is_rocket else side)
	vel.x = lat.x; vel.y = lat.y
	loc += vel * dt
	# the edges of the line: soft walls
	if absf(loc.x) > TUBE_X:
		loc.x = signf(loc.x) * TUBE_X; vel.x = 0.0
	if absf(loc.y) > TUBE_Y:
		loc.y = signf(loc.y) * TUBE_Y; vel.y = 0.0
	if is_rocket:
		r_loc = loc; r_vel = vel
	else:
		k_loc = loc; k_vel = vel

## Her ship against the rocket: the phone flying her says when they touch.
func _ram_check() -> void:
	if sent_ram or not rocket.visible or int(_fl().st) != 2: return
	if catch_dist() < RAM_D:
		sent_ram = true
		m._ev({"k": "rram"})

## How far her ship is from the rocket's hull (nose to tail, not its middle).
func catch_dist() -> float:
	var d := r_loc - k_loc
	var dz := maxf(absf(d.z) - ROCKET_HALF, 0.0)
	var dxy := Vector2(d.x, d.y).length()
	return sqrt(dxy * dxy + dz * dz)

## Trial mode: the computer killer takes her ship once she could have reached it, and flies it here.
func _bot_fly(dt: float) -> void:
	if not (m.offline and m.bot != null) or m.rules.killer == "": return
	var f := _fl()
	var kn: String = m.rules.killer
	if int(f.st) != 2: return
	if not bool(f.ks):
		if bot_wait < 0.0 and float(f.c) >= Rules.KSHIP_LOCK:
			var kp: Vector3 = m.remotes[kn].pos if m.remotes.has(kn) else m.world.kship_spot
			bot_wait = minf(Vector2(kp.x - m.world.kship_spot.x, kp.z - m.world.kship_spot.z).length() / 6.0, 10.0) + randf_range(1.0, 3.0)
		if bot_wait >= 0.0:
			bot_wait -= dt
			if bot_wait <= 0.0 and m.rules.carrying == "" and m.rules.stun <= 0.0:
				for e in m.rules.handle({"k": "kship"}, kn): m._on_event(e)
		return
	bot_k = true
	if k_t < K_LIFT:
		k_loc = Vector3(0, 0, -60.0); k_vel = Vector3(0, 0, 50.0)
		if m.remotes.has(kn): m.remotes[kn].pos = m.world.kship_node.global_position if m.world.kship_node else m.world.kship_spot
		return
	# chase the rocket: come up beside it out of the exhaust, then swing in; dodge what is in front
	var d := r_loc - k_loc
	var aim := Vector2(r_loc.x, r_loc.y)
	if d.z > 40.0: aim += Vector2(14.0 if k_loc.x >= r_loc.x else -14.0, 0.0) # alongside, not behind
	for i in met.size():
		if gone.has(i): continue
		var z: float = met[i][0]
		if int(met[i][4]) == 2: z += float(met[i][5]) * (float(met[i][9]) - clk)
		if z < k_loc.z or z > k_loc.z + 160.0: continue
		var mp: Array = meteor_at(i, clk)
		var p: Vector3 = mp[0]
		var off := Vector2(k_loc.x - p.x, k_loc.y - p.y)
		if off.length() < float(mp[1]) + 9.0: aim = Vector2(k_loc.x, k_loc.y) + off.normalized() * 30.0
	var st := (aim - Vector2(k_loc.x, k_loc.y)) / 18.0
	_fly(dt, Vector2(clampf(st.x, -1.0, 1.0), clampf(-st.y, -1.0, 1.0)), false)
	if m.remotes.has(kn): m.remotes[kn].pos = kship_world()
	if not sent_ram and rocket.visible and catch_dist() < RAM_D:
		sent_ram = true
		for e in m.rules.handle({"k": "rram"}, kn): m._on_event(e)
	if not sent_kland and k_loc.z >= Rules.FLY_LEN:
		sent_kland = true
		for e in m.rules.handle({"k": "kland"}, kn): m._on_event(e)
	for i in met.size(): # her own meteors (the rules hear it as her)
		if gone.has(i) or sent.has(i): continue
		var z: float = met[i][0]
		if int(met[i][4]) == 2: z += float(met[i][5]) * (float(met[i][9]) - clk)
		if absf(z - k_loc.z) > 40.0: continue
		var mp: Array = meteor_at(i, clk)
		var p: Vector3 = mp[0]
		var dz2 := maxf(absf(p.z - k_loc.z) - 6.0, 0.0)
		var dxy2 := Vector2(p.x - k_loc.x, p.y - k_loc.y).length()
		if sqrt(dxy2 * dxy2 + dz2 * dz2) < float(mp[1]) * 0.82 + R_KSHIP:
			sent[i] = true
			for e in m.rules.handle({"k": "mhit", "m": i}, kn): m._on_event(e)

# ---------------- the camera, the sky, the sound ----------------
func _camera(dt: float) -> void:
	var t := cam_target()
	if not cam.current: cam.make_current()
	look_idle += dt
	if look_idle > 1.0 and not inside: look = look.lerp(Vector2.ZERO, 1.0 - exp(-2.5 * dt))
	if t == rocket and _inside_cam(dt): return
	var v: Vector3 = r_vel if t == rocket else k_vel
	var spd := v.z
	var back := 32.0 if t == rocket else 22.0
	var up := 10.0 if t == rocket else 6.0
	var b := Basis.from_euler(Vector3(look.y, look.x, 0.0))
	var push_g := clampf((r_acc.z if t == rocket else k_acc.z) / G0, -1.0, 4.0) # the camera lags behind under thrust
	var off := b * Vector3(-v.x * 0.12 + (7.0 if t == rocket else 0.0), up, back + spd * 0.012 + push_g * 2.2)
	var want := t.global_position + off
	cam.global_position = cam.global_position.lerp(want, 1.0 - exp(-10.0 * dt)) if cam.global_position.distance_to(want) < 80.0 else want
	var look_at := t.global_position + b * Vector3(v.x * 0.15, 3.0 if t == rocket else 1.5, -55.0)
	cam.look_at(look_at, Vector3.UP)
	trauma = maxf(trauma - dt * 1.4, 0.0)
	var sh := trauma * trauma
	var tt := Time.get_ticks_msec() / 1000.0
	cam.rotate_object_local(Vector3(1, 0, 0), sh * 0.06 * sin(tt * 37.0))
	cam.rotate_object_local(Vector3(0, 0, 1), sh * 0.07 * sin(tt * 29.0 + 1.3))
	_apply_jolt(dt)
	var boost := bool(_fl().b) and float(_fl().e) > 0.0 and t == rocket
	cam.fov = lerpf(cam.fov, 66.0 + Gfx.fov_add + clampf(spd / 300.0, 0.0, 1.1) * 10.0 + (8.0 if boost else 0.0), 1.0 - exp(-3.0 * dt))

## First person from my seat in the cabin (on the pad or out in the flight): the cabin round me, the
## sky or space through the windows, the shaking of the launch and the jolt of a strike. False when
## I am not looking from inside.
func _inside_cam(dt: float) -> bool:
	var k: int = (_fl().who as Array).find(m.my_name)
	if not (inside and k >= 0 and k < seats.size() and cabin.visible): return false
	if not cam.current: cam.make_current()
	var sp: Vector3 = seats[k]
	var cb := cabin.global_transform
	var eye := cb * (sp + Vector3(0, eye_up, -0.04))
	var b2 := cb.basis.orthonormalized() * Basis.from_euler(Vector3(look.y * 0.8, look.x, 0.0))
	trauma = maxf(trauma - dt * 1.1, 0.0)
	var tt := Time.get_ticks_msec() / 1000.0
	var sh := trauma * trauma
	cam.global_transform = Transform3D(b2, eye + b2 * Vector3(sh * 0.05 * sin(tt * 53.0), sh * 0.06 * sin(tt * 47.0 + 0.7), 0.0))
	cam.rotate_object_local(Vector3(1, 0, 0), sh * 0.07 * sin(tt * 41.0) + 0.002 * sin(tt * 23.0) * clampf(r_vel.z / 300.0, 0.0, 1.0))
	cam.rotate_object_local(Vector3(0, 0, 1), sh * 0.07 * sin(tt * 31.0 + 1.3))
	_apply_jolt(dt)
	cam.fov = lerpf(cam.fov, 76.0 + Gfx.fov_add, 1.0 - exp(-4.0 * dt))
	return true

## A meteor strike: the picture is thrown hard one way and swings back a few times (extreme on purpose).
func _apply_jolt(dt: float) -> void:
	if jolt <= 0.0: return
	var tt := Time.get_ticks_msec() / 1000.0
	var j := jolt * jolt
	var sw := cos((1.0 - jolt) * 26.0)
	cam.rotate_object_local(Vector3(1, 0, 0), j * 0.28 * jolt_dir.y * sw + j * 0.05 * sin(tt * 61.0))
	cam.rotate_object_local(Vector3(0, 1, 0), j * 0.22 * jolt_dir.x * sw)
	cam.rotate_object_local(Vector3(0, 0, 1), j * 0.32 * jolt_dir.x * sw + j * 0.06 * sin(tt * 57.0))
	cam.global_position += cam.global_basis * Vector3(j * 0.6 * jolt_dir.x * sw, j * 0.5 * jolt_dir.y * sw, 0.0)
	jolt = maxf(jolt - dt * 1.4, 0.0)

## Where the cabin is: inside the rocket on the pad while it waits and lifts off (the rocket stands up,
## so its riders lie on their backs looking up, as real crews do), then in the rocket out in the
## flight. It is drawn only while I look from it, and then the rocket's own outside is not (the cabin
## is built to a cabin's size, not squeezed into the hull: from outside nobody sees in).
func _place_cabin() -> void:
	var f := _fl()
	var st := int(f.st)
	var w: NightWorld = m.world
	var on_pad: bool = st == 1 or (st == 2 and clk < IGNITE)
	var par: Node3D = w.rocket if (on_pad and w.rocket) else rocket
	if pad_ext.is_empty() and w.rocket:
		for ch in w.rocket.get_children():
			if ch is Node3D and ch != cabin: pad_ext.append(ch)
	if cabin.get_parent() != par:
		cabin.get_parent().remove_child(cabin)
		par.add_child(cabin)
		cabin.transform = _pad_xf() if par == w.rocket else Transform3D()
	var me_in: bool = m.rules.in_rocket(m.my_name) and inside and st in [1, 2] and int(f.st) != 4
	cabin.visible = me_in
	if r_body: r_body.visible = not (me_in and not on_pad)
	for ch in pad_ext:
		if is_instance_valid(ch): (ch as Node3D).visible = not (me_in and on_pad)

## The cabin's place inside the rocket standing on its pad: the flight rocket's frame (nose -z) turned up.
static func _pad_xf() -> Transform3D:
	return Transform3D(Basis(), -Vector3(-0.15, -13.5, 0.5)) * Transform3D(Basis(Vector3(1, 0, 0), PI / 2.0), Vector3.ZERO)

## The launch, felt: the systems humming as the count ends, the engines lighting under you, the
## climb — the camera shakes harder and harder and the phone rumbles all through it.
func _launch_feel(dt: float) -> void:
	var f := _fl()
	var st := int(f.st)
	var aboard: bool = m.rules.in_rocket(m.my_name)
	var k := 0.0
	if st == 1 and float(f.t) <= 3.0 and int(f.sys) == Rules.SYS_ALL: k = 0.12 + 0.12 * (3.0 - float(f.t)) / 3.0
	elif st == 2 and clk < HOLD_DOWN: k = lerpf(0.55, 0.85, clk / HOLD_DOWN)
	elif st == 2 and clk < IGNITE: k = lerpf(0.88, 1.0, (clk - HOLD_DOWN) / (IGNITE - HOLD_DOWN))
	elif st == 2 and clk < IGNITE + 3.0 and aboard: k = lerpf(0.6, 0.0, (clk - IGNITE) / 3.0)
	if not aboard:
		var d: float = m.body.position.distance_to(NightWorld.MOON_ROCKET)
		k *= clampf(1.0 - d / 160.0, 0.0, 1.0) * 0.5 if st == 2 and clk < IGNITE + 2.0 else 0.0
	if k <= 0.0: return
	trauma = maxf(trauma, k)
	rumble_t -= dt
	if rumble_t <= 0.0:
		rumble_t = 0.11
		NFHaptics.pulse_scaled("rumble", k)
		if not aboard and m.has_method("_shake"): m._shake(k * 0.5)

func _launch_sound() -> void:
	var aboard: bool = m.rules.in_rocket(m.my_name)
	if aboard and launch_snd and launch_snd.stream:
		launch_snd.play()
	elif launch_3d and launch_3d.stream and m.body.position.distance_to(NightWorld.MOON_ROCKET) < 900.0:
		launch_3d.global_position = NightWorld.MOON_ROCKET + Vector3(0, 6, 0)
		launch_3d.play()

## The navigation computer: every meteor in the tube ahead that the rocket will meet where it is
## heading, and how many seconds away; her ship behind. 1 = danger ahead (the alarm), 2 = critical.
func _danger(dt: float) -> void:
	threats.clear()
	var lvl := 0
	if me_mode() == "fly" and int(_fl().st) == 2:
		var spd := maxf(r_vel.z, 30.0)
		for i in met.size():
			if gone.has(i): continue
			var z: float = met[i][0]
			if int(met[i][4]) == 2: z += float(met[i][5]) * (float(met[i][9]) - clk)
			if z < r_loc.z - 5.0 or z > r_loc.z + NAV_AHEAD: continue
			var tti := (z - r_loc.z) / spd
			var mp: Array = meteor_at(i, clk + tti)
			var p: Vector3 = mp[0]
			var rr: float = mp[1]
			var off := Vector2(p.x - r_loc.x, p.y - r_loc.y).length()
			if off < rr + R_ROCKET + 7.0:
				threats.append([i, p, rr, tti])
				if tti < 7.0: lvl = maxi(lvl, 1)
				if tti < 1.8 or (rr >= BIG_R and tti < 3.5): lvl = 2
		if k_on:
			var cd := catch_dist()
			if cd < 230.0: lvl = 2
			elif cd < 650.0: lvl = maxi(lvl, 1)
	danger = lvl
	if warn_loop:
		if danger >= 1 and not warn_loop.playing: warn_loop.play()
		warn_loop.volume_db = lerpf(warn_loop.volume_db, (-6.0 if danger == 1 else -2.0) if danger >= 1 else -60.0, 1.0 - exp(-8.0 * dt))
		if danger == 0 and warn_loop.playing and warn_loop.volume_db < -50.0: warn_loop.stop()
	if danger == 2 and danger_was < 2: # critical: the klaxon, a hard buzz
		if m.has_method("_sfx"): m._sfx("danger_crit%d" % randi_range(1, 5), null, 2.0)
		NFHaptics.pulse("hit")
		shake(0.35)
	danger_was = danger

## The navigation screen: the tube ahead seen from above, the rocket at the bottom, the meteors it
## will meet in red, the Earth's distance and the time it will take at this speed, her ship behind.
func draw_nav(ui: CanvasItem, r: Rect2, big := false) -> void:
	var f := _fl()
	var font: Font = Net.font
	var fs := 1.0 if not big else 1.25
	ui.draw_rect(r, Color(0.01, 0.03, 0.06, 0.82))
	var edge := Color(0.3, 0.75, 1.0, 0.8) if danger == 0 else (Color(1.0, 0.7, 0.2, 0.9) if danger == 1 else Color(1.0, 0.2, 0.15, 0.6 + 0.4 * sin(Time.get_ticks_msec() / 90.0)))
	ui.draw_rect(r, edge, false, 3.0)
	var left := maxf(Rules.FLY_LEN - r_loc.z, 0.0)
	var spd := maxf(r_vel.z, 1.0)
	var eta := left / spd
	var t := float(f.t)
	var top := r.position + Vector2(r.size.x / 2.0, 22.0 * fs)
	_txt(ui, font, top, "NAVIGATION", int(14 * fs), Color(0.6, 0.85, 1.0), r.size.x)
	_txt(ui, font, top + Vector2(0, 22.0 * fs), "EARTH ▲ %.1f km" % (left / 1000.0), int(18 * fs), Color(0.5, 0.8, 1.0), r.size.x)
	var late := eta > t
	_txt(ui, font, top + Vector2(0, 42.0 * fs), ("ETA %d:%02d" % [int(eta) / 60, int(eta) % 60]) + ("  — TOO SLOW" if late else ""), int(14 * fs), Color(1.0, 0.45, 0.3) if late else Color(0.75, 0.95, 0.8), r.size.x)
	# the tube ahead
	var box := Rect2(r.position + Vector2(14.0, 74.0 * fs), Vector2(r.size.x - 28.0, r.size.y - 74.0 * fs - 46.0 * fs))
	ui.draw_rect(box, Color(0.3, 0.6, 1.0, 0.06))
	for g in 5: # range marks every 400 m
		var gy := box.end.y - box.size.y * float(g) / 4.0
		ui.draw_line(Vector2(box.position.x, gy), Vector2(box.end.x, gy), Color(0.4, 0.7, 1.0, 0.15), 1.0)
		if g > 0: ui.draw_string(font, Vector2(box.position.x + 3.0, gy - 2.0), "%d m" % int(NAV_AHEAD * g / 4.0), HORIZONTAL_ALIGNMENT_LEFT, -1, int(10 * fs), Color(0.5, 0.75, 1.0, 0.5))
	var to_px := func(x: float, z_ahead: float) -> Vector2:
		return Vector2(box.position.x + (x + TUBE_X) / (2.0 * TUBE_X) * box.size.x, box.end.y - z_ahead / NAV_AHEAD * box.size.y)
	var hot := {}
	for th in threats: hot[int(th[0])] = true
	for i in met.size():
		if gone.has(i): continue
		var z: float = met[i][0]
		if int(met[i][4]) == 2: z += float(met[i][5]) * (float(met[i][9]) - clk)
		if z < r_loc.z or z > r_loc.z + NAV_AHEAD: continue
		var mp: Array = meteor_at(i, clk)
		var p: Vector3 = mp[0]
		if absf(p.x) > TUBE_X + 10.0: continue
		var pp: Vector2 = to_px.call(p.x, p.z - r_loc.z)
		var rad := clampf(float(mp[1]) / (2.0 * TUBE_X) * box.size.x, 2.0, 18.0)
		if hot.has(i):
			ui.draw_circle(pp, rad + 3.0, Color(1.0, 0.2, 0.1, 0.35 + 0.3 * sin(Time.get_ticks_msec() / 120.0)))
			ui.draw_circle(pp, rad, Color(1.0, 0.35, 0.25))
		else: ui.draw_circle(pp, rad, Color(0.6, 0.62, 0.66, 0.85))
	# the rocket and its course
	var me: Vector2 = to_px.call(r_loc.x, 0.0)
	ui.draw_line(me, Vector2(me.x, box.position.y), Color(0.4, 0.9, 1.0, 0.25), 2.0)
	ui.draw_colored_polygon(PackedVector2Array([me + Vector2(0, -12), me + Vector2(-8, 6), me + Vector2(8, 6)]), Color(0.4, 0.95, 1.0))
	if k_on: # her ship: behind, along the bottom edge, with how far
		var gap := r_loc.z - k_loc.z
		var kp: Vector2 = to_px.call(k_loc.x, clampf(-gap, -60.0, NAV_AHEAD))
		kp.y = minf(kp.y, box.end.y + 14.0)
		ui.draw_colored_polygon(PackedVector2Array([kp + Vector2(0, -8), kp + Vector2(-7, 6), kp + Vector2(7, 6)]), Color(1.0, 0.2, 0.15))
		ui.draw_string(font, kp + Vector2(9, 4), "KILLER %d m" % roundi(gap), HORIZONTAL_ALIGNMENT_LEFT, -1, int(11 * fs), Color(1.0, 0.4, 0.3))
	# the status and which way to steer
	var msg := "COURSE CLEAR"
	var mc := Color(0.5, 1.0, 0.6)
	if danger >= 1:
		var near_th: Array = []
		for th in threats:
			if near_th.is_empty() or float(th[3]) < float(near_th[3]): near_th = th
		var hint := ""
		if not near_th.is_empty():
			var tp: Vector3 = near_th[1]
			hint = "  STEER ◀" if tp.x > r_loc.x else "  STEER ▶"
			if absf(tp.y - r_loc.y) > absf(tp.x - r_loc.x): hint = "  STEER ▼" if tp.y > r_loc.y else "  STEER ▲"
		msg = ("DANGER AHEAD" if danger == 1 else "CRITICAL") + hint
		mc = Color(1.0, 0.75, 0.25) if danger == 1 else Color(1.0, 0.25, 0.2)
	_txt(ui, font, Vector2(r.get_center().x, r.end.y - 16.0 * fs), msg, int(15 * fs), mc, r.size.x)

## A drag on the right half swings the camera; it comes back by itself.
func drag(rel: Vector2) -> void:
	look.x = clampf(look.x - rel.x * 0.005, -2.6, 2.6)
	look.y = clampf(look.y - rel.y * 0.004, -0.8, 0.6)
	look_idle = 0.0

func shake(p: float) -> void:
	trauma = clampf(maxf(trauma, p), 0.0, 1.0)

func _streaks(_dt: float) -> void:
	var c := cam.global_position
	var v := r_vel.z if cam_target() == rocket else k_vel.z
	var l := clampf(v * 0.05, 0.5, 18.0)
	var mmesh := streaks.multimesh
	for i in streak_p.size():
		var base: Vector3 = FLY_O + streak_p[i]
		var rel := base - c
		rel.x = wrapf(rel.x, -70.0, 70.0)
		rel.y = wrapf(rel.y, -45.0, 45.0)
		rel.z = wrapf(rel.z, -380.0, 40.0)
		var lat := Vector2(rel.x, rel.y)
		if lat.length() < 12.0: # not right across the lens
			lat = lat.normalized() * 12.0 if lat.length() > 0.01 else Vector2(12.0, 0.0)
			rel.x = lat.x; rel.y = lat.y
		mmesh.set_instance_transform(i, Transform3D(Basis().scaled(Vector3(1, 1, l)), c + rel))

## On this phone: while the flight is on the screen, the Earth is straight ahead and grows as they near it.
const MOON_BEHIND := Vector3(-0.28, 0.12, 1.0) # behind the rocket (it flies along -z), a little up and to the left

## How big the Moon behind them looks (radians of radius) this far along: a sphere seen from further off.
static func moon_behind_r(k: float) -> float:
	return atan(1.0 / (1.35 + 15.0 * clampf(k, 0.0, 1.0)))

func _sky(on: bool) -> void:
	var sm: ShaderMaterial = m.world._sky_mat if m.world else null
	if sm == null: return
	if on:
		var near_k := clampf((r_loc.z if cam_target() == rocket else k_loc.z) / Rules.FLY_LEN, 0.0, 1.0)
		sm.set_shader_parameter("moon_dir", Vector3(0.0, 0.14, -1.0).normalized())
		sm.set_shader_parameter("disc_r", lerpf(0.13, 0.62, near_k * near_k))
		sm.set_shader_parameter("meteor_dir", Vector3(0.34, 0.24, -0.9).normalized())
		sm.set_shader_parameter("meteor_near", lerpf(0.25, 0.42, near_k))
		# the Moon they took off from, behind them (look back): huge at first, smaller every kilometre
		sm.set_shader_parameter("has_p3", 1.0)
		sm.set_shader_parameter("p3_dir", MOON_BEHIND.normalized())
		sm.set_shader_parameter("p3_r", moon_behind_r(near_k))
		if not sky_set:
			sky_set = true
			var env: Environment = m.world.env
			if env:
				env.set_meta("fly_fog", [env.fog_enabled, env.volumetric_fog_enabled])
				env.fog_enabled = false
				env.volumetric_fog_enabled = false
	elif sky_set:
		sky_set = false
		sm.set_shader_parameter("moon_dir", NightWorld.MOON_EARTH.normalized())
		sm.set_shader_parameter("disc_r", 0.12)
		sm.set_shader_parameter("meteor_dir", NightWorld.MOON_METEOR.normalized())
		sm.set_shader_parameter("has_p3", 0.0)
		var env: Environment = m.world.env
		if env and env.has_meta("fly_fog"):
			var ff: Array = env.get_meta("fly_fog")
			env.fog_enabled = ff[0]; env.volumetric_fog_enabled = ff[1]
		if m.main_cam and m.get("ending") == null: m.main_cam.make_current()

func _sound(dt: float, on: bool) -> void:
	var f := _fl()
	var near := false
	if on: near = true
	elif int(f.st) == 2 and r_loc.z < LIFT_Z * 3.0 and m.body.position.distance_to(NightWorld.MOON_ROCKET) < 300.0: near = true
	var boost := bool(f.b) and float(f.e) > 0.0
	var want := -8.0 if near else -60.0
	if not eng.playing and near: eng.play()
	eng.volume_db = lerpf(eng.volume_db, want, 1.0 - exp(-3.0 * dt))
	eng.pitch_scale = lerpf(eng.pitch_scale, (0.62 if not boost else 0.85) * (0.8 if float(f.dm) > 0.0 else 1.0), 1.0 - exp(-4.0 * dt))
	if not wind.playing and on: wind.play()
	wind.volume_db = lerpf(wind.volume_db, -20.0 if on else -60.0, 1.0 - exp(-3.0 * dt))
	wind.pitch_scale = 0.5
	if eng.volume_db < -58.0 and eng.playing and not near: eng.stop()
	if wind.volume_db < -58.0 and wind.playing and not on: wind.stop()

# ---------------- events ----------------
func on_event(e: Dictionary) -> void:
	match str(e.get("k", "")):
		"launch":
			r_loc = Vector3.ZERO; r_vel = Vector3.ZERO; throttle = 0.0
			fuel = 100.0; r_spool = 0.0; r_wob = 0.0; r_prev = Vector3.ZERO
			sent_land = false; sent_ram = false; sent_kland = false; handed = false
			_launch_sound()
			if m.body.position.distance_to(NightWorld.MOON_ROCKET) < 200.0 or me_mode() != "": shake(0.6)
		"sys": # a startup switch: everyone aboard hears it go
			if m.rules.in_rocket(m.my_name) and m.has_method("_sfx"):
				m._sfx("btn_beep%d" % (int(e.get("i", 0)) * 3 % 12), null, -2.0)
				NFHaptics.pulse("tick")
		"mhit":
			var i := int(e.get("m", -1))
			if i < 0 or i >= met.size(): return
			gone[i] = true
			var p := to_world(meteor_at(i, clk)[0])
			var r := float(met[i][3])
			var who := str(e.get("n", ""))
			var on_k: bool = who == m.rules.killer
			# rock flying apart, a flash of fire, sparks off the ship
			NFDecor.burst(self, p, Vector3.UP, 40, 1.6, maxf(r * 0.35, 0.6), Vector2(r * 2.0, r * 6.0), 180.0, Vector3.ZERO,
				Color(0.55, 0.5, 0.45, 1.0), Color(0.2, 0.18, 0.16, 0.0), false, 1.5)
			NFDecor.burst(self, p, Vector3.UP, 30, 0.7, maxf(r * 0.6, 1.2), Vector2(r * 1.5, r * 4.0), 180.0, Vector3.ZERO,
				Color(1.0, 0.75, 0.35, 1.0), Color(1.0, 0.25, 0.05, 0.0), true, 2.2)
			var fl := OmniLight3D.new()
			fl.light_color = Color(1.0, 0.6, 0.25)
			fl.light_energy = 14.0
			fl.omni_range = 60.0 + r * 3.0
			add_child(fl)
			fl.global_position = p
			var tw := fl.create_tween()
			tw.tween_property(fl, "light_energy", 0.0, 0.6)
			tw.tween_callback(fl.queue_free)
			if on_k: k_wob = 1.0 # every phone sees the struck ship shake
			else: r_wob = 1.0
			var mine: bool = (on_k and m.my_role == "killer") or (not on_k and m.rules.in_rocket(m.my_name))
			if mine or shown:
				if m.has_method("_sfx"):
					m._sfx("ship_hit%d" % (1 + (i % 2)), null, 6.0 if mine else -6.0) # his: the meteor striking the ship
					if mine: m._sfx("gen_boom", null, -2.0, 0.6)
			if mine: # thrown about hard: the whole picture jolts, the phone hammers
				shake(1.0)
				jolt = 1.0
				jolt_dir = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0)).normalized()
				hit_flash = 1.0
				NFHaptics.pulse("impact")
				get_tree().create_timer(0.18).timeout.connect(func() -> void: NFHaptics.pulse("hit"))
				get_tree().create_timer(0.4).timeout.connect(func() -> void: NFHaptics.pulse("hit"))
				# the blow: a bigger rock takes more of the speed, throws the ship off its line
				# away from where it hit, and sets it wobbling
				var loss := clampf(0.18 + r / 50.0, 0.2, 0.5)
				var ship := k_loc if on_k else r_loc
				var away := Vector2(ship.x - (p - FLY_O).x, ship.y - (p - FLY_O).y)
				if away.length() < 0.5: away = Vector2(randf_range(-1.0, 1.0), randf_range(-1.0, 1.0))
				var kick := away.normalized() * clampf(10.0 + r * 1.2, 12.0, 32.0)
				if not on_k:
					r_vel.z *= 1.0 - loss
					r_vel.x += kick.x; r_vel.y += kick.y
					r_wob = 1.0
				else:
					k_vel.z *= 1.0 - loss
					k_vel.x += kick.x; k_vel.y += kick.y
					k_wob = 1.0
		"kship":
			k_t = 0.0
			k_loc = Vector3(0, 0, -60.0)
			if m.world.kship_node and m.body.position.distance_to(m.world.kship_spot) < 200.0:
				NFDecor.burst(m.world, m.world.kship_spot, Vector3.UP, 50, 3.0, 3.0, Vector2(3.0, 10.0), 80.0, Vector3.ZERO,
					Color(0.8, 0.85, 0.9, 0.8), Color(0.4, 0.4, 0.45, 0.0), false, 3.0)
		"rland":
			landed = true
		"rlost":
			if str(e.get("why", "")) == "ram":
				var p2 := rocket_world()
				NFDecor.burst(self, p2, Vector3.UP, 90, 2.5, 4.0, Vector2(10.0, 40.0), 180.0, Vector3.ZERO,
					Color(1.0, 0.8, 0.4, 1.0), Color(0.5, 0.1, 0.02, 0.0), true, 4.0)
				if shown: shake(1.0)
				if m.has_method("_sfx") and shown: m._sfx("impact", null, 2.0)

# ---------------- the HUD ----------------
## The panel over the top while I am in it or watching it, and the alarms.
func draw_hud(ui: CanvasItem, vs: Vector2) -> void:
	var f := _fl()
	var st := int(f.st)
	var md := me_mode()
	var c := Vector2(vs.x / 2.0, 0.0)
	var font: Font = Net.font
	if md == "pad":
		var who := (f.who as Array).size()
		var role := "You fly the rocket after lift-off" if is_pilot() else ("You fire the boost" if is_boost() else "You're aboard")
		var t := float(f.t)
		var sysb := int(f.get("sys", 0))
		var n_on := 0
		for i in Rules.SYSTEMS:
			if sysb & (1 << i): n_on += 1
		if t > Rules.COUNTDOWN:
			_panel(ui, Rect2(c + Vector2(-280, 64), Vector2(560, 100)))
			_txt(ui, font, c + Vector2(0, 104), "Waiting for the others — %d" % ceili(t - Rules.COUNTDOWN), 32, Color(1.0, 0.85, 0.4))
			_txt(ui, font, c + Vector2(0, 142), "%s — %d aboard (seats 8)" % [role, who], 17, Color(0.85, 0.95, 1.0))
		elif t <= 0.0 and n_on < Rules.SYSTEMS:
			var on := fmod(Time.get_ticks_msec() / 1000.0, 0.6) < 0.36
			_panel(ui, Rect2(c + Vector2(-300, 64), Vector2(600, 100)))
			_txt(ui, font, c + Vector2(0, 108), "HOLD — POWER UP THE SHUTTLE", 32, Color(1.0, 0.3, 0.2) if on else Color(1.0, 0.6, 0.4))
			_txt(ui, font, c + Vector2(0, 146), "%d of %d systems on — the switches below" % [n_on, Rules.SYSTEMS], 17, Color(1.0, 0.85, 0.7))
		else:
			var sec := ceili(t)
			var ph := fmod(t, 1.0)
			_txt(ui, font, Vector2(vs.x / 2.0, vs.y * 0.44), "T-%d" % sec, int(110.0 + 40.0 * ph), Color(1.0, 0.82, 0.35, 0.55 + 0.45 * ph), 700.0)
			_panel(ui, Rect2(c + Vector2(-300, 64), Vector2(600, 100)))
			_txt(ui, font, c + Vector2(0, 102), "LAUNCH PREPARATION" if n_on < Rules.SYSTEMS else "ALL SYSTEMS GO", 28, Color(1.0, 0.85, 0.4) if n_on < Rules.SYSTEMS else Color(0.5, 1.0, 0.6))
			_txt(ui, font, c + Vector2(0, 140), ("Power up: %d / %d — Ignition Arm last" % [n_on, Rules.SYSTEMS]) if n_on < Rules.SYSTEMS else "%s — %d aboard" % [role, who], 17, Color(0.85, 0.95, 1.0))
		return
	if md == "lift":
		var ign := clk < HOLD_DOWN
		var on2 := fmod(Time.get_ticks_msec() / 1000.0, 0.3) < 0.2
		_panel(ui, Rect2(c + Vector2(-280, 64), Vector2(560, 100)))
		_txt(ui, font, c + Vector2(0, 108), "IGNITION" if ign else "LIFT-OFF!", 40, Color(1.0, 0.55, 0.2) if on2 else Color(1.0, 0.85, 0.4))
		_txt(ui, font, c + Vector2(0, 146), "Hold on — engines at full thrust" if ign else "%d m — %d m/s" % [roundi(r_loc.z), roundi(r_vel.z)], 18, Color(0.85, 0.95, 1.0))
		return
	if st != 2 or not shown: return
	var me_k: bool = md == "kfly" or (m.spectating != "" and m.spectating == m.rules.killer)
	var z := k_loc.z if me_k else r_loc.z
	var left := maxf(Rules.FLY_LEN - z, 0.0)
	var t := float(f.t)
	var urgent := t < 30.0
	var col := Color(0.55, 0.85, 1.0) if not urgent else Color(1.0, 0.45 + 0.25 * sin(Time.get_ticks_msec() / 160.0), 0.3)
	var box := Rect2(c + Vector2(-250, 62), Vector2(500, 122))
	_panel(ui, box)
	_txt(ui, font, c + Vector2(0, 88), "Rocket — to the Earth" if me_k else "To the Earth", 17, Color(0.8, 0.9, 1.0))
	_txt(ui, font, c + Vector2(0, 132), "%.1f km" % (left / 1000.0), 44, col)
	_txt(ui, font, c + Vector2(0, 162), "%d:%02d" % [int(ceil(t)) / 60, int(ceil(t)) % 60], 24, col)
	# the strip: Moon on the left, Earth on the right, the rocket and her on it
	var a := c + Vector2(-230, 178)
	var b := c + Vector2(230, 178)
	ui.draw_line(a, b, Color(1, 1, 1, 0.2), 5.0, true)
	var fr := clampf(r_loc.z / Rules.FLY_LEN, 0.0, 1.0)
	ui.draw_line(a, a.lerp(b, fr), Color(0.5, 0.85, 1.0), 5.0, true)
	ui.draw_circle(a, 6.0, Color(0.75, 0.75, 0.75))
	ui.draw_circle(b, 8.0, Color(0.3, 0.55, 1.0))
	ui.draw_circle(a.lerp(b, fr), 7.0, Color(1, 1, 1))
	if k_on: ui.draw_circle(a.lerp(b, clampf(k_loc.z / Rules.FLY_LEN, 0.0, 1.0)), 6.0, Color(1.0, 0.2, 0.15))
	# the speed and the boost, bottom left of the middle
	var spd := k_vel.z if me_k else r_vel.z
	var sp := Vector2(vs.x / 2.0 - 250.0, vs.y - 96.0)
	_panel(ui, Rect2(sp - Vector2(10, 40), Vector2(190, 84)))
	_txt(ui, font, sp + Vector2(85, -10), "%d" % roundi(spd), 34, Color(1, 1, 1), 180.0)
	_txt(ui, font, sp + Vector2(85, 14), "speed (max %d)" % roundi(KILLER_MAX if me_k else ROCKET_MAX), 13, Color(0.75, 0.85, 0.95), 180.0)
	if not me_k:
		var e := float(f.e)
		var bar := Rect2(sp + Vector2(0, 26), Vector2(170, 10))
		ui.draw_rect(bar, Color(1, 1, 1, 0.15))
		ui.draw_rect(Rect2(bar.position, Vector2(bar.size.x * e, bar.size.y)), Color(0.35, 0.75, 1.0) if not bool(f.b) else Color(0.6, 0.9, 1.0))
	if not me_k and m.rules.in_rocket(m.my_name): # what the crew feel, and (the pilot) the tank
		var gp := Vector2(vs.x / 2.0 + 70.0, vs.y - 96.0)
		_panel(ui, Rect2(gp - Vector2(10, 40), Vector2(170, 84)))
		var gcol := Color(1, 1, 1) if gee < 2.5 else Color(1.0, 0.6, 0.3)
		_txt(ui, font, gp + Vector2(75, -10), "%.1f G" % gee, 30, gcol, 160.0)
		if is_pilot():
			var low := fuel < 15.0
			var fcol := Color(0.45, 1.0, 0.55) if fuel > 35.0 else (Color(1.0, 0.8, 0.3) if not low else Color(1.0, 0.3 + 0.2 * sin(Time.get_ticks_msec() / 120.0), 0.2))
			var fb := Rect2(gp + Vector2(0, 26), Vector2(150, 10))
			ui.draw_rect(fb, Color(1, 1, 1, 0.15))
			ui.draw_rect(Rect2(fb.position, Vector2(fb.size.x * fuel / 100.0, fb.size.y)), fcol)
			_txt(ui, font, gp + Vector2(75, 14), ("FUEL %d%%" % roundi(fuel)) if fuel > 0.0 else "OUT OF FUEL — COASTING", 13, fcol, 160.0)
		else:
			_txt(ui, font, gp + Vector2(75, 14), "acceleration", 13, Color(0.75, 0.85, 0.95), 160.0)
	var dmg := float(f.kd) if me_k else float(f.dm)
	if dmg > 0.0:
		_txt(ui, font, c + Vector2(0, 214), "ENGINE DAMAGED", 24, Color(1.0, 0.35 + 0.25 * sin(Time.get_ticks_msec() / 90.0), 0.2))
	# the other ship: how far, and a bracket on it
	if k_on:
		var gap := r_loc.z - k_loc.z
		var msg := ""
		var mc := Color(1, 1, 1)
		if me_k:
			msg = "Rocket %d m ahead" % roundi(gap) if gap > 0.0 else "Rocket %d m behind" % roundi(-gap)
			mc = Color(1.0, 0.75, 0.4)
			_bracket(ui, rocket.global_position, Color(1.0, 0.75, 0.3), "ROCKET")
		else:
			msg = "The killer is %d m behind — 70 m and she has you" % roundi(gap) if gap > 0.0 else "The killer is ahead"
			mc = Color(1.0, 0.4, 0.3) if gap < 400.0 else Color(1.0, 0.75, 0.6)
			if gap < 250.0: msg = "SHE'S RIGHT BEHIND YOU! %d m" % roundi(gap)
			_bracket(ui, kship.global_position, Color(1.0, 0.25, 0.2), "KILLER")
		_txt(ui, font, c + Vector2(0, 240), msg, 22, mc)
	elif bool(f.ks) and not me_k:
		_txt(ui, font, c + Vector2(0, 240), "The killer is taking off after you!", 22, Color(1.0, 0.45, 0.3))
	# the big-meteor alarm
	if warn_t > 0.0 and warn_at != Vector3.INF:
		var on := fmod(Time.get_ticks_msec() / 1000.0, 0.4) < 0.24
		if on: _txt(ui, font, Vector2(vs.x / 2.0, vs.y * 0.47), "⚠ BIG METEOR AHEAD ⚠", 34, Color(1.0, 0.3, 0.2))
		_bracket(ui, warn_at, Color(1.0, 0.3, 0.2), "")
		ui.draw_rect(Rect2(Vector2.ZERO, vs), Color(1.0, 0.1, 0.05, 0.10 * warn_t / 3.0 * (1.0 if on else 0.4)), false, 18.0)
	if hit_flash > 0.0:
		ui.draw_rect(Rect2(Vector2.ZERO, vs), Color(1.0, 0.5, 0.25, 0.55 * hit_flash * hit_flash))
		ui.draw_rect(Rect2(Vector2.ZERO, vs), Color(1.0, 0.1, 0.05, 0.6 * hit_flash), false, 40.0 * hit_flash)
	if danger == 2: ui.draw_rect(Rect2(Vector2.ZERO, vs), Color(1.0, 0.05, 0.02, 0.18 + 0.12 * sin(Time.get_ticks_msec() / 80.0)), false, 26.0)
	if md == "fly" and m.rules.in_rocket(m.my_name): draw_nav(ui, Rect2(Vector2(20.0, 140.0), Vector2(250.0, 330.0)))
	# who does what
	var role := ""
	if md == "fly": role = "Stick steers, the lever sets your speed — dodge the meteors" if is_pilot() and is_boost() else ("Stick steers, the lever sets your speed — dodge the meteors" if is_pilot() else ("Boost when it's clear — %s steers" % str(f.pil) if is_boost() else "Passenger — %s steers" % str(f.pil)))
	elif md == "kfly": role = "Get within 70 m of the rocket — stay out of its exhaust"
	if role != "": _txt(ui, font, Vector2(vs.x / 2.0, vs.y - 28.0), role, 16, Color(0.85, 0.9, 1.0))
	if md == "fly" and is_pilot(): _draw_lever(ui, vs)

func _panel(ui: CanvasItem, r: Rect2) -> void:
	ui.draw_rect(r, Color(0.02, 0.03, 0.06, 0.72))
	ui.draw_rect(r, Color(0.4, 0.6, 1.0, 0.55), false, 2.0)

func _txt(ui: CanvasItem, font: Font, at: Vector2, t: String, size: int, col: Color, width := 700.0) -> void:
	ui.draw_string_outline(font, at - Vector2(width / 2.0, 0), t, HORIZONTAL_ALIGNMENT_CENTER, width, size, 6, Color(0, 0, 0, 0.8))
	ui.draw_string(font, at - Vector2(width / 2.0, 0), t, HORIZONTAL_ALIGNMENT_CENTER, width, size, col)

## Corners round a point in the world on the screen (or an arrow at the edge if it is behind).
func _bracket(ui: CanvasItem, w: Vector3, col: Color, label: String) -> void:
	if not cam.current: return
	var vs := ui.get_viewport_rect().size
	var behind := cam.is_position_behind(w)
	var sp := cam.unproject_position(w)
	if behind or not Rect2(Vector2.ZERO, vs).has_point(sp):
		var mid := vs / 2.0
		var d := (sp - mid) * (-1.0 if behind else 1.0)
		if d.length() < 1.0: d = Vector2(0, 1)
		var e := mid + d.normalized() * minf(vs.x, vs.y) * 0.42
		var n := d.normalized()
		ui.draw_colored_polygon(PackedVector2Array([e + n * 16.0, e - n * 8.0 + n.orthogonal() * 10.0, e - n * 8.0 - n.orthogonal() * 10.0]), col)
		return
	var s := 22.0
	for k in 4:
		var dx := -1.0 if k % 2 == 0 else 1.0
		var dy := -1.0 if k < 2 else 1.0
		var cn := sp + Vector2(dx, dy) * s
		ui.draw_line(cn, cn - Vector2(dx * 9.0, 0), col, 3.0)
		ui.draw_line(cn, cn - Vector2(0, dy * 9.0), col, 3.0)
	if label != "": _txt(ui, Net.font, sp + Vector2(0, -30), label, 14, col, 200.0)

## The boost button for whoever has it (the second one aboard, or the pilot flying alone).
func buttons(vs: Vector2) -> Array:
	var md := me_mode()
	var out := []
	if md in ["pad", "lift", "fly"] and m.rules.in_rocket(m.my_name):
		out.append([Vector2(vs.x - 120.0, vs.y - 330.0), 44.0, "Outside" if inside else "Inside", "fview", true, "eye"])
	if md == "pad" and m.rules.in_rocket(m.my_name): # the startup panel: four switches, the ignition arm last
		var sysb := int(_fl().get("sys", 0))
		for i in Rules.SYSTEMS:
			var done := (sysb & (1 << i)) != 0
			var can := not done and (i < Rules.SYSTEMS - 1 or (sysb & 7) == 7)
			out.append([Vector2(vs.x - 160.0 - float(Rules.SYSTEMS - 1 - i) * 132.0, vs.y - 110.0), 54.0,
				("✓ " if done else "") + str(SYS_NAMES[i]), "sys%d" % i, can, SYS_ICONS[i]])
	if md != "fly" or not is_boost(): return out
	var f := _fl()
	var on := bool(f.b)
	out.append([Vector2(vs.x - 150.0, vs.y - 150.0), 70.0, "Boost off" if on else ("Boost" if float(f.e) > 0.1 else "Charging"), "fboost", float(f.e) > 0.1 or on, "nitro"])
	return out

# ---------------- the pilot's throttle lever ----------------
func lever_on() -> bool:
	return m.rules != null and is_pilot() and me_mode() == "fly"

func lever_rect(vs: Vector2) -> Rect2:
	return Rect2(vs.x - 330.0, vs.y - 340.0, 84.0, 300.0)

## A touch on the lever: it stays where it is let go, like a real throttle. Returns true if it was the lever's.
func lever_input(e: InputEvent) -> bool:
	if not lever_on():
		lever_id = -2
		return false
	var r := lever_rect(m.get_viewport().get_visible_rect().size)
	var grab := r.grow(26.0)
	if e is InputEventScreenTouch:
		if e.pressed and lever_id == -2 and grab.has_point(e.position):
			lever_id = e.index
			_lever_set(e.position.y, r)
			return true
		if not e.pressed and e.index == lever_id:
			lever_id = -2
			return true
	elif e is InputEventScreenDrag and e.index == lever_id:
		_lever_set(e.position.y, r)
		return true
	elif e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		if e.pressed and lever_id == -2 and grab.has_point(e.position):
			lever_id = -1
			_lever_set(e.position.y, r)
			return true
		if not e.pressed and lever_id == -1:
			lever_id = -2
			return true
	elif e is InputEventMouseMotion and lever_id == -1:
		_lever_set(e.position.y, r)
		return true
	return false

func _lever_set(y: float, r: Rect2) -> void:
	var was := throttle
	throttle = clampf(1.0 - (y - r.position.y - 22.0) / (r.size.y - 44.0), 0.0, 1.0)
	if int(was * 10.0) != int(throttle * 10.0): NFHaptics.pulse("tick")

func _draw_lever(ui: CanvasItem, vs: Vector2) -> void:
	var r := lever_rect(vs)
	var font: Font = Net.font
	_panel(ui, r)
	var top := r.position.y + 22.0
	var bot := r.end.y - 22.0
	var x := r.get_center().x
	ui.draw_line(Vector2(x, top), Vector2(x, bot), Color(1, 1, 1, 0.18), 10.0, true)
	var hy := lerpf(bot, top, throttle)
	ui.draw_line(Vector2(x, bot), Vector2(x, hy), Color(0.45, 0.8, 1.0, 0.85), 10.0, true)
	for i in 5: # ticks every quarter
		var ty := lerpf(bot, top, float(i) / 4.0)
		ui.draw_line(Vector2(r.position.x + 10.0, ty), Vector2(r.position.x + 22.0, ty), Color(1, 1, 1, 0.45), 2.0)
	var real := clampf(r_vel.z / CRUISE, 0.0, 1.2) # where the speed has got to (it follows the lever slowly)
	var ry := lerpf(bot, top, minf(real, 1.0))
	ui.draw_line(Vector2(r.end.x - 22.0, ry), Vector2(r.end.x - 8.0, ry), Color(1.0, 0.8, 0.3), 3.0)
	ui.draw_rect(Rect2(Vector2(x - 30.0, hy - 13.0), Vector2(60.0, 26.0)), Color(0.85, 0.9, 1.0, 0.95))
	ui.draw_rect(Rect2(Vector2(x - 30.0, hy - 13.0), Vector2(60.0, 26.0)), Color(0.2, 0.45, 0.8), false, 2.0)
	_txt(ui, font, Vector2(x, hy + 6.0), "%d%%" % roundi(throttle * 100.0), 14, Color(0.05, 0.1, 0.2), 80.0)
	_txt(ui, font, Vector2(x, r.position.y - 10.0), "THROTTLE", 14, Color(0.8, 0.9, 1.0), 120.0)
	_txt(ui, font, Vector2(x, r.end.y + 20.0), "→ %d" % roundi(rocket_target()), 14, Color(1.0, 0.85, 0.5), 120.0)

func press(id: String) -> void:
	if id.begins_with("sys"):
		m._ev({"k": "sys", "i": int(id.substr(3))})
		if m.has_method("_sfx"): m._sfx("btn_clunk%d" % randi_range(0, 11), null, 0.0)
		NFHaptics.pulse("tick")
	if id == "fview":
		inside = not inside
		look = Vector2.ZERO
		if m.has_method("_sfx"): m._sfx("btn_clunk%d" % randi_range(0, 11), null, -4.0)
		NFHaptics.pulse("tick")
	if id == "fboost":
		if m.has_method("_sfx"): m._sfx("btn_beep%d" % randi_range(0, 11), null, -2.0)
		var f := _fl()
		m._ev({"k": "boost", "on": not bool(f.b)})
		NFHaptics.pulse("tick")
