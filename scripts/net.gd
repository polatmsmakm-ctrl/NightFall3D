extends Node
## Online client (autoload "Net"): username, friends list (stored on the phone), rooms, relay.

signal message(m: Dictionary)
signal changed

const DEFAULT_URL := "wss://nightfall3d-server.onrender.com"
const PATH := "user://profile.cfg"

var url := DEFAULT_URL
var username := ""
var friends: Array = []
var online := {}
var state := "off" # off / connecting / online / name_taken
var room := {}
var font: FontFile
var xp := 0
var replay := {}   # trial-mode round to start again right after a scene reload
var escapes := 0   # how many rounds I got out of, all time
var kills := 0     # survivors I killed as the killer, all time
var secret := false # the hidden character is open on this phone (a gift from the owner)
var gifted: Array = [] # owner's phone only: the friends I opened it for
var perk := ""         # the perk I picked instead of my character's own: "aid" (المسعف) or "" (saved)
var dance := "dance"   # the dance my character does at the fire (menu «Dances»; a clip in assets/anims, saved)
var last_char := ""    # the character I last started a round with: the one standing at the fire
var last_round := {}   # {res: escaped / dead / killer, score, gens, wipe}: the card and the camp read it
var day := ""          # today's date, for the daily challenge
var day_n: Array = [0, 0, 0] # today: rounds played, escapes, kills
var day_paid := false  # today's challenge already paid its experience
var rounds := 0        # rounds played, all time
var history: Array = [] # the last HISTORY rounds: {d, map, role, res, score, kills}, newest first
const HISTORY := 20
var status := {}       # friend (lowercase) -> "menu" / "room" / "game" while online (the server says)
var bio := ""           # a short line about me, on my profile (sent with my numbers)
var fstats := {}       # friend (lowercase) -> {name, lv, xp, esc, kills, rounds}: the server passes them on
# ---- the Social Sidebar ----
var token := ""        # this phone's secret: my username belongs to it on the server (saved, never shown)
var display := ""      # my display name, beside my @username on my friends' lists (saved)
var fdisplay := {}     # friend (lowercase) -> their display name / character, from the server
var req_in: Array = [] # friend requests I got: [{name, display, ch, lv}]
var req_out: Array = [] # requests I sent and that wait for an answer (names; saved, resent with hello)
var social_note := ""  # the last thing that happened ("Badr accepted your request"), for the sidebar
signal social_changed

var _ws: WebSocketPeer
var _hello := false
var _had_name := "" # the name the server already accepted from this phone (a reconnect may meet its own old socket)
var _taken_tries := 0
var _retry := 0.0
## Seconds left to get back into the round after the connection dropped in the middle of one
## (Wi-Fi to 4G, the app in the background for a moment). The room is kept meanwhile and the round
## plays on; the server holds my place for 45 s (`GRACE_MS` in server.js). 0 = not reconnecting.
var held := 0.0
const HOLD := 40.0
var _ping := 0.0

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	font = load("res://assets/fonts/cairo-ar.woff2")
	var lat: FontFile = load("res://assets/fonts/cairo-lat.woff2")
	if font and lat:
		font.fallbacks = [lat, ThemeDB.fallback_font]
		ThemeDB.get_default_theme().default_font = font
	var c := ConfigFile.new()
	if c.load(PATH) == OK:
		username = c.get_value("p", "name", "")
		friends = c.get_value("p", "friends", [])
		url = c.get_value("p", "url", DEFAULT_URL)
		xp = int(c.get_value("p", "xp", 0))
		escapes = int(c.get_value("p", "escapes", 0))
		kills = int(c.get_value("p", "kills", 0))
		secret = bool(c.get_value("p", "secret", false))
		gifted = c.get_value("p", "gifted", [])
		last_char = str(c.get_value("p", "last_char", ""))
		perk = str(c.get_value("p", "perk", ""))
		dance = str(c.get_value("p", "dance", "dance"))
		last_round = c.get_value("p", "last_round", {})
		day = str(c.get_value("p", "day", ""))
		day_n = c.get_value("p", "day_n", [0, 0, 0])
		day_paid = bool(c.get_value("p", "day_paid", false))
		rounds = int(c.get_value("p", "rounds", 0))
		history = c.get_value("p", "history", [])
		bio = str(c.get_value("p", "bio", ""))
		token = str(c.get_value("p", "token", ""))
		display = str(c.get_value("p", "display", ""))
		req_out = c.get_value("p", "req_out", [])
		if day_n.size() != 3: day_n = [0, 0, 0]
	if token.length() < 32: # made once: from now on my username belongs to this phone
		var b := Crypto.new().generate_random_bytes(16)
		token = b.hex_encode()
		save()
	var env_url := OS.get_environment("NF_URL")
	if env_url != "": url = env_url

