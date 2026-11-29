extends Node
## Text chat (scripts/chat.gd): shows in a room only, sends all / team, the killer cannot send team,
## incoming lines and the unread count, leaving the room clears it. `godot --headless --path . res://tools/chat.tscn`
var fails := 0
var sent: Array = []
func ok(c: bool, what: String) -> void:
	print(("C ok   " if c else "C FAIL ") + what)
	if not c: fails += 1

func frames(n := 3) -> void:
	for i in n: await get_tree().process_frame

func _ready() -> void:
	Net.set_process(false)
	await frames()
	ok(not Chat._pill.visible, "no room, no chat button")
	Net.username = "Rashid"; Net.state = "online"
	Net.room = {"code": "4821", "players": [{"name": "Rashid", "role": "survivor"}, {"name": "Badr", "role": "killer"}]}
	await frames()
	ok(Chat._pill.visible, "in a room the Chat button shows")
	ok(Gfx.in_ui(Chat._pill.get_global_rect().get_center()), "the round leaves the Chat button's taps alone")
	Net.message.emit({"t": "chat", "n": "Badr", "m": "run", "team": false})
	await frames()
	ok(Chat.lines.size() == 1 and Chat.unread == 1 and Chat._pill.text == "Chat (1)", "a line comes in and is counted")
	Chat._toggle()
	ok(Chat.open and Chat.unread == 0 and Chat._panel.visible, "opening reads it")
	Chat.team = true
	Chat._edit.text = "gen by the market"
	Chat._submit()
	var last: Dictionary = Chat.lines[-1]
	ok(last.n == "Rashid" and last.team == true and not Chat.open, "my team line is shown and the chat closes")
	Net.room.players[0].role = "killer"; Net.room.players[1].role = "survivor"
	await frames()
	Chat.team = true
	await frames()
	ok(not Chat.team and not Chat._team_b.visible, "the killer has no Team switch")
	Chat.say("  " + "x".repeat(200) + "  ")
	ok(str(Chat.lines[-1].m).length() == 120, "long lines are cut to 120")
	Net.room = {}
	Net.message.emit({"t": "room", "code": ""})
	await frames()
	ok(Chat.lines.is_empty() and not Chat._pill.visible, "leaving the room clears the chat")
	print("C done, %d failed" % fails)
	get_tree().quit(1 if fails > 0 else 0)
