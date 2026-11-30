extends Node
## Voice chat (scripts/voice.gd) with a fake NFVoiceRTC: asking the server for a token, joining the
## channel, the mic / speaker / Team buttons, the Team mutes on the killer's and a Team survivor's
## phone, who is talking, the delay readout, the mic permission, the killer's voice, leaving.
## `godot --headless --path . res://tools/voice.tscn`
var fails := 0
func ok(c: bool, what: String) -> void:
	print(("V ok   " if c else "V FAIL ") + what)
	if not c: fails += 1

func frames(n := 3) -> void:
	for i in n: await get_tree().process_frame

func sent(t: String):
	for i in range(Voice.sent.size() - 1, -1, -1):
		if str(Voice.sent[i].get("t", "")) == t: return Voice.sent[i]
	return null

func _ready() -> void:
	var f = load("res://tools/voice_fake.gd").new()
	ok(not Voice.available(), "no extension: voice is off")
	Voice._rtc = f
	ok(Voice.available(), "with the extension it is available")
	Voice.team_only = false; Voice.killer_voice = 0; Voice.ains = 0
	Net.set_process(false)
	Net.username = "Rashid"; Net.state = "online"
	Net.room = {"code": "4821", "players": [{"name": "Rashid", "role": "survivor"}, {"name": "Badr", "role": "killer"}, {"name": "Sara", "role": "survivor"}]}
	await frames()
	ok(sent("vtok") != null and Voice.state == "token", "asks the server for a voice token")
	Net.message.emit({"t": "vtok", "app": "appid", "ch": "nf4821", "uid": Voice.uid("Rashid"), "tok": "007abc"})
	await frames()
	var j = f.last("join")
	ok(f.last("init") != null and f.last("init")[1] == "appid", "starts Agora with the App ID from the server")
	ok(j != null and j[1] == "nf4821" and j[2] == "007abc" and j[3] == Voice.uid("Rashid"), "joins nf4821 with the token and my uid: %s" % [j])
	ok(f.last("ains")[1] == 2, "AI noise suppression in the low-delay mode")
	ok(Voice.state == "joining", "joining")
	f.events.append({"type": "joined", "uid": Voice.uid("Rashid")})
	await frames()
	ok(Voice.state == "in", "in the channel")
	ok(f.last("volume")[1] == Voice.volume and f.last("listen")[1] == true and f.last("mic")[1] == false, "volume set, hearing everyone, mic shut")
	ok(Voice._box.visible and Voice._mic_b.visible and Voice._spk_b.visible and Voice._team_b.visible, "mic, sound and Team buttons for a survivor")
	ok(Voice._mic_b.label == "Mic off", "the mic button says Mic off")
	Voice.toggle_mic()
	ok(Voice.mic and f.last("mic")[1] == true and Voice._mic_b.label == "Mic on", "mic opens")
	f.events.append({"type": "vol", "list": [[0, 140, 1], [Voice.uid("Sara"), 80, 1]]})
	await frames()
	ok(Voice.is_talking("Sara") and Voice.level > 0.2 and Voice._mic_b.level > 0.2, "Sara is talking; my level lights the mic ring")
	ok(Voice._talk_l.text.find("Sara") >= 0, "her name shows")
	await get_tree().create_timer(0.7).timeout
	ok(not Voice.is_talking("Sara"), "and goes when she stops")
	Voice.toggle_listen()
	ok(f.last("listen")[1] == false and Voice._spk_b.slash and Voice._spk_b.label == "Muted", "the sound button mutes everyone")
	Voice.toggle_listen()
	ok(f.last("listen")[1] == true, "and back")
	# Team in the lobby: told to the room, but everyone still hears everyone until the round
	Voice.toggle_team()
	await frames()
	ok(Voice.team_only and sent("vteam") != null and sent("vteam").on == true, "Team: the room is told")
	ok(f.count("mute") == 0, "in the lobby the killer is still heard (and hears me)")
	ok(Voice._talk_l.text.find("lobby everyone hears everyone") >= 0, "the screen says Team starts with the round")
	Net.room["state"] = "game"
	await frames()
	ok(f.last("mute") != null and f.last("mute")[1] == Voice.uid("Badr") and f.last("mute")[2] == true, "a Team survivor does not hear the killer")
	ok(Voice._talk_l.text.find("killer can't hear") >= 0, "the screen says the killer can't hear")
	Voice.toggle_team()
	await frames()
	ok(not Voice.team_only and f.last("mute")[2] == false, "back to All: the killer is heard again")
	# delay and link readout
	f.events.append({"type": "net", "tx": 1, "rx": 2})
	f.events.append({"type": "delay", "uid": Voice.uid("Sara"), "net": 60, "jitter": 40, "loss": 0})
	await frames()
	ok(Voice.delay_ms == 100 and Voice.status_text().find("100 ms") >= 0 and Voice.status_text().find("good") >= 0, "delay and link: %s" % Voice.status_text())
	# I become the killer; Sara is on Team: the killer's phone mutes her
	Net.room.players[0].role = "killer"; Net.room.players[1].role = "survivor"
	Net.room.players[2]["vt"] = true
	await frames()
	ok(not Voice._team_b.visible, "no Team button for the killer")
	var m = f.last("mute")
	ok(m[1] == Voice.uid("Sara") and m[2] == true, "the killer does not hear a Team survivor")
	Net.room.players[2]["vt"] = false
	await frames()
	ok(f.last("mute")[1] == Voice.uid("Sara") and f.last("mute")[2] == false, "until she goes back to All")
	# the killer's voice: off by default, then Beast; never on a survivor
	ok(f.last("fx") != null and f.last("fx")[1] == 0, "killer voice off by default")
	Voice.set_killer_voice(3)
	await frames()
	ok(Voice.killer_voice_name() == "Beast" and f.last("fx")[1] == 3, "Beast on the killer's mic")
	Voice.set_hear_me(true)
	await frames()
	ok(f.last("mon") != null and f.last("mon")[1] == true, "hear myself on")
	Voice.set_hear_me(false)
	Net.room.players[0].role = "survivor"; Net.room.players[1].role = "killer"
	await frames()
	ok(f.last("fx")[1] == 0 and f.last("mon")[1] == false, "a survivor again: my own voice, monitor off")
	Voice.set_killer_voice(0)
	# mic permission
	Voice._set_mic(false); f.perm = 0
	Voice.toggle_mic()
	await frames()
	ok(f.last("ask") != null and Voice.mic, "asks iOS for the mic, then opens it")
	Voice._set_mic(false); f.perm = 1
	Voice.toggle_mic()
	ok(Voice.state == "denied" and not Voice.mic and Voice._mic_b.label == "Blocked", "a refused mic says so")
	Voice.state = "in"; f.perm = 2
	# the token runs out: a new one is asked for and handed to Agora
	Voice.sent.clear()
	f.events.append({"type": "expire"})
	await frames()
	ok(sent("vtok") != null, "asks for a fresh token when Agora says it runs out")
	Net.message.emit({"t": "vtok", "app": "appid", "ch": "nf4821", "uid": Voice.uid("Rashid"), "tok": "007new"})
	await frames()
	ok(f.last("renew") != null and f.last("renew")[1] == "007new", "and renews it without leaving")
	Voice.set_ains(1)
	ok(f.last("ains")[1] == 0 and Voice.ains_name() == "Balanced", "noise reduction can be changed live")
	Voice.set_ains(0)
	# «Test mic» in a channel: the mic opens for a moment and the bar shows my level, then shuts again
	Voice._set_mic(false)
	Voice.start_mic_test()
	ok(Voice.test_phase == "live" and Voice.mic, "test mic in a channel: the mic opens")
	f.events.append({"type": "vol", "list": [[0, 150, 1]]})
	await frames()
	ok(Voice.test_level > 0.3, "the test bar moves with my voice")
	ok(Voice.test_text().find("what the others get") >= 0, "and says so")
	Voice.start_mic_test()
	ok(Voice.test_phase == "" and not Voice.mic, "tapping again ends it and shuts the mic it opened")
	var row := Voice.mic_test_row()
	add_child(row)
	await frames()
	ok(row.get_child(0) is Button and (row.get_child(0) as Button).text == "Test mic", "the Settings row")
	row.queue_free()
	# a server without the Agora keys
	Net.room = {}
	await frames()
	ok(f.last("leave") != null and Voice.state == "off" and not Voice._box.visible, "leaving the room leaves the channel")
	Net.room = {"code": "5000", "players": [{"name": "Rashid", "role": "survivor"}]}
	Voice._retry = 0.0
	await frames()
	Net.message.emit({"t": "vtok", "err": "off"})
	await frames()
	ok(Voice.state == "error" and Voice.note.find("off on the server") >= 0, "a server with no keys: says voice is off")
	# «Test mic» outside a channel: record, play back, done
	Voice.start_mic_test()
	await frames()
	ok(f.last("test") != null and Voice.test_phase == "rec", "test mic out of a channel: records")
	f.test_lv = 0.8
	await frames(6)
	ok(Voice.test_level > 0.4, "the bar follows the recording")
	f.events.append({"type": "test", "phase": "play"})
	await frames()
	ok(Voice.test_phase == "play" and Voice.test_text().find("back") >= 0, "then plays it back")
	f.events.append({"type": "test", "phase": "done"})
	await frames()
	ok(Voice.test_phase == "" and Voice.test_text() == "Test mic", "and is done")
	Net.room = {}
	await frames()
	ok(Voice.uid("Badr") == Voice.uid("badr") and Voice.uid("Rashid") > 0, "uids from the name")
	ok(Voice.uid("Rashid") == 0x0 + _fnv("rashid"), "same FNV-1a as the server")
	print("V done, %d failed" % fails)
	get_tree().quit(1 if fails > 0 else 0)

func _fnv(s: String) -> int:
	var h := 2166136261
	for b in s.to_utf8_buffer(): h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	return h