func save() -> void:
	var c := ConfigFile.new()
	c.set_value("p", "name", username)
	c.set_value("p", "friends", friends)
	c.set_value("p", "url", url)
	c.set_value("p", "xp", xp)
	c.set_value("p", "escapes", escapes)
	c.set_value("p", "kills", kills)
	c.set_value("p", "secret", secret)
	c.set_value("p", "gifted", gifted)
	c.set_value("p", "last_char", last_char)
	c.set_value("p", "perk", perk)
	c.set_value("p", "dance", dance)
	c.set_value("p", "last_round", last_round)
	c.set_value("p", "rounds", rounds)
	c.set_value("p", "history", history)
	c.set_value("p", "bio", bio)
	c.set_value("p", "token", token)
	c.set_value("p", "display", display)
	c.set_value("p", "req_out", req_out)
	c.set_value("p", "day", day)
	c.set_value("p", "day_n", day_n)
	c.set_value("p", "day_paid", day_paid)
	c.save(PATH)

## The hidden character («الفالكيري القرمزية») shows on the owner's phone (the one with the hidden
## tools unlocked) and on every phone he has opened it for.
func has_secret() -> bool:
	return secret or Dev.unlocked

## The six digits that open the hidden character for one username, with no server in between:
## the owner reads them off his phone, the friend types them in on the friends page.
func secret_code(who: String) -> String:
	return "%06d" % (abs(("nf-valk:" + who.strip_edges().to_lower()).hash()) % 1000000)

## A friend typing the code he was given. Arabic-Indic digits count too.
func redeem(code: String) -> bool:
	var c := code.strip_edges()
	for i in 10: c = c.replace(char(0x0660 + i), str(i)).replace(char(0x06F0 + i), str(i))
	if username == "" or c != secret_code(username): return false
	secret = true
	save()
	changed.emit()
	return true

## Owner only: open or shut the hidden character for a friend who is online right now.
func gift(friend: String, on: bool) -> void:
	send({"t": "gift", "to": friend, "on": on})
	var k := friend.to_lower()
	gifted.erase(k)
	if on: gifted.append(k)
	save()
	changed.emit()

## My numbers for the friends' board (the server keeps them only to pass them on).
func my_stats() -> Dictionary:
	return {"name": username, "lv": level(), "xp": xp, "esc": escapes, "kills": kills, "rounds": rounds, "ch": last_char, "bio": bio}

## Where a friend is: "game" (in a round), "room" (in a room's lobby), "menu" (online), "off".
func status_of(n: String) -> String:
	var k := n.to_lower()
	if not online.has(k): return "off"
	return str(status.get(k, "menu"))

## «متصل» and friends, in Arabic, with how long ago for someone offline (from the server's last seen).
func status_text(n: String) -> String:
	match status_of(n):
		"game": return "In a round now"
		"room": return "In a room — waiting"
		"menu": return "Online"
	var seen := int(fstats.get(n.to_lower(), {}).get("seen", 0))
	if seen <= 0: return "Offline"
	var mins := int((Time.get_unix_time_from_system() * 1000.0 - float(seen)) / 60000.0)
	if mins < 1: return "Offline — a moment ago"
	if mins < 60: return "Offline — %d min ago" % mins
	if mins < 60 * 24: return "Offline — %d h ago" % (mins / 60)
	return "Offline — %d days ago" % (mins / 1440)

