extends Node
## The PC's horror effects (scripts/horror_fx.gd), run with NF_PC=1: bloody footprints (hurt, and
## after stepping in a pool), runs of blood down a splashed wall, drops under a hooked survivor, dust
## motes, moths round a lamp, gusts of wind, crates and barrels the killer breaks, a broken pallet's
## planks. And none of it on the phone.
var tree: SceneTree
var bad := 0

func frames(n: int) -> void:
	for i in n: await tree.process_frame

## Waits until the effects' own clock has moved on `secs` (headless frames can be very short).
func secs(fx, t: float) -> void:
	var until: float = float(fx._t) + t
	for i in 20000:
		await tree.process_frame
		if float(fx._t) >= until: return

func check(ok: bool, what: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + what)
	if not ok: bad += 1

func _ready() -> void:
	tree = get_tree()
	check(Gfx.pc, "running as the PC (NF_PC=1)")
	var m = load("res://scenes/main.tscn").instantiate()
	tree.root.add_child.call_deferred(m)
	await frames(10)
	m._start({"map": "forest", "me": "P", "offline": true, "seed": 4242, "theme": "normal", "bot": false, "players": [
		{"name": "P", "role": "survivor", "char": "survivor1", "slot": 0},
		{"name": "D", "role": "survivor", "char": "survivor2", "slot": 1},
		{"name": "K", "role": "killer", "char": "killer", "slot": 2}]})
	for i in 1500:
		await tree.process_frame
		if m.world.ready_done and m.get("hfx") != null: break
	await frames(30)
	m.rules.ev_at = 99999.0
	var fx = m.hfx
	check(fx != null, "the round has the horror effects")
	if fx == null:
		get_tree().quit(1)
		return
	check(fx.motes != null and fx.motes.amount > 100, "dust motes round the camera")
	check(fx.moths_mm != null, "moths (the forest has lamps)")
	check(fx.props.size() >= 5, "breakable crates and barrels on the map (%d)" % fx.props.size())
	var here: Vector3 = m.body.global_position
	# footprints: hurt and walking
	var p0: int = fx.prints
	for k in 24: fx.step("T1", here + Vector3(k * 0.3, 0, 0), 1)
	check(fx.prints - p0 >= 6, "a hurt survivor leaves footprints (%d for 7 m)" % (fx.prints - p0))
	check(fx.prints_mm.visible_instance_count > 0, "they are drawn")
	# a fine survivor: none, until they step through fresh blood
	p0 = fx.prints
	for k in 12: fx.step("T2", here + Vector3(0, 0, k * 0.3), 0)
	check(fx.prints == p0, "a survivor who is fine leaves none")
	var g := here + Vector3(0, 0, 4.0)
	m.blood.mark("pool", Vector3(g.x, m.world.height(g.x, g.z), g.z), Vector3.UP, 1.4, 0.0, 0.05)
	await frames(5)
	for k in 30: fx.step("T2", here + Vector3(0, 0, 3.6 + k * 0.3), 0)
	check(fx.prints - p0 >= 4, "but after walking through a pool they do (%d)" % (fx.prints - p0))
	# a wall splash runs down
	var t0: int = fx.trickles
	var wall := StaticBody3D.new()
	var cs := CollisionShape3D.new()
	var bx := BoxShape3D.new(); bx.size = Vector3(4, 4, 0.3)
	cs.shape = bx; wall.add_child(cs)
	m.world.add_child(wall)
	wall.global_position = here + Vector3(-4, 2.0, 0)
	m.blood.mark("wall", here + Vector3(-4, 1.6, 0.15), Vector3(0, 0, 1), 0.6, 0.0, 0.1)
	await secs(fx, 0.4)
	check(fx.trickles - t0 >= 2, "a splash on a wall starts runs down it (%d)" % (fx.trickles - t0))
	await secs(fx, 2.0)
	var grown: float = fx.run_reach((fx._r_next - 1 + fx.RUN_CAP) % fx.RUN_CAP)
	check(grown > 0.1 and grown < 1.0, "and they creep down (%.2f of the way after 2 s)" % grown)
	# someone on the hook
	m.rules.s["D"].hp = "hooked"
	m.rules.s["D"].hook_i = 0
	m.rules.s["D"].hooks = 1
	m.rules.s["D"].t = 60.0
	await secs(fx, 0.6)
	check(fx._drip.has("D") and fx._drip["D"].emitting, "drops fall from a hooked survivor")
	print("  (runs down the post: %d)" % (fx.trickles - t0))
	m.rules.s["D"].hp = "ok"
	await secs(fx, 0.6)
	check(not fx._drip["D"].emitting, "and stop when they are off it")
	# moths round a lamp next to the camera
	var lamp := OmniLight3D.new()
	lamp.light_energy = 2.0
	m.world.add_child(lamp)
	lamp.global_position = m.get_viewport().get_camera_3d().global_position + Vector3(2, 1, 0)
	m.world._amb_light(lamp, false, false)
	await secs(fx, 0.8)
	check(fx.moths_live >= 7, "moths circle the lamp (%d)" % fx.moths_live)
	# a gust of wind
	fx._gust_t = 0.0
	var top := 0.0
	var until: float = float(fx._t) + 2.5
	while float(fx._t) < until:
		await tree.process_frame
		top = maxf(top, float(m.world._mat.grass.get_shader_parameter("gust")))
	check(top > 0.3, "a gust pushes the grass (%.2f)" % top)
	# the killer swings at a crate
	var pr: Dictionary = fx.props[0]
	var k = m.remotes["K"]
	var at: Vector3 = pr.at
	k.pos = at + Vector3(0, 0, -1.2)
	k.node.global_position = k.pos
	k.yaw = 0.0 # its +z toward the crate
	k.anim = "attack"
	await secs(fx, 0.3)
	check(pr.broken, "the killer's swing shatters a %s" % pr.kind)
	check(fx._pieces.size() >= 6, "into pieces (%d)" % fx._pieces.size())
	var cshape: CollisionShape3D = null
	for ch in pr.body.get_children(): if ch is CollisionShape3D: cshape = ch
	await frames(3)
	check(cshape.disabled, "and it no longer blocks the way")
	# a broken pallet
	k.anim = "idle"
	var n0: int = fx._pieces.size()
	m.rules.pallets[0] = 1
	await secs(fx, 0.4)
	m.rules.pallets[0] = 2
	await secs(fx, 0.4)
	check(fx.planks == 1 and fx._pieces.size() > n0, "a broken pallet bursts into planks")
	var n1: int = fx._pieces.size()
	# the pieces settle and go
	await secs(fx, 12.5)
	await frames(5)
	check(fx._pieces.size() < n1, "the pieces sink away after a while (%d left)" % fx._pieces.size())
	print("HORROR %s" % ("PASS" if bad == 0 else "FAIL %d" % bad))
	get_tree().quit(1 if bad else 0)
