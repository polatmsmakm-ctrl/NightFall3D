extends Node
## The PC's 3D audio (main makes one per round when Gfx.pc; «3D audio (PC)» in the settings turns it
## off). Three things, none of them on the phone:
##  - Occlusion: a few times a second a ray goes from the camera to every 3D sound that is playing near
##    enough to hear; a wall, a house, a car or a dune in between eases in a low-pass and a few dB of
##    filter loss (each player's own attenuation_filter_cutoff_hz / attenuation_filter_db, so main's
##    volume_db is never touched).
##  - Reverb by place: one AudioEffectReverb at the end of the SFX bus, its room size, damping and wet
##    eased to where the camera is: the car park's concrete hall, a house or the market's small rooms,
##    the mosque (large and soft), the city's streets between towers, the forest (a little scatter),
##    open desert / beach / roads (nearly dry), the Moon (none).
##  - Footsteps by surface: grass, sand, concrete, wood (the pier), metal (the sniper's stairs, a car's
##    roof), water (wading) and snow, from the owner's own two step recordings played at another pitch,
##    filter and level. Nothing synthesized.
## Plus Doppler on the cars (their engine, the radio, the escape cars).

var main: Node = null          # the round (scripts/main.gd)
var enabled := true            # follows Gfx.audio3d
var players: Array = []        # AudioStreamPlayer3D under the round
var occ := {}                  # player instance id -> eased occlusion 0..1
var want := {}                 # player instance id -> occlusion the last ray found
var base := {}                 # player instance id -> [cutoff, filter_db] as the game set them
var verb: AudioEffectReverb = null
var verb_bus := -1
var place := "open"            # the reverb's place, last decided (the test reads it)
var rays := 0                  # rays cast so far (the test reads it)
var _scan_t := 0.0
var _place_t := 0.0
var _next := 0                 # round-robin through `players`
var _room := {"room": 0.3, "damp": 0.6, "wet": 0.0, "spread": 0.8}
var _excl: Array[RID] = []

const RAYS_PER_FRAME := 14
const HEAR := 70.0             # further than this no ray is cast (nothing to hear)
const OCC_CUT := 750.0         # the low-pass a fully blocked sound gets (Hz)
const OCC_DB := -10.0          # and the extra filter loss
const PLACES := {              # room size, damping, wet, spread
	"open": [0.25, 0.7, 0.03, 0.6],
	"forest": [0.45, 0.75, 0.07, 1.0],
	"street": [0.6, 0.45, 0.11, 0.9],
	"room": [0.32, 0.4, 0.2, 0.7],
	"hall": [0.88, 0.22, 0.3, 1.0],    # the car park
	"mosque": [0.92, 0.8, 0.22, 1.0],
	"moon": [0.1, 1.0, 0.0, 0.0],
}
# footsteps per surface: pitch x, dB +, the 3D low-pass (Hz)
const STEPS := {
	"grass": [1.0, -1.0, 6500.0],
	"sand": [1.0, 0.0, 5000.0],      # (main already makes sand duller and softer)
	"indoor": [1.0, 1.0, 12000.0],   # concrete / asphalt: crisp
	"wood": [0.78, 2.5, 4200.0],     # hollow, lower
	"metal": [1.28, 3.0, 15000.0],   # ringing, bright
	"water": [0.6, 2.0, 2400.0],     # a slosh
	"snow": [0.72, -3.0, 3200.0],    # a muffled crunch
}

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	enabled = bool(Gfx.get("audio3d")) if Gfx.get("audio3d") != null else true
	if enabled: _add_verb()

func _exit_tree() -> void:
	_drop_verb()
	_restore()

## The settings switch (Gfx.audio3d) changed.
func set_enabled(on: bool) -> void:
	if on == enabled: return
	enabled = on
	if on: _add_verb()
	else:
		_drop_verb()
		_restore()

func _add_verb() -> void:
	if verb: return
	verb_bus = AudioServer.get_bus_index(Aud.SFX)
	if verb_bus < 0: return
	verb = AudioEffectReverb.new()
	verb.wet = 0.0
	verb.dry = 1.0
	verb.room_size = 0.3
	verb.damping = 0.6
	verb.hipass = 0.15 # keeps the boom of the steps out of the tail
	verb.predelay_msec = 18.0
	AudioServer.add_bus_effect(verb_bus, verb)

