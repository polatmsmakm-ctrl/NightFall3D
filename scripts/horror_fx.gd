extends Node3D
## The PC's horror effects (made by main only when Gfx.pc, so the phone never runs any of this):
##  - bloody footprints: a hurt survivor, or anyone who walks through fresh blood, leaves left / right
##    shoe prints that dry and fade
##  - flowing blood: thin runs that creep down a wall from every splash on it (NFBlood's "wall"
##    marks), down the gallows post while someone hangs there, and a run of drops falling from a
##    hooked survivor
##  - ambient life: dust motes round the camera that only show where a lamp or a torch lights them,
##    moths round the nearest lamps, more leaves on the forest and the village, and gusts of wind that
##    push the grass, the leaves, the trees and the particles (nothing of it on the Moon; no moths in
##    the car park or the Empty Quarter's daylight)
##  - breakable props: a broken pallet bursts into planks, and a few crates and barrels on each map
##    (seeded from the layout, the same on every PC) shatter when the killer swings at one or her car
##    hits it. All local: nothing is sent, nothing changes in the rules.

var world: NightWorld
var main: Node
var blood: NFBlood

# --- footprints ---
const PRINT_CAP := 140
const PRINT_LIFE := 70.0
const STRIDE := 0.68
var prints_mm: MultiMesh
var _p_born: PackedFloat32Array = []
var _p_str: PackedFloat32Array = []
var _p_left: PackedByteArray = []
var _p_next := 0
var _p_n := 0
var _walk := {}            # name -> {last: Vector3, d: float, left: bool, wet: int}
var prints := 0            # laid this round (tests)

# --- trickles ---
const RUN_CAP := 90
const RUN_LIFE := 90.0
var runs_mm: MultiMesh
var _r_born: PackedFloat32Array = []
var _r_grow: PackedFloat32Array = []
var _r_xf: Array = []
var _r_next := 0
var _r_n := 0
var _wall_seen := 0        # NFBlood's wall marks already given runs
var trickles := 0          # laid this round (tests)
var _post_done := {}       # hook index -> laid its runs this hanging
var _drip := {}            # survivor name -> GPUParticles3D under them on the hook

# --- ambient ---
var motes: GPUParticles3D
var _motes_pm: ParticleProcessMaterial
var moths_mm: MultiMesh
const MOTH_LAMPS := 6
const MOTHS := 7
var _moth_lamps: Array = []  # Vector3 per slot (INF: none)
var _moth_ph: PackedFloat32Array = []
var _lamp_t := 0.0
var gust := 0.0
var gust_dir := Vector2(1, 0)
var _gust_t := 4.0
var _gust_life := 0.0
var _gust_len := 3.0
var _leaf_g := Vector3.ZERO
var _dust_g := Vector3.ZERO
var moths_live := 0         # moths drawn (tests)

# --- breakables ---
var props: Array = []        # {body, at, kind, broken}
var _pieces: Array = []      # {b: RigidBody3D, t}
var _pallets_prev: Array = []
var _car_prev := Vector3.INF
var broken := 0              # props shattered (tests)
var planks := 0              # pallet bursts (tests)

var _t := 0.0
var _mats := {}

func setup(w: NightWorld, m: Node) -> void:
	world = w
	main = m
	blood = m.get("blood")
	name = "HorrorFX"
	_build_prints()
	_build_runs()
	if world.map_id != "moon":
		_build_motes()
		if not world.map_id in ["garage", "rubkhali"]: _build_moths()
		if world.map_id in ["forest", "village"] and world.leaves and world.leaves.emitting:
			world.leaves.amount = maxi(world.leaves.amount * 3, 60) # more leaves on the PC
		if world.leaves and world.leaves.process_material:
			_leaf_g = (world.leaves.process_material as ParticleProcessMaterial).gravity
		var dust = world.get("dust")
		if dust is GPUParticles3D and (dust as GPUParticles3D).process_material:
			_dust_g = ((dust as GPUParticles3D).process_material as ParticleProcessMaterial).gravity
		if not world.map_id in ["garage"]: _build_props()

# ---------------------------------------------------------------- footprints