func set_bio(t: String) -> void:
	bio = t.strip_edges().replace("<", "").replace(">", "").left(60)
	save()
	send_stats()
	changed.emit()

func send_stats() -> void:
	if state == "online": send({"t": "stats", "s": my_stats()})

## Me and every friend the server has numbers for, best first by `by` (esc / kills / lv).
func board(by: String) -> Array:
	var rows := [my_stats()]
	for f in friends:
		var k := str(f).to_lower()
		if fstats.has(k): rows.append(fstats[k])
		else: rows.append({"name": str(f), "lv": 0, "xp": 0, "esc": 0, "kills": 0, "rounds": 0, "none": true})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var x := int(a.get(by, 0)); var y := int(b.get(by, 0))
		if x != y: return x > y
		return int(a.get("xp", 0)) > int(b.get("xp", 0)))
	return rows

func level() -> int:
	return 1 + int(sqrt(xp / 200.0))

## Experience needed for the start of a level (level 1 starts at 0).
func level_xp(lv: int) -> int:
	return int(200.0 * pow(float(maxi(lv, 1) - 1), 2.0))

## How far through the current level I am, 0..1 — for the bar on the player card.
func level_progress() -> float:
	var lv := level()
	var a := level_xp(lv)
	var b := level_xp(lv + 1)
	return clampf(float(xp - a) / maxf(float(b - a), 1.0), 0.0, 1.0)

## Keep the totals of a finished round next to the experience, on the phone.
func record_match(got_out: int, killed: int, map := "", role := "", res := "", score := 0) -> void:
	escapes += maxi(got_out, 0)
	kills += maxi(killed, 0)
	rounds += 1
	if map != "": # the round on my own list
		var t := Time.get_datetime_dict_from_system()
		history.push_front({"d": "%d/%d %02d:%02d" % [t.day, t.month, t.hour, t.minute], "map": map, "role": role,
			"res": res, "score": score, "kills": maxi(killed, 0)})
		if history.size() > HISTORY: history.resize(HISTORY)
	send_stats()
	_roll_day()
	day_n[0] = int(day_n[0]) + 1
	day_n[1] = int(day_n[1]) + maxi(got_out, 0)
	day_n[2] = int(day_n[2]) + maxi(killed, 0)
	if bool(daily().done) and not day_paid: # today's challenge pays once
		day_paid = true
		xp += DAILY_XP
	save()

## The challenge of the day: the same one for everybody on the same date, counted on the phone.
const DAILY := [["Play 3 rounds today", 0, 3], ["Escape once today", 1, 1], ["Escape twice today", 1, 2],
	["Kill 3 survivors as the killer", 2, 3], ["Play 2 rounds today", 0, 2], ["Kill one survivor as the killer", 2, 1]]
const DAILY_XP := 150
## A line that changes with the date, under the challenge.
const WHISPERS := ["A blinking generator is close to done — finish it first", "Don't run near the killer: running makes noise",
	"Two on a hook is faster than one", "Shut the door behind you, but remember it makes noise", "A locker hides you, but not forever",
	"When the gates open, don't wait: the moon won't", "The torch blinds her for a moment — use it", "Crouch-walk past windows",
	"The killer only hears a generator from 8 m", "Don't leave anyone behind"]

func _roll_day() -> void:
	var today := Time.get_date_string_from_system()
	if day == today: return
	day = today
	day_n = [0, 0, 0]
	day_paid = false

func daily() -> Dictionary:
	_roll_day()
	var d: Array = DAILY[absi(day.hash()) % DAILY.size()]
	var have: int = mini(int(day_n[int(d[1])]), int(d[2]))
	return {"text": str(d[0]), "have": have, "need": int(d[2]), "done": have >= int(d[2]),
		"whisper": str(WHISPERS[absi((day + "w").hash()) % WHISPERS.size()])}

