extends Node
## The space suits and the shuttle's cabin, photographed. NF_PART=suit / cabin for one of them.
var tree: SceneTree
var dir := ""
var m

func snap(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/37_%s.png" % [dir, name])
	print("shot ", name)

func _ready() -> void:
	tree = get_tree()
	dir = OS.get_environment("NF_SHOTS")
	if dir == "": dir = "user://shots"
	DirAccess.make_dir_recursive_absolute(dir)
	var part := OS.get_environment("NF_PART")
	if part != "cabin": await _suits()
	if part != "suit": await _cabin()
	tree.quit()

func _suits() -> void:
	var root := Node3D.new()
	add_child(root)
	var we := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.05, 0.06, 0.09)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.5, 0.52, 0.6)
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	we.environment = e
	root.add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.6, 0.5, 0)
	sun.light_energy = 1.6
	root.add_child(sun)
	var floor := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(20, 20)
	floor.mesh = pm
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.4, 0.4, 0.42)
	floor.material_override = fm
	root.add_child(floor)
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.make_current()
	var chars := ["survivor1", "survivor9", "survivor3", "survivor6"]
	var rigs := []
	for i in chars.size():
		var rg := CharacterRig.new()
		root.add_child(rg)
		rg.setup(chars[i], ["idle", "run", "walk"], false, false, true)
		rg.position = Vector3((i - 1.5) * 1.3, 0, 0)
		rg.play("idle")
		rigs.append(rg)
	for i in 20: await tree.process_frame
	cam.fov = 40.0
	cam.look_at_from_position(Vector3(0, 1.4, 6.4), Vector3(0, 1.0, 0), Vector3.UP)
	await snap("suits_row")
	for i in 2:
		var h: Vector3 = (rigs[i] as CharacterRig).bone_at("mixamorig_Head")
		cam.fov = 30.0
		cam.look_at_from_position(h + Vector3(0.15, 0.05, 1.1), h, Vector3.UP)
		await snap("suit_face_%d" % i)
	(rigs[1] as CharacterRig).play("run")
	for i in 14: await tree.process_frame
	var h2: Vector3 = (rigs[1] as CharacterRig).bone_at("mixamorig_Hips")
	cam.fov = 40.0
	cam.look_at_from_position(h2 + Vector3(2.2, 0.4, 2.2), h2 + Vector3(0, 0.3, 0), Vector3.UP)
	await snap("suit_run")
	root.queue_free()
	await tree.process_frame

func _cabin() -> void:
	m = load("res://tools/fly_mock.gd").new()
	add_child(m)
	m.setup(4242)
	m.crew(true)
	var f: NFFlight = m.flight
	m.fly(20.0)
	m.rules.fl.who = ["P", "B", "C", "D", "E", "F", "G", "H"]
	f.clk = 20.0
	f.throttle = 1.0
	f.r_vel = Vector3(0, 0, 200.0)
	f.r_loc = Vector3(0, 0, 4000.0)
	f.inside = true
	for i in 30: await tree.physics_frame
	await snap("pilot_view")
	f.look = Vector2(0.9, -0.15)
	for i in 3: await tree.physics_frame
	await snap("pilot_side")
	m.rules.fl.who = ["B", "C", "D", "E", "F", "G", "P", "H"] # me in the back row
	f.look = Vector2.ZERO
	for i in 4: await tree.physics_frame
	await snap("rear_view")
	f.look = Vector2(2.6, -0.1)
	for i in 3: await tree.physics_frame
	await snap("rear_back")
	f.look = Vector2(-1.2, -0.05)
	for i in 3: await tree.physics_frame
	await snap("rear_side")
