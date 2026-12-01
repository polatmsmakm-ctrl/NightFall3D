extends Node
## Extreme Fog Mode on the PC: the same views with the fog and without it — the forest from behind
## a survivor with her torch on, Kuwait City's Gulf Road under the sodium lamps, the village.
## In check.yml: shotlist "shot40" (software Vulkan, so the volumetric fog is drawn).
var tree: SceneTree
var dir := ""

func frames(n: int) -> void:
	for i in n: await tree.process_frame

func shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [dir, name])
	print("shot ", name)

func _ready() -> void:
	tree = get_tree()
	dir = OS.get_environment("NF_SHOTS")
	if dir == "": dir = "user://shots"
	DirAccess.make_dir_recursive_absolute(dir)
	# the PC version, High effects (Epic's real-time GI is too slow for the software renderer)
	Gfx.pc = true; Gfx.strong = true; Gfx.weak = false; Pad.pc = true
	Gfx._load_pc(ConfigFile.new(), false)
	Gfx.effects = 2; Gfx.shadows = 2; Gfx.pc_aa = 2; Gfx.pc_scale = 3; Gfx.xfog = true
	Gfx.apply()
	for spec in [["forest", Vector3(0, 0, 0)], ["kuwait", Vector3(0, 0, 0)], ["village", Vector3(0, 0, 0)]]:
		var map: String = spec[0]
		var m = load("res://scenes/main.tscn").instantiate()
		tree.root.add_child.call_deferred(m)
		await frames(10)
		m._start({"map": map, "me": "P", "offline": true, "seed": 4242, "theme": "normal", "players": [
			{"name": "P", "role": "survivor", "char": "survivor10", "slot": 0},
			{"name": "D", "role": "survivor", "char": "survivor9", "slot": 1, "dummy": true},
			{"name": "K", "role": "killer", "char": "killer3", "slot": 2}]})
		for i in 1500:
			await tree.process_frame
			if m.world != null and m.world.ready_done and not m._starting: break
		await frames(40)
		m.rules.ev_at = 99999.0
		var w = m.world
		var cam := Camera3D.new()
		m.add_child(cam)
		cam.fov = 68.0
		if map == "kuwait": # down the Gulf Road, the lamps marching off into the fog
			cam.global_position = Vector3(-6, 2.2, 70)
			cam.look_at(Vector3(-2, 2.0, -30))
		else: # behind her, torch on, looking into the map; the killer 18 m ahead
			var p: Vector3 = m.body.global_position
			var fwd := Vector3(0, 0, -1)
			cam.global_position = p + Vector3(0.8, 1.9, 3.2)
			cam.look_at(p + fwd * 30.0 + Vector3(0, 1.4, 0))
			var k = m.remotes["K"]
			k.pos = p + fwd * 18.0 + Vector3(2.0, 0, 0)
			k.pos.y = w.height(k.pos.x, k.pos.z)
			k.node.position = k.pos
			m.light_on = true
		cam.current = true
		await frames(60)
		await shot("40_%s_fog" % map)
		Gfx.xfog = false
		Gfx.apply()
		Gfx.changed.emit()
		await frames(60)
		await shot("40_%s_nofog" % map)
		Gfx.xfog = true
		Gfx.apply()
		Gfx.changed.emit()
		m.queue_free()
		await frames(20)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Gfx.PATH))
	tree.quit()