## A name for the level, on the player card.
func title() -> String:
	var lv := level()
	if lv >= 20: return "Legend of the Night"
	if lv >= 12: return "Dark Hunter"
	if lv >= 7: return "Seasoned Survivor"
	if lv >= 3: return "Survivor"
	return "Beginner"

func configure(new_name: String, new_url: String) -> void:
	username = new_name.strip_edges()
	if new_url.strip_edges() != "": url = new_url.strip_edges()
	save()
	if _ws: _ws.close()
	_ws = null
	state = "off"; room = {}; online = {}
	_retry = 0.0
	changed.emit()

func send(d: Dictionary) -> void:
	if _ws and _ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
		_ws.send_text(JSON.stringify(d))

func is_online(n: String) -> bool:
	return online.has(n.to_lower())

func in_room() -> bool:
	return room.has("code") and str(room.code) != ""

## A friend request (the Social Sidebar): they see it under Requests and accept or decline.
func add_friend(n: String) -> void:
	n = n.strip_edges()
	if n == "" or n.to_lower() == username.to_lower(): return
	for f in friends:
		if str(f).to_lower() == n.to_lower(): return
	if not (n in req_out): req_out.append(n)
	save()
	send({"t": "freq", "to": n})
	changed.emit()

func accept_friend(n: String) -> void:
	send({"t": "faccept", "from": n})

func decline_friend(n: String) -> void:
	req_in = req_in.filter(func(r): return str(r.name).to_lower() != n.to_lower())
	send({"t": "fdecline", "from": n})
	social_changed.emit()

func cancel_request(n: String) -> void:
	req_out.erase(n)
	save()
	send({"t": "fcancel", "to": n})
	social_changed.emit()

func remove_friend(n: String) -> void:
	friends.erase(n)
	online.erase(n.to_lower())
	save()
	send({"t": "funfriend", "name": n})
	changed.emit()

func set_display(d: String) -> void:
	display = d.strip_edges().left(20)
	save()
	send({"t": "display", "display": display})
	social_changed.emit()

## A friend's display name (their @username if they never set one).
func display_of(n: String) -> String:
	return str(fdisplay.get(n.to_lower(), {}).get("display", n))

## The character on a friend's portrait: the one they play most (their profile), else one from their name.
func char_of(n: String) -> String:
	var ch := str(fdisplay.get(n.to_lower(), {}).get("ch", ""))
	if ch == "": ch = str(fstats.get(n.to_lower(), {}).get("ch", ""))
	if ch == "":
		var pool := ["survivor1", "survivor2", "survivor3", "survivor5", "survivor6", "survivor7", "survivor8", "survivor9", "survivor10"]
		ch = pool[absi(n.to_lower().hash()) % pool.size()]
	return ch

func _process(dt: float) -> void:
	if held > 0.0:
		held -= dt
		if held <= 0.0: # never got back in: the round is lost to me
			held = 0.0
			room = {}
			changed.emit()
			message.emit({"t": "room", "code": ""})
	if _ws == null:
		if username == "" or state == "name_taken": return
		_retry -= dt
		if _retry <= 0.0:
			_ws = WebSocketPeer.new()
			_hello = false
			if _ws.connect_to_url(url) != OK:
				_ws = null; _retry = 4.0
				return
			state = "connecting"
			changed.emit()
		return
	_ws.poll()
	match _ws.get_ready_state():
		WebSocketPeer.STATE_OPEN:
			if not _hello:
				_hello = true
				var h := {"t": "hello", "name": username, "friends": friends, "stats": my_stats(), "token": token, "out": req_out}
				if display != "": h["display"] = display
				if held > 0.0 and in_room(): h["room"] = str(room.code) # I was in a round: give me my place back
				send(h)
			while _ws.get_available_packet_count() > 0:
				var m = JSON.parse_string(_ws.get_packet().get_string_from_utf8())
				if m is Dictionary and m.has("t"): _handle(m)
			_ping += dt
			if _ping > 20.0:
				_ping = 0.0
				send({"t": "ping"})
		WebSocketPeer.STATE_CLOSED:
			_ws = null
			_retry = 4.0
			var was_in_room := in_room()
			if was_in_room and str(room.get("state", "")) == "game" and state == "online" and held <= 0.0:
				# dropped in the middle of a round: keep the room and try again at once
				held = HOLD
				_retry = 0.5
				online = {}
				state = "off"
				changed.emit()
				message.emit({"t": "net_lost"})
				return
			if held > 0.0: # still trying to get back in
				_retry = 2.0
				if state != "name_taken": state = "off"
				changed.emit()
				return
			room = {}; online = {}
			if state != "name_taken": state = "off"
			changed.emit()
			if was_in_room: message.emit({"t": "room", "code": ""})