func _drop_verb() -> void:
	if verb == null or verb_bus < 0: return
	for i in AudioServer.get_bus_effect_count(verb_bus):
		if AudioServer.get_bus_effect(verb_bus, i) == verb:
			AudioServer.remove_bus_effect(verb_bus, i)
			break
	verb = null

func _restore() -> void:
	for p in players:
		if not is_instance_valid(p): continue
		var id: int = p.get_instance_id()
		if base.has(id):
			p.attenuation_filter_cutoff_hz = float(base[id][0])
			p.attenuation_filter_db = float(base[id][1])
	occ.clear(); want.clear()

func _cam() -> Camera3D:
	return get_viewport().get_camera_3d()

func _world() -> Node:
	return main.get("world") if main else null

func _process(dt: float) -> void:
	var g = Gfx.get("audio3d")
	if g != null: set_enabled(bool(g))
	if not enabled or main == null: return
	var cam := _cam()
	if cam == null: return
	_scan_t -= dt
	if _scan_t <= 0.0:
		_scan_t = 1.0
		_scan(cam)
	_occlude(cam, dt)
	_place_t -= dt
	if _place_t <= 0.0:
		_place_t = 0.4
		place = _place_of(cam.global_position)
	var p: Array = PLACES.get(place, PLACES.open)
	var k := 1.0 - exp(-2.5 * dt) # a door or an archway changes the room over about a second
	_room.room = lerpf(float(_room.room), float(p[0]), k)
	_room.damp = lerpf(float(_room.damp), float(p[1]), k)
	_room.wet = lerpf(float(_room.wet), float(p[2]), k)
	_room.spread = lerpf(float(_room.spread), float(p[3]), k)
	if verb:
		verb.room_size = float(_room.room)
		verb.damping = float(_room.damp)
		verb.wet = float(_room.wet)
		verb.spread = float(_room.spread)
		verb.dry = 1.0 - float(_room.wet) * 0.35

## Every 3D sound under the round (and the cars' Doppler) — once a second, they come and go.
func _scan(cam: Camera3D) -> void:
	players = main.find_children("*", "AudioStreamPlayer3D", true, false)
	cam.doppler_tracking = Camera3D.DOPPLER_TRACKING_IDLE_STEP
	_excl.clear()
	var b = main.get("body")
	if b is CollisionObject3D: _excl.append((b as CollisionObject3D).get_rid())
	for p in players:
		var a := p as AudioStreamPlayer3D
		var id := a.get_instance_id()
		if not base.has(id): base[id] = [a.attenuation_filter_cutoff_hz, a.attenuation_filter_db]
		if a.doppler_tracking == AudioStreamPlayer3D.DOPPLER_TRACKING_DISABLED and _on_car(a):
			a.doppler_tracking = AudioStreamPlayer3D.DOPPLER_TRACKING_IDLE_STEP
	# forget the players that are gone
	for id in base.keys():
		if not is_instance_id_valid(id): base.erase(id); occ.erase(id); want.erase(id)

func _on_car(a: Node) -> bool:
	var n := a.get_parent()
	for i in 4:
		if n == null: return false
		if n is NFCar: return true
		n = n.get_parent()
	return false

func _occlude(cam: Camera3D, dt: float) -> void:
	if players.is_empty(): return
	var space := cam.get_world_3d().direct_space_state
	var from := cam.global_position
	var n := players.size()
	var cast := 0
	var tries := 0
	while cast < RAYS_PER_FRAME and tries < n:
		tries += 1
		_next = (_next + 1) % n
		var a = players[_next]
		if not is_instance_valid(a) or not (a as AudioStreamPlayer3D).playing or not (a as Node3D).is_inside_tree(): continue
		var to: Vector3 = (a as Node3D).global_position
		var d := from.distance_to(to)
		var id: int = a.get_instance_id()
		if d > minf(HEAR, (a as AudioStreamPlayer3D).max_distance + 5.0 if (a as AudioStreamPlayer3D).max_distance > 0.0 else HEAR) or d < 1.2:
			want[id] = 0.0
			continue
		var dir := (to - from) / d
		var q := PhysicsRayQueryParameters3D.create(from, to - dir * 0.9, 1) # stop short of the source's own body
		q.exclude = _excl
		var hit := space.intersect_ray(q)
		rays += 1
		cast += 1
		want[id] = 0.0 if hit.is_empty() else 1.0
	var k := 1.0 - exp(-6.0 * dt)
	for p in players:
		if not is_instance_valid(p): continue
		var a := p as AudioStreamPlayer3D
		var id := a.get_instance_id()
		if not base.has(id): continue
		var o := lerpf(float(occ.get(id, 0.0)), float(want.get(id, 0.0)), k)
		occ[id] = o
		var cut: float = float(a.get_meta("pc_cut", base[id][0])) # a footstep's surface sets its own
		a.attenuation_filter_cutoff_hz = lerpf(cut, minf(cut, OCC_CUT), o)
		a.attenuation_filter_db = lerpf(float(base[id][1]), float(base[id][1]) + OCC_DB, o)