func _print_shader() -> Shader:
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
varying vec4 cd;
float h(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
void vertex() { cd = INSTANCE_CUSTOM; }
void fragment() {
	vec2 p = UV * 2.0 - 1.0;      // x across the shoe, y from the toe (-1) to the heel (+1)
	if (cd.r > 0.5) p.x = -p.x;   // the left shoe mirrors the right
	float fore = length(vec2((p.x + 0.06) / 0.88, (p.y + 0.36) / 0.62));
	float heel = length(vec2((p.x - 0.04) / 0.66, (p.y - 0.64) / 0.33));
	float arch = length(vec2((p.x + 0.22) / 0.5, (p.y - 0.18) / 0.36));
	float shape = min(min(fore, heel), arch);
	float sole = smoothstep(1.0, 0.82, shape);
	float tread = 0.55 + 0.45 * step(0.45, fract(p.y * 6.5 + h(floor(p * 9.0)) * 0.3));
	float patchy = 0.55 + 0.45 * h(floor(UV * 18.0) + cd.g);
	float a = sole * tread * patchy * cd.g * cd.a;
	if (a < 0.02) discard;
	vec3 fresh = vec3(0.22, 0.005, 0.01);
	vec3 dry = vec3(0.09, 0.025, 0.02);
	ALBEDO = mix(fresh, dry, cd.b);
	ROUGHNESS = mix(0.18, 0.85, cd.b);
	SPECULAR = 0.6;
	ALPHA = clamp(a, 0.0, 0.92);
}
"""
	return s

func _build_prints() -> void:
	prints_mm = MultiMesh.new()
	prints_mm.transform_format = MultiMesh.TRANSFORM_3D
	prints_mm.use_custom_data = true
	var pm := PlaneMesh.new()
	pm.size = Vector2(0.11, 0.28)
	prints_mm.mesh = pm
	prints_mm.instance_count = PRINT_CAP
	prints_mm.visible_instance_count = 0
	_p_born.resize(PRINT_CAP); _p_str.resize(PRINT_CAP); _p_left.resize(PRINT_CAP)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = prints_mm
	var sm := ShaderMaterial.new()
	sm.shader = _print_shader()
	mi.material_override = sm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 900, 4000))
	add_child(mi)

## Every survivor every frame (main._blood_trail): kind 1 hurt, 2 down, 0 fine.
func step(n: String, feet: Vector3, kind: int) -> void:
	var st: Dictionary = _walk.get(n, {})
	if st.is_empty() or (st.last as Vector3).distance_to(feet) > 3.0: # new, or a jump (a hook, a car)
		_walk[n] = {"last": feet, "d": 0.0, "left": false, "wet": 0}
		return
	var mv := feet - (st.last as Vector3)
	mv.y = 0.0
	st.last = feet
	if kind == 2 or mv.length() < 0.001: return
	st.d = float(st.d) + mv.length()
	if float(st.d) < STRIDE: return
	st.d = 0.0
	st.left = not bool(st.left)
	# fresh blood under the feet soaks the soles for the next eight steps
	if blood and _wet_under(feet): st.wet = 8
	var strength := 0.0
	if kind == 1: strength = randf_range(0.45, 0.8)
	if int(st.wet) > 0:
		strength = maxf(strength, 0.3 + 0.08 * int(st.wet))
		st.wet = int(st.wet) - 1
	if strength <= 0.0: return
	var dir := mv.normalized()
	var right := Vector3(dir.z, 0, -dir.x)
	lay_print(feet + right * (0.11 if bool(st.left) else -0.11) - dir * 0.05, dir, bool(st.left), strength)

func _wet_under(feet: Vector3) -> bool:
	var s: Dictionary = blood.sets.get("pool", {})
	if s.is_empty(): return false
	var n := int(s.n)
	var cap := int(s.cap)
	for k in mini(n, 40):
		var i := (int(s.next) - 1 - k + cap) % cap
		if s.xf[i] == null: continue
		var t: Transform3D = s.xf[i]
		var r := float(s.size[i]) * 0.5
		if t.origin.distance_squared_to(feet) < r * r and blood._clock - float(s.born[i]) < NFBlood.MARK_LIFE * 0.35:
			return true
	return false

func _ray(a: Vector3, b: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(a, b, 1)
	var ex: Array[RID] = []
	var bd = main.get("body") if main else null
	if bd is CollisionObject3D: ex.append((bd as CollisionObject3D).get_rid())
	q.exclude = ex
	return get_world_3d().direct_space_state.intersect_ray(q)

func lay_print(at: Vector3, dir: Vector3, left: bool, strength: float) -> void:
	var hit := _ray(at + Vector3(0, 0.6, 0), at + Vector3(0, -1.6, 0))
	if hit.is_empty(): return
	var up: Vector3 = (hit.normal as Vector3).normalized()
	if up.y < 0.5: return
	var fwd := (dir - up * dir.dot(up)).normalized()
	if fwd.length() < 0.1: fwd = Vector3.FORWARD
	var x := up.cross(fwd).normalized()
	# the plane's +z (UV y) runs to the heel: point it back along the walk
	var b := Basis(x, up, -fwd).rotated(up, randf_range(-0.12, 0.12))
	var i := _p_next
	_p_next = (_p_next + 1) % PRINT_CAP
	_p_n = mini(_p_n + 1, PRINT_CAP)
	prints_mm.set_instance_transform(i, Transform3D(b, (hit.position as Vector3) + up * randf_range(0.006, 0.016)))
	_p_born[i] = _t
	_p_str[i] = strength
	_p_left[i] = 1 if left else 0
	prints_mm.visible_instance_count = _p_n
	_p_custom(i)
	prints += 1

func _p_custom(i: int) -> void:
	var age := _t - _p_born[i]
	var dry := clampf(age / (PRINT_LIFE * 0.4), 0.0, 1.0)
	var life := clampf((PRINT_LIFE - age) / (PRINT_LIFE * 0.3), 0.0, 1.0)
	prints_mm.set_instance_custom_data(i, Color(float(_p_left[i]), _p_str[i], dry, life))

# ---------------------------------------------------------------- flowing blood

func _run_shader() -> Shader:
	var s := Shader.new()
	s.code = """
shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled;
varying vec4 cd;
void vertex() { cd = INSTANCE_CUSTOM; }
void fragment() {
	float y = UV.y;                  // 0 where it starts, 1 the furthest it can run
	if (y > cd.r) discard;           // it creeps down over its life
	float wob = 0.5 + 0.18 * sin(y * 23.0 + cd.g * 40.0) + 0.1 * sin(y * 57.0 + cd.g * 13.0);
	float w = mix(1.0, 0.45, y) * wob;          // thick where the splash fed it, thinner below
	float tip = smoothstep(0.06, 0.0, cd.r - y);  // the bead at the running end
	w = max(w, tip * 0.95);
	float m = smoothstep(w * 0.5, w * 0.5 - 0.12, abs(UV.x - 0.5));
	float a = m * cd.a;
	if (a < 0.02) discard;
	vec3 fresh = vec3(0.26, 0.004, 0.01);
	vec3 dry = vec3(0.1, 0.02, 0.018);
	ALBEDO = mix(fresh, dry, cd.b);
	ROUGHNESS = mix(0.08, 0.8, cd.b);
	SPECULAR = 0.7;
	ALPHA = clamp(a, 0.0, 0.95);
}
"""
	return s

func _build_runs() -> void:
	runs_mm = MultiMesh.new()
	runs_mm.transform_format = MultiMesh.TRANSFORM_3D
	runs_mm.use_custom_data = true
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	q.center_offset = Vector3(0, -0.5, 0) # its top edge at the origin, it hangs down local -y
	runs_mm.mesh = q
	runs_mm.instance_count = RUN_CAP
	runs_mm.visible_instance_count = 0
	_r_born.resize(RUN_CAP); _r_grow.resize(RUN_CAP)
	_r_xf.resize(RUN_CAP)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = runs_mm
	var sm := ShaderMaterial.new()
	sm.shader = _run_shader()
	mi.material_override = sm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 900, 4000))
	add_child(mi)

## A run of blood from `at` on a surface facing `normal`, down it as far as `length` (or the ground),
## `width` across, creeping there over `grow` seconds.
func trickle(at: Vector3, normal: Vector3, length: float, width: float, grow: float) -> void:
	var nz := normal.normalized()
	var down := Vector3.DOWN - nz * Vector3.DOWN.dot(nz)
	if down.length() < 0.2: return # a floor or a ceiling: blood does not run on those
	down = down.normalized()
	# stop at the ground under it
	var g := _ray(at + nz * 0.05, at + nz * 0.05 + down * length)
	if not g.is_empty(): length = maxf(0.05, at.distance_to(g.position) - 0.02)
	var x := (-down).cross(nz).normalized()
	var b := Basis(x * width, -down * length, nz)
	var i := _r_next
	_r_next = (_r_next + 1) % RUN_CAP
	_r_n = mini(_r_n + 1, RUN_CAP)
	runs_mm.set_instance_transform(i, Transform3D(b, at + nz * randf_range(0.01, 0.02)))
	_r_born[i] = _t
	_r_grow[i] = maxf(grow, 0.5)
	_r_xf[i] = randf()
	runs_mm.visible_instance_count = _r_n
	_r_custom(i)
	trickles += 1

## How far down its full length run `i` has crept (0..1).
func run_reach(i: int) -> float:
	var k := clampf((_t - _r_born[i]) / _r_grow[i], 0.0, 1.0)
	return 1.0 - pow(1.0 - k, 2.2) # fast at first, slowing as it thins

func _r_custom(i: int) -> void:
	var age := _t - _r_born[i]
	var reach := run_reach(i)
	var dry := clampf((age - _r_grow[i]) / (RUN_LIFE * 0.4), 0.0, 1.0)
	var life := clampf((RUN_LIFE - age) / (RUN_LIFE * 0.25), 0.0, 1.0)
	runs_mm.set_instance_custom_data(i, Color(reach, float(_r_xf[i]), dry, life))

## New splashes on walls (NFBlood's "wall" marks) start runs down them.
func _watch_walls() -> void:
	if blood == null: return
	var s: Dictionary = blood.sets.get("wall", {})
	if s.is_empty(): return
	var cap := int(s.cap)
	var nxt := int(s.next)
	var fresh := (nxt - _wall_seen + cap) % cap # how many were added since the last look
	_wall_seen = nxt
	for k in fresh:
		var i := (nxt - 1 - k + cap) % cap
		if s.xf[i] == null: continue
		var t: Transform3D = s.xf[i]
		var up := t.basis.y.normalized() # the wall's normal
		var sz := float(s.size[i])
		var along := up.cross(Vector3.UP).normalized()
		for r in randi_range(2, 4):
			var off := along * randf_range(-0.35, 0.35) * sz + Vector3.DOWN * randf_range(0.0, 0.2) * sz
			trickle(t.origin + off, up, randf_range(0.35, 1.4), randf_range(0.018, 0.04), randf_range(5.0, 14.0))

## Someone on a hook: runs down the gallows post behind them, and drops falling from them.
func _watch_hooks() -> void:
	var rules = main.get("rules") if main else null
	if rules == null: return
	var hung := {}
	for n in rules.s:
		var sv: Dictionary = rules.s[n]
		if str(sv.get("hp", "")) != "hooked": continue
		var hi := int(sv.get("hook_i", -1))
		hung[n] = true
		if hi >= 0 and hi < world.hook_points.size() and not _post_done.has(hi):
			_post_done[hi] = true
			var hp: Vector3 = world.hook_points[hi]
			for k in 3: # the post's front face: a ray from above the hook back toward it
				var a := hp + Vector3(randf_range(-0.12, 0.12), randf_range(2.0, 2.6), 0.0)
				var hit := _ray(a, a + Vector3(0, 0, NightWorld.HOOK_POST_Z - 0.6))
				if not hit.is_empty() and absf((hit.normal as Vector3).y) < 0.5:
					trickle(hit.position, hit.normal, randf_range(1.2, 2.4), randf_range(0.02, 0.045), randf_range(10.0, 22.0))
		if not _drip.has(n):
			_drip[n] = _make_drip()
			add_child(_drip[n])
		var p: GPUParticles3D = _drip[n]
		var at: Vector3 = main.call("_pos_of", n)
		p.global_position = at + Vector3(0, world.hook_hang_y + 0.75, 0.05)
		p.emitting = true
	for n in _drip.keys():
		if not hung.has(n):
			(_drip[n] as GPUParticles3D).emitting = false
	for hi in _post_done.keys(): # the hook empty again: next time it runs again
		var still := false
		for n in rules.s:
			if str(rules.s[n].get("hp", "")) == "hooked" and int(rules.s[n].get("hook_i", -1)) == int(hi): still = true
		if not still: _post_done.erase(hi)

func _make_drip() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	m.emission_sphere_radius = 0.07
	m.direction = Vector3.DOWN
	m.spread = 4.0
	m.initial_velocity_min = 0.1; m.initial_velocity_max = 0.4
	m.gravity = Vector3(0, -9.8, 0)
	m.scale_min = 0.6; m.scale_max = 1.3
	p.process_material = m
	var q := QuadMesh.new()
	q.size = Vector2(0.009, 0.05)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.3, 0.008, 0.012)
	mat.roughness = 0.05
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
	mat.billboard_keep_scale = true
	q.material = mat
	p.draw_pass_1 = q
	p.amount = 16
	p.lifetime = 0.6
	p.local_coords = false
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-1, -3, -1), Vector3(2, 4, 2))
	return p

# ---------------------------------------------------------------- ambient life

func _build_motes() -> void:
	motes = GPUParticles3D.new()
	var m := ParticleProcessMaterial.new()
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	m.emission_box_extents = Vector3(7, 2.6, 7)
	m.direction = Vector3.UP
	m.spread = 180.0
	m.initial_velocity_min = 0.0; m.initial_velocity_max = 0.05
	m.gravity = Vector3(0, -0.015, 0)
	m.turbulence_enabled = true
	m.turbulence_noise_strength = 0.4
	m.turbulence_noise_speed_random = 0.3
	m.turbulence_influence_min = 0.02; m.turbulence_influence_max = 0.06
	m.scale_min = 0.5; m.scale_max = 1.4
	_motes_pm = m
	motes.process_material = m
	var q := QuadMesh.new()
	q.size = Vector2(0.011, 0.011)
	var mat := StandardMaterial3D.new() # lit, not glowing: they show where a lamp or a torch falls
	mat.albedo_color = Color(0.85, 0.8, 0.7, 0.5)
	mat.albedo_texture = NFUI.soft_dot()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.roughness = 1.0
	mat.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	q.material = mat
	motes.draw_pass_1 = q
	motes.amount = int(900 * Gfx.particles_k())
	motes.lifetime = 12.0
	motes.preprocess = 12.0
	motes.local_coords = false
	motes.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	motes.visibility_aabb = AABB(Vector3(-9, -4, -9), Vector3(18, 8, 18))
	add_child(motes)

func _build_moths() -> void:
	moths_mm = MultiMesh.new()
	moths_mm.transform_format = MultiMesh.TRANSFORM_3D
	var q := QuadMesh.new()
	q.size = Vector2(0.05, 0.035)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.55, 0.44, 0.9)
	mat.albedo_texture = NFUI.soft_dot()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.emission_enabled = true # they glow a little in the lamp they circle
	mat.emission = Color(1.0, 0.85, 0.6)
	mat.emission_energy_multiplier = 0.35
	q.material = mat
	moths_mm.mesh = q
	moths_mm.instance_count = MOTH_LAMPS * MOTHS
	moths_mm.visible_instance_count = 0
	_moth_ph.resize(MOTH_LAMPS * MOTHS * 3)
	for i in _moth_ph.size(): _moth_ph[i] = randf() * TAU
	_moth_lamps.resize(MOTH_LAMPS)
	_moth_lamps.fill(Vector3.INF)
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = moths_mm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.custom_aabb = AABB(Vector3(-2000, -200, -2000), Vector3(4000, 900, 4000))
	add_child(mi)

func _cam() -> Vector3:
	var c := get_viewport().get_camera_3d()
	return c.global_position if c else Vector3.ZERO

func _pick_lamps() -> void:
	var cp := _cam()
	var best: Array = []
	for e in world.amb_lights:
		var l: Light3D = e[0]
		if l == null or not is_instance_valid(l) or not l.is_visible_in_tree() or l.light_energy < 0.15: continue
		var lp := l.global_position
		var d := lp.distance_to(cp)
		if d > 40.0: continue
		best.append([d, lp])
	best.sort_custom(func(a, b): return float(a[0]) < float(b[0]))
	for k in MOTH_LAMPS:
		_moth_lamps[k] = (best[k][1] as Vector3) if k < best.size() else Vector3.INF

func _step_moths() -> void:
	if moths_mm == null: return
	var n := 0
	for k in MOTH_LAMPS:
		var lp: Vector3 = _moth_lamps[k]
		if lp == Vector3.INF: continue
		for j in MOTHS:
			var id := (k * MOTHS + j) * 3
			var a := _t * (1.6 + 0.35 * sin(_moth_ph[id + 1])) + _moth_ph[id]
			var r := 0.35 + 0.25 * sin(_t * 0.7 + _moth_ph[id + 2])
			var pos := lp + Vector3(cos(a) * r, sin(_t * 2.3 + _moth_ph[id + 1]) * 0.22 - 0.05, sin(a * 1.13) * r)
			pos += Vector3(sin(_t * 17.0 + _moth_ph[id]), sin(_t * 13.0 + _moth_ph[id + 2]), cos(_t * 15.0 + _moth_ph[id + 1])) * 0.025 # the jitter of a moth
			pos += Vector3(gust_dir.x, 0, gust_dir.y) * gust * 0.18
			var flap := 0.35 + 0.65 * absf(sin(_t * 38.0 + _moth_ph[id]))
			moths_mm.set_instance_transform(n, Transform3D(Basis().scaled(Vector3(flap, 1.0, 1.0)), pos))
			n += 1
	moths_mm.visible_instance_count = n
	moths_live = n

## Gusts: every 6-15 s the wind gets up for a few seconds, from a direction that turns slowly.
func _step_wind(dt: float) -> void:
	if world.map_id == "moon": return
	_gust_t -= dt
	if _gust_t <= 0.0 and _gust_life <= 0.0:
		_gust_len = randf_range(2.2, 4.5)
		_gust_life = _gust_len
		var a := atan2(gust_dir.y, gust_dir.x) + randf_range(-0.7, 0.7)
		gust_dir = Vector2(cos(a), sin(a))
		_gust_t = randf_range(6.0, 15.0)
	if _gust_life > 0.0:
		_gust_life -= dt
		var k := 1.0 - _gust_life / _gust_len
		gust = sin(clampf(k, 0.0, 1.0) * PI) * (0.75 + 0.25 * sin(_t * 5.0)) # up, a flutter, down
	else:
		gust = 0.0
	var mats: Dictionary = world.get("_mat")
	for key in ["grass", "foliage", "palm"]:
		var sm = mats.get(key) if mats else null
		if sm is ShaderMaterial:
			(sm as ShaderMaterial).set_shader_parameter("gust", gust)
			(sm as ShaderMaterial).set_shader_parameter("gust_dir", gust_dir)
	var push := Vector3(gust_dir.x, 0.0, gust_dir.y) * gust
	if world.leaves and world.leaves.process_material:
		(world.leaves.process_material as ParticleProcessMaterial).gravity = _leaf_g + push * 3.2 + Vector3(0, gust * 0.4, 0)
	var dust = world.get("dust")
	if dust is GPUParticles3D and (dust as GPUParticles3D).process_material:
		((dust as GPUParticles3D).process_material as ParticleProcessMaterial).gravity = _dust_g + push * 1.6
	if _motes_pm: _motes_pm.gravity = Vector3(0, -0.015, 0) + push * 0.35

# ---------------------------------------------------------------- breakable props

func _mat(key: String, col: Color, rough: float, metal := 0.0) -> StandardMaterial3D:
	if _mats.has(key): return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.metallic = metal
	_mats[key] = m
	return m

func _wood() -> Material:
	var mats: Dictionary = world.get("_mat")
	return mats.wood if mats and mats.has("wood") else _mat("wood", Color(0.2, 0.14, 0.09), 0.85)

func _metal() -> Material:
	return _mat("barrel", Color(0.22, 0.07, 0.04), 0.6, 0.55)

func _build_props() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(world.layout_seed) * 7919 + 1301 # the same spots on every PC in the room
	for k in 10:
		var at := world._free_spot(rng, 1.4)
		if at == Vector3.INF: continue
		var crate := rng.randf() < 0.6
		var b := StaticBody3D.new()
		b.position = at
		b.rotation.y = rng.randf() * TAU
		var cs := CollisionShape3D.new()
		var mi := MeshInstance3D.new()
		if crate:
			var s := rng.randf_range(0.75, 1.0)
			var sh := BoxShape3D.new(); sh.size = Vector3(s, s, s)
			cs.shape = sh; cs.position.y = s * 0.5
			var bm := BoxMesh.new(); bm.size = Vector3(s, s, s); bm.material = _wood()
			mi.mesh = bm; mi.position.y = s * 0.5
			for e in 4: # the frame's edges, darker
				var em := MeshInstance3D.new()
				var eb := BoxMesh.new(); eb.size = Vector3(s + 0.02, 0.08, 0.08); eb.material = _mat("frame", Color(0.08, 0.055, 0.035), 0.9)
				em.mesh = eb
				em.position = Vector3(0, 0.04 if e < 2 else s - 0.04, (s * 0.5 - 0.03) * (1 if e % 2 == 0 else -1))
				b.add_child(em)
		else:
			var sh := CylinderShape3D.new(); sh.radius = 0.32; sh.height = 0.95
			cs.shape = sh; cs.position.y = 0.475
			var cm := CylinderMesh.new(); cm.top_radius = 0.3; cm.bottom_radius = 0.3; cm.height = 0.95; cm.radial_segments = 16
			cm.material = _metal()
			mi.mesh = cm; mi.position.y = 0.475
			for ry in [0.18, 0.77]: # the hoops
				var hm := MeshInstance3D.new()
				var hc := CylinderMesh.new(); hc.top_radius = 0.315; hc.bottom_radius = 0.315; hc.height = 0.05; hc.radial_segments = 16
				hc.material = _mat("hoop", Color(0.06, 0.05, 0.05), 0.5, 0.8)
				hm.mesh = hc; hm.position.y = ry
				b.add_child(hm)
		b.add_child(cs)
		b.add_child(mi)
		add_child(b)
		props.append({"body": b, "at": at, "kind": "crate" if crate else "barrel", "broken": false})

func _watch_breaks(dt: float) -> void:
	# who can break things: the killer here (swinging) or on another phone (the swing clip), her car
	var hitters: Array = [] # [pos, fwd, reach]
	if str(main.get("my_role")) == "killer":
		var at := float(main.get("attack_t"))
		var bd = main.get("body")
		var rg = main.get("rig")
		if at > 0.3 and at < 0.95 and is_instance_valid(bd) and is_instance_valid(rg):
			hitters.append([(bd as Node3D).global_position, Basis(Vector3.UP, (rg as Node3D).rotation.y) * Vector3(0, 0, 1), 2.1])
	var rem: Dictionary = main.get("remotes")
	for n in rem:
		var r: Dictionary = rem[n]
		if str(r.get("role", "")) != "killer": continue
		var rg = r.get("rig")
		var nd = r.get("node")
		if is_instance_valid(rg) and is_instance_valid(nd) and str(rg.get("current")) == "attack":
			hitters.append([(nd as Node3D).global_position, (rg as Node3D).global_basis.z.normalized(), 2.1])
	var car = main.get("car")
	if is_instance_valid(car) and (car as Node3D).is_visible_in_tree():
		var cp := (car as Node3D).global_position
		if _car_prev != Vector3.INF and dt > 0.0:
			var v := (cp - _car_prev) / dt
			v.y = 0.0
			if v.length() > 3.0 and v.length() < 40.0: hitters.append([cp, v.normalized(), 2.9, true]) # (not a jump: a parked-car swap)
		_car_prev = cp
	for pr in props:
		if pr.broken: continue
		var at: Vector3 = pr.at
		for h in hitters:
			var to: Vector3 = at - (h[0] as Vector3)
			to.y = 0.0
			var d := to.length()
			if d > float(h[2]): continue
			if h.size() < 4 and d > 0.6 and (h[1] as Vector3).dot(to.normalized()) < 0.2: continue # behind her
			shatter(pr, to.normalized() if d > 0.01 else (h[1] as Vector3))
			break

## A crate or a barrel bursts: planks or staves flying away from the blow, splinters, then they lie
## a while and sink away.
func shatter(pr: Dictionary, away: Vector3) -> void:
	pr.broken = true
	broken += 1
	var b: StaticBody3D = pr.body
	var at: Vector3 = pr.at
	b.visible = false
	for ch in b.get_children():
		if ch is CollisionShape3D: (ch as CollisionShape3D).set_deferred("disabled", true)
	var crate: bool = pr.kind == "crate"
	var mat := _wood() if crate else _metal()
	for k in (9 if crate else 8):
		var size := Vector3(randf_range(0.5, 0.95), 0.03, randf_range(0.09, 0.15)) if crate else Vector3(0.13, randf_range(0.55, 0.95), 0.025)
		_piece(at + Vector3(randf_range(-0.3, 0.3), randf_range(0.2, 0.8), randf_range(-0.3, 0.3)), size, mat,
			(away + Vector3(randf_range(-0.8, 0.8), randf_range(0.4, 1.3), randf_range(-0.8, 0.8))).normalized() * randf_range(2.5, 5.5))
	NFDecor.burst(self, at + Vector3(0, 0.5, 0), away + Vector3.UP * 0.5, 26, 0.9, 0.035, Vector2(1.5, 4.5), 70.0,
		Vector3(0, -9.0, 0), Color(0.32, 0.22, 0.14, 1.0), Color(0.2, 0.14, 0.09, 0.0), false, 1.0)

func _piece(at: Vector3, size: Vector3, mat: Material, vel: Vector3) -> void:
	var rb := RigidBody3D.new()
	rb.collision_layer = 0 # nobody walks into them; they land on the map
	rb.collision_mask = 1
	rb.mass = 2.0
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new(); sh.size = size
	cs.shape = sh
	rb.add_child(cs)
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new(); bm.size = size; bm.material = mat
	mi.mesh = bm
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	rb.add_child(mi)
	add_child(rb)
	rb.global_position = at
	rb.rotation = Vector3(randf() * TAU, randf() * TAU, randf() * TAU)
	rb.linear_velocity = vel
	rb.angular_velocity = Vector3(randf_range(-12, 12), randf_range(-12, 12), randf_range(-12, 12))
	_pieces.append({"b": rb, "t": 0.0})
	while _pieces.size() > 90: # never more than this lying about
		var old: Dictionary = _pieces.pop_front()
		if is_instance_valid(old.b): (old.b as Node).queue_free()

## A pallet the killer broke (the rules' state goes to 2) bursts into planks where it lay.
func _watch_pallets() -> void:
	var rules = main.get("rules") if main else null
	if rules == null: return
	var pl: Array = rules.pallets
	if _pallets_prev.size() != pl.size():
		_pallets_prev = pl.duplicate()
		return
	for i in pl.size():
		if int(pl[i]) == 2 and int(_pallets_prev[i]) != 2 and i < world.pallet_points.size():
			var pp: Array = world.pallet_points[i]
			var at: Vector3 = pp[0]
			var yaw := float(pp[1])
			for k in 8:
				var along := Basis(Vector3.UP, yaw) * Vector3(randf_range(-0.6, 0.6), 0, 0)
				_piece(at + along + Vector3(0, randf_range(0.3, 0.9), 0), Vector3(randf_range(0.9, 1.3), 0.05, randf_range(0.14, 0.22)), _wood(),
					(Vector3(randf_range(-1, 1), randf_range(0.6, 1.4), randf_range(-1, 1))).normalized() * randf_range(2.0, 4.5))
			NFDecor.burst(self, at + Vector3(0, 0.6, 0), Vector3.UP, 30, 1.0, 0.04, Vector2(1.5, 4.0), 80.0,
				Vector3(0, -9.0, 0), Color(0.35, 0.25, 0.15, 1.0), Color(0.2, 0.14, 0.09, 0.0), false, 1.0)
			planks += 1
	_pallets_prev = pl.duplicate()

func _step_pieces(dt: float) -> void:
	var keep: Array = []
	for p in _pieces:
		var rb: RigidBody3D = p.b
		if not is_instance_valid(rb): continue
		p.t = float(p.t) + dt
		if float(p.t) > 7.0 and not rb.freeze: rb.freeze = true
		if float(p.t) > 9.0: # sink into the ground and go
			rb.global_position.y -= dt * 0.08
			if float(p.t) > 12.0:
				rb.queue_free()
				continue
		keep.append(p)
	_pieces = keep

# ---------------------------------------------------------------- every frame

var _slow := 0.0
func _process(dt: float) -> void:
	_t += dt
	if motes: motes.global_position = _cam()
	_step_wind(dt)
	_step_moths()
	_lamp_t -= dt
	if _lamp_t <= 0.0 and moths_mm:
		_lamp_t = 0.5
		_pick_lamps()
	_slow -= dt
	if _slow <= 0.0: # ageing: four times a second is plenty
		_slow = 0.25
		for i in _p_n: _p_custom(i)
		for i in _r_n: _r_custom(i)
		_watch_walls()
		_watch_hooks()
		_watch_pallets()
	elif _r_n > 0: # the runs creep visibly: the youngest few every frame
		for k in mini(_r_n, 12):
			var i := (_r_next - 1 - k + RUN_CAP) % RUN_CAP
			if _t - _r_born[i] < _r_grow[i] + 0.3: _r_custom(i)
	if main: _watch_breaks(dt)
	_step_pieces(dt)