func _handle(m: Dictionary) -> void:
	match str(m.t):
		"welcome":
			state = "online"
			_had_name = username.to_lower()
			_taken_tries = 0
		"friends":
			online = {}
			status = {}
			for n in m.get("online", []): online[str(n).to_lower()] = true
			var stt = m.get("status", {})
			if stt is Dictionary:
				for n in stt: status[str(n).to_lower()] = str(stt[n])
			for row in m.get("stats", []):
				if row is Dictionary: fstats[str(row.get("name", "")).to_lower()] = row
		"social": # my friends, the requests I got and sent (the server keeps them; my copy is resent with hello)
			var fl: Array = []
			for r in m.get("friends", []):
				if r is Dictionary:
					fl.append(str(r.name))
					fdisplay[str(r.name).to_lower()] = r
			friends = fl
			req_in = (m.get("inc", []) as Array).filter(func(r): return r is Dictionary)
			for r in req_in: fdisplay[str(r.name).to_lower()] = r
			var outs: Array = []
			for r in m.get("out", []):
				if r is Dictionary:
					outs.append(str(r.name))
					fdisplay[str(r.name).to_lower()] = r
			req_out = outs
			var me = m.get("me", {})
			if me is Dictionary and str(me.get("display", "")) != "" and display == "": display = str(me.display)
			save()
			social_changed.emit()
		"freq_in":
			social_note = "%s sent you a friend request" % str(m.get("display", m.get("from", "")))
			social_changed.emit()
		"freq_ok":
			social_note = "%s accepted your friend request" % str(m.get("display", m.get("from", "")))
			social_changed.emit()
		"fstats": # a friend finished a round
			if m.get("s") is Dictionary: fstats[str(m.s.get("name", "")).to_lower()] = m.s
		"presence":
			var pk := str(m.name).to_lower()
			if m.get("online", false):
				online[pk] = true
				status[pk] = str(m.get("st", "menu"))
			else:
				online.erase(pk)
				status.erase(pk)
				if fstats.has(pk) and m.has("seen"): fstats[pk]["seen"] = m.seen
		"room":
			var was := str(room.get("code", ""))
			if held > 0.0:
				held = 0.0
				if str(m.get("code", "")) != "": message.emit({"t": "net_back"})
			room = m if str(m.get("code", "")) != "" else {}
			# just walked into a room: tell it the perk I picked («المسعف»), if it does not know yet
			if room.has("code") and str(room.code) != was and perk != "":
				for p in room.get("players", []):
					if str(p.get("name", "")) == username and str(p.get("perk", "")) != perk: send({"t": "set", "perk": perk})
		"started": # the server sends no new room list when a round starts: note it here (a dropped connection keeps the room only in a round)
			if in_room(): room["state"] = "game"
		"gift": # the owner opened (or shut) the hidden character for me
			secret = bool(m.get("on", true))
			save()
		"error":
			if str(m.get("code", "")) == "name_owned": # this username belongs to another player's phone
				state = "name_taken"
				_ws.close()
			elif str(m.get("code", "")) == "name_taken":
				# coming back after a dropped connection, the server may still hold my old one for a
				# few seconds: try again (a few times) instead of giving up on my own name
				if _had_name == username.to_lower() and _taken_tries < 6:
					_taken_tries += 1
					_ws.close()
				else:
					state = "name_taken"
					_ws.close()
	changed.emit()
	message.emit(m)