## Where the camera is, for the reverb.
func _place_of(p: Vector3) -> String:
	var w := _world()
	if w == null: return "open"
	var m := str(w.map_id)
	if m == "moon": return "moon"
	if m == "garage": return "open" if p.y > float(w.GAR_ROOF) - 1.0 else "hall"
	if _inside(w, p):
		if m == "kuwait": return "mosque" if _near_mosque(w, p) else "room"
		return "room"
	if m == "kuwait" and _near_mosque(w, p) and Vector3(p - w.market.pos).length() < 14.0: return "mosque"
	if m == "city": return "street"
	if m in ["village", "fareej"] and w.on_street(p.x, p.z): return "street"
	if m == "forest": return "forest"
	return "open"

func _near_mosque(w: Node, p: Vector3) -> bool:
	return w.market.has("pos") and Vector2(p.x - w.market.pos.x, p.z - w.market.pos.z).length() < 18.0

## Inside the market or a house (not its yard, not the street in front).
func _inside(w: Node, p: Vector3) -> bool:
	if w.market.has("pos"):
		var ml: Vector3 = Basis(Vector3.UP, float(w.market.yaw)).inverse() * (p - w.market.pos)
		if absf(ml.x) < w.MARKET_W / 2.0 and absf(ml.z) < w.MARKET_D / 2.0 and ml.y < 6.0: return true
	for b in w.buildings:
		var bl: Vector3 = Basis(Vector3.UP, float(b[2])).inverse() * (p - Vector3(b[0], p.y, b[1]))
		if absf(bl.x) < float(b[3]) / 2.0 and absf(bl.z) < float(b[4]) / 2.0 and p.y < 5.0: return true
	return false

## The ground under `at`, finer than world.surface_at (which it starts from): "grass", "sand",
## "indoor" (concrete / asphalt), "wood", "metal", "water", "snow". main picks the recording by it.
func surface(at: Vector3, s: String) -> String:
	if not enabled: return s
	var w := _world()
	if w == null: return s
	var m := str(w.map_id)
	if m == "beach":
		if absf(at.x) < w.PIER_W / 2.0 + 0.3 and at.z > w.PIER_FROM - 0.5 and at.y > w.PIER_Y - 0.25: return "wood"
		if at.z > w.BEACH_SHORE and at.y < 0.1: return "water"
	if m == "kuwait":
		if at.x > w.KW_SHORE: return "water"
		if w.on_stairs(at): return "metal"
	# a car's roof or bonnet, a crate: what is right under the feet
	var cam := _cam()
	if cam:
		var q := PhysicsRayQueryParameters3D.create(at + Vector3(0, 0.4, 0), at - Vector3(0, 0.35, 0), 1)
		q.exclude = _excl
		var hit := cam.get_world_3d().direct_space_state.intersect_ray(q)
		if not hit.is_empty():
			var c = hit.collider
			if c is NFCar or (c is Node and (c as Node).has_meta("metal")): return "metal"
			if c is Node and (c as Node).has_meta("wood"): return "wood"
	if str(w.theme) == "snow" and s in ["grass", "sand"]: return "snow"
	return s

## After main has set a footstep loop's pitch and level: the surface's own colour on top.
func step_tune(a: Node, surf: String, running: bool, kind: String) -> void:
	if not enabled: return
	var t: Array = STEPS.get(surf, STEPS.grass)
	if kind == "" or surf in ["water", "wood", "metal", "snow"]: # her heavy tread and the limp keep their own colour on plain ground
		a.set("pitch_scale", float(a.get("pitch_scale")) * float(t[0]))
		a.set("volume_db", float(a.get("volume_db")) + float(t[1]) * (1.0 if running else 0.7))
	if a is AudioStreamPlayer3D: a.set_meta("pc_cut", float(t[2]))
