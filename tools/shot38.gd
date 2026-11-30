extends Node
## The voice and chat buttons, the chat line and the talking line, over a dark backdrop.
## NF_SHOTS=/tmp/shots LIBGL_ALWAYS_SOFTWARE=1 xvfb-run -a godot --rendering-driver opengl3 --resolution 1564x720 --path . res://tools/shot38.tscn
func _ready() -> void:
	var bg := ColorRect.new(); bg.color = Color(0.05, 0.06, 0.09); bg.size = Vector2(4000, 4000)
	var cl := CanvasLayer.new(); cl.layer = -1; add_child(cl); cl.add_child(bg)
	Net.set_process(false)
	Net.username = "Rashid"; Net.state = "online"
	Net.room = {"code": "4821", "players": [{"name": "Rashid", "role": "survivor"}, {"name": "Badr", "role": "killer"}, {"name": "Sara", "role": "survivor"}]}
	var f = load("res://tools/voice_fake.gd").new()
	Voice._rtc = f
	for i in 4: await get_tree().process_frame
	Net.message.emit({"t": "vtok", "app": "a", "ch": "nf4821", "uid": Voice.uid("Rashid"), "tok": "007x"})
	for i in 2: await get_tree().process_frame
	f.events.append({"type": "joined", "uid": Voice.uid("Rashid")})
	for i in 3: await get_tree().process_frame
	Voice.toggle_mic()
	f.events.append({"type": "vol", "list": [[0, 120, 1], [Voice.uid("Sara"), 90, 1]]})
	Net.message.emit({"t": "chat", "n": "Sara", "m": "I'm on the gen by the market", "team": true})
	Net.message.emit({"t": "chat", "n": "Badr", "m": "I can hear you all...", "team": false})
	Chat.say("coming, 20 seconds")
	for i in 10: await get_tree().process_frame
	var dir := OS.get_environment("NF_SHOTS")
	if dir == "": dir = "/tmp/shots"
	DirAccess.make_dir_recursive_absolute(dir)
	get_viewport().get_texture().get_image().save_png(dir + "/38_voice_chat.png")
	Chat._toggle()
	Chat._edit.text = "where is the killer?"
	for i in 10: await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(dir + "/38_chat_open.png")
	print("shot38 done")
	get_tree().quit()
