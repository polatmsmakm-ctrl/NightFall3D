extends Node
## Voice chat (scripts/voice.gd) with a fake GME: joining the room, the team switch, the killer's
## team, who is talking, the mic permission, leaving. `godot --headless --path . res://tools/voice.tscn`
var fails := 0
func ok(c: bool, what: String) -> void:
	print(("V ok   " if c else "V FAIL ") + what)
	if not c: fails += 1

func frames(n := 3) -> void:
	for i in n: await get_tree().process_frame

func _ready() -> void:
	var f = load("res://tools/voice_fake.gd").new()
	ok(not Voice.available(), "no extension, no keys: voice is off")
	Voice._gme = f; Voice._app = "1400000000"; Voice._key = "k"
	ok(Voice.available(), "with the extension and keys it is available")
	Net.set_process(false)
	Net.username = "Rashid"; Net.state = "online"
	Net.room = {"code": "4821", "players": [{"name": "Rashid", "role": "survivor"}, {"name": "Badr", "role": "killer"}, {"name": "Sara", "role": "survivor"}]}
	await frames()
	var e = f.last("enter")
	ok(e != null and e[1] == "nf4821" and e[3] == 1 and e[4] == false, "joins nf4821 as team 1 in everyone mode: %s" % [e])
	ok(Voice.state == "joining", "joining")
	f.events.append({"type": Voice.EV_ENTER, "data": {"result": 0}})
	await frames()
	ok(Voice.state == "in", "in the room")
	ok(f.last("speaker") != null and f.last("volume")[1] == Voice.volume, "speaker on, volume set")
	ok(Voice._box.visible and Voice._team_b.visible, "mic and Team buttons show for a survivor")
	Voice.toggle_mic()
	ok(Voice.mic and f.last("mic")[1] == true, "mic opens")
	Voice.toggle_team()
	ok(Voice.team_only and f.last("team_only")[1] == true, "Team: only survivors hear me")
	ok(Voice._talk_l.text.find("killer can't hear") >= 0, "the screen says the killer can't hear")
	Voice.toggle_team()
	ok(not Voice.team_only and f.last("team_only")[1] == false, "back to everyone")
	f.events.append({"type": Voice.EV_USER_UPDATE, "data": {"event_id": Voice.ID_HAS_AUDIO, "user_list": [Voice.oid("Sara")]}})
	await frames()
	ok(Voice.is_talking("Sara"), "Sara is talking")
	f.events.append({"type": Voice.EV_USER_UPDATE, "data": {"event_id": Voice.ID_NO_AUDIO, "user_list": [Voice.oid("Sara")]}})
	await frames()
	await get_tree().create_timer(0.8).timeout
	ok(not Voice.is_talking("Sara"), "and stops")
	# I become the killer: team 2, no Team switch
	Voice.team_only = true
	Net.room.players[0].role = "killer"; Net.room.players[1].role = "survivor"
	await frames()
	ok(f.last("team")[1] == 2 and not Voice.team_only, "as the killer: team 2, always heard by everyone")
	ok(not Voice._team_b.visible, "no Team button for the killer")
	# mic permission: not asked yet -> iOS prompt -> granted -> open
	Voice.mic = false; f.perm = 0
	Voice.toggle_mic()
	await frames()
	ok(f.last("ask") != null and Voice.mic, "asks for the mic, then opens it")
	f.perm = 1; Voice.mic = false
	Voice.toggle_mic()
	ok(Voice.state == "denied" and not Voice.mic, "a refused mic says so")
	Voice.state = "in"
	# the killer's voice changer: off by default, then «Beast»; a survivor's voice is never changed
	ok(f.last("fx") != null and f.last("fx")[1] == 0, "killer voice off by default (%s)" % [f.last("fx")])
	Voice.mic = true
	Voice.set_killer_voice(3)
	await frames()
	ok(Voice.killer_voice_name() == "Beast" and f.last("fx")[1] == 8, "Beast: GME's caged-animal voice (%s)" % [f.last("fx")])
	Voice.set_hear_me(true)
	await frames()
	ok(f.last("loop") != null and f.last("loop")[1] == true, "hear myself: loop-back on")
	Voice.set_hear_me(false)
	Net.room.players[0].role = "survivor"; Net.room.players[1].role = "killer"
	await frames()
	ok(f.last("fx")[1] == 0 and f.last("loop")[1] == false, "back to a survivor: my own voice, loop-back off")
	Voice.set_killer_voice(0)
	# leaving the room
	Net.room = {}
	await frames()
	ok(f.last("leave") != null and Voice.state == "off" and not Voice._box.visible, "leaving the room leaves the voice room")
	ok(Voice.oid("Badr") == Voice.oid("badr") and int(Voice.oid("x")) > 10000, "ids from the name, above 10000")
	print("V done, %d failed" % fails)
	get_tree().quit(1 if fails > 0 else 0)
