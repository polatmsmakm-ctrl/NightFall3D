extends Node
## Voice chat (autoload "Voice"): Agora's voice SDK through the `NFVoiceRTC` GDExtension
## (native/nfvoice, iOS only). Everyone in an online room talks in one Agora channel ("nf" + the room
## code), in the lobby and through the round.
##
## The owner wanted it to sound like a voice room in HelloTalk: natural, clear, quick. So: Agora's
## chat-room audio (echo cancellation, gain control, full-band voice), its AI noise suppression in the
## ultra-low-latency mode (changeable in Settings), no effect on anyone's voice — except the killer's
## optional voice changer, off by default and only on the killer's own mic.
##
## The token: the phone asks the server (`{t:"vtok"}`); the server signs one with the App Certificate
## that lives only on Render (AGORA_APPID / AGORA_CERT) and answers with the App ID, the channel and my
## uid. No keys are built into the app.
##
## «Team»: a survivor who turns it on is heard by survivors only and hears only survivors. The room
## list carries everyone's switch (`vt`, sent with `{t:"vteam", on}`), and each phone mutes the voices
## it must not play: the killer's phone mutes Team survivors, a Team survivor's phone mutes the killer.

signal changed

const CFG := "user://voice.cfg"
const TALK_HOLD := 0.5    # seconds a name stays in "Talking" after the voice stops
const TALK_VOL := 18      # Agora's 0-255 level above which (with its voice detection) someone is talking
## «Killer voice»: what the others hear from my mic while I play the killer (NFVoiceRTC.set_fx).
const KILLER_VOICES := ["Off", "Deep", "Heavy", "Beast", "Demon"]
## «Noise reduction» (Agora's AI noise suppression): [label, mode]. Low delay is the default.
const AINS := [["Low delay", 2], ["Balanced", 0], ["Strong", 1], ["Off", -1]]

var enabled := true    # «Voice chat» in the settings
var mic := false       # my mic open (off every time I join: nobody is on air by surprise)
var listen := true     # the speaker button: hear the others (off = deafened)
var team_only := false # survivors: «Team»
var volume := 100      # what I hear, 0..200 (Agora's playback volume: 100 = as sent)
var killer_voice := 0  # index into KILLER_VOICES (off by default)
var ains := 0          # index into AINS
var hear_me := false   # «Hear myself»: my mic back in my earphones, to try the voice
var state := "off"     # off / token / joining / in / error / denied
var talking := {}      # username -> seconds the name still shows
var level := 0.0       # my own mic level, 0..1 (the ring on the mic button)
var quality := 0       # Agora's network quality of my link: 0 unknown, 1 excellent .. 6 down
var delay_ms := -1     # how late the others' voices arrive (network + jitter buffer), averaged
var note := ""
var test_phase := ""   # «Test mic»: "" / ask / rec / play / live (in a channel: my level as the others get it) / denied
var test_level := 0.0
var _test_t := 0.0
var _test_mic_was := false

var _rtc: Object = null
var _room := ""        # the Agora channel I am in (or joining)
var _want := ""
var _retry := 0.0
var _tok_wait := 0.0
var _fx := -1
var _mon := false
var _muted := {}       # uid -> true for the voices this phone must not play (Team rules)
var _uids := {}        # uid -> username
var _delays := {}      # uid -> latest delay (ms)
var _changed_t := 0.0
var _ui: CanvasLayer
var _box: HBoxContainer
var _mic_b: VBtn
var _spk_b: VBtn
var _team_b: VBtn
var _talk_l: Label

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	if ClassDB.class_exists("NFVoiceRTC"):
		_rtc = ClassDB.instantiate("NFVoiceRTC")
	Net.message.connect(_on_net)
	_build_ui()

## Can voice chat run on this phone at all (the extension is in the app)?
func available() -> bool:
	return _rtc != null

## A player's Agora uid: FNV-1a (32 bit) of the lowercase username, never 0 — the server makes the
## same number (server/agora.js uidOf), so voices and names line up with no lookup.
static func uid(n: String) -> int:
	var h := 2166136261
	for b in n.to_lower().to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	return 1 if h == 0 else h

func my_role() -> String:
	return _role(Net.username)

func _role(n: String) -> String:
	for p in Net.room.get("players", []):
		if str(p.get("name", "")) == n: return str(p.get("role", "survivor"))
	return "survivor"

func _team_of(n: String) -> bool:
	for p in Net.room.get("players", []):
		if str(p.get("name", "")) == n: return bool(p.get("vt", false))
	return false

func is_talking(n: String) -> bool:
	return float(talking.get(n, 0.0)) > 0.0

## The voice buttons' area on screen: the round must not take these touches as a look or a move.
func in_ui(pos: Vector2) -> bool:
	return _box != null and _box.visible and _box.get_global_rect().grow(6.0).has_point(pos)

# ---------------------------------------------------------------- what the player switches

func toggle_mic() -> void:
	if state != "in" and state != "denied": return
	if not mic:
		var p := int(_rtc.mic_permission()) # 0 not asked yet, 1 refused, 2 allowed
		if p == 1:
			state = "denied"
			note = "Mic blocked: allow NightFall in iPhone Settings > Privacy > Microphone"
			_refresh(); return
		if p == 0:
			_rtc.request_mic() # iOS asks; the answer comes back as a "perm" event and opens the mic
			return
	if state == "denied": state = "in"
	_set_mic(not mic)

func _set_mic(on: bool) -> void:
	mic = on
	_rtc.set_mic(mic)
	if not mic: level = 0.0
	_fx = -1 # set the voice again on the open mic
	_mon = false
	_refresh()

func toggle_listen() -> void:
	listen = not listen
	if state == "in": _rtc.set_listen(listen)
	if not listen: talking = {}
	_refresh()

func toggle_team() -> void:
	if my_role() == "killer": return
	team_only = not team_only
	_save()
	_send({"t": "vteam", "on": team_only})
	_refresh()

func set_killer_voice(i: int) -> void:
	killer_voice = clampi(i, 0, KILLER_VOICES.size() - 1)
	_save()
	_fx = -1

func killer_voice_name() -> String:
	return str(KILLER_VOICES[killer_voice])

func set_hear_me(on: bool) -> void:
	hear_me = on

func set_ains(i: int) -> void:
	ains = clampi(i, 0, AINS.size() - 1)
	_save()
	if state == "in": _rtc.set_ains(int(AINS[ains][1]))

func ains_name() -> String:
	return str(AINS[ains][0])

func set_enabled(on: bool) -> void:
	enabled = on
	_save()
	if not on: _leave()
	_refresh()

func set_volume(v: int) -> void:
	volume = clampi(v, 0, 200)
	_save()
	if state == "in": _rtc.set_volume(volume)

## One line for the settings panel: the link, the delay.
func status_text() -> String:
	if not available(): return "Voice chat is not in this build"
	if state != "in": return "Voice: " + str({"off": "not in a room", "token": "connecting…", "joining": "connecting…", "error": note, "denied": "mic blocked"}.get(state, state))
	var q: String = ["checking", "excellent", "good", "fair", "poor", "bad", "down"][clampi(quality, 0, 6)]
	var t := "Connection: %s" % q
	if delay_ms >= 0: t += "   ·   Voice delay: %d ms" % delay_ms
	return t

# ---------------------------------------------------------------- «Test mic»

## Settings → «Test mic». Outside a voice channel: 4 s recorded and played back on the loudspeaker.
## In a channel (lobby or round): the mic opens for 6 s and the bar shows my voice as Agora sends it.
func start_mic_test() -> void:
	if not available(): return
	if test_phase in ["rec", "play", "live", "ask"]:
		stop_mic_test(); return
	var p := int(_rtc.mic_permission())
	if p == 1:
		test_phase = "denied"; return
	if p == 0:
		test_phase = "ask"
		_rtc.request_mic()
		return
	if state == "in":
		_test_mic_was = mic
		if not mic: _set_mic(true)
		test_phase = "live"; _test_t = 6.0
		return
	if int(_rtc.mic_test(4.0)) == 0: test_phase = "rec"
	else: test_phase = "denied"

func stop_mic_test() -> void:
	if test_phase == "live":
		if not _test_mic_was and mic: _set_mic(false)
	elif test_phase in ["rec", "play"]:
		_rtc.mic_test_stop()
	test_phase = ""
	test_level = 0.0

func test_text() -> String:
	match test_phase:
		"ask": return "Allow the microphone…"
		"rec": return "Recording — say something…"
		"play": return "Playing it back…"
		"live": return "Speak — this is what the others get (%d s)" % ceili(_test_t)
		"denied": return "Mic blocked: allow NightFall in iPhone Settings > Privacy > Microphone"
	return "Test mic"

func _step_test(dt: float) -> void:
	if test_phase in ["rec", "play"]:
		test_level = lerpf(test_level, float(_rtc.mic_test_level()), 0.5)
	elif test_phase == "live":
		test_level = level
		_test_t -= dt
		if _test_t <= 0.0 or state != "in": stop_mic_test()

## The Settings row: the button and a level bar that moves with the voice.
func mic_test_row() -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 6)
	var b := Button.new()
	b.custom_minimum_size.y = 46
	b.text = test_text()
	b.pressed.connect(start_mic_test)
	NFUI.dress(b, "mic")
	v.add_child(b)
	var m := MicMeter.new()
	m.button = b
	v.add_child(m)
	m.tree_exiting.connect(func() -> void: if test_phase != "": stop_mic_test())
	return v

class MicMeter extends Control:
	var button: Button
	func _init() -> void:
		custom_minimum_size = Vector2(0, 16)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
	func _process(_dt: float) -> void:
		var vc = Engine.get_main_loop().root.get_node_or_null("Voice")
		if vc == null: return
		if button and button.text != vc.test_text(): button.text = vc.test_text()
		queue_redraw()
	func _draw() -> void:
		var vc = Engine.get_main_loop().root.get_node_or_null("Voice")
		var lv: float = vc.test_level if vc else 0.0
		var r := Rect2(Vector2.ZERO, size)
		draw_rect(r, Color(0.04, 0.03, 0.035, 0.9))
		var n := 24
		var gap := 3.0
		var w := (size.x - gap * (n - 1)) / n
		for i in n:
			var on := float(i) / n < lv
			var col := Color(0.3, 0.9, 0.45) if i < n * 0.65 else (Color(0.95, 0.8, 0.3) if i < n * 0.88 else Color(0.95, 0.3, 0.25))
			draw_rect(Rect2(i * (w + gap), 2, w, size.y - 4), col if on else Color(col, 0.13))

# ---------------------------------------------------------------- the channel

func _process(dt: float) -> void:
	if test_phase != "" and available(): _step_test(dt)
	for n in talking.keys():
		talking[n] = float(talking[n]) - dt
		if float(talking[n]) <= 0.0: talking.erase(n)
	if not available():
		if _box: _box.visible = false
		return
	for e in _rtc.pop_events(): _on_event(e)
	_want = ""
	if enabled and Net.state == "online" and Net.in_room(): _want = "nf" + str(Net.room.code)
	if _want != _room:
		if _room != "": _leave()
		_retry -= dt
		if _want != "" and _retry <= 0.0 and state != "token": _ask_token()
	if state == "token":
		_tok_wait -= dt
		if _tok_wait <= 0.0: state = "off"; _retry = 3.0 # no answer: ask again
	if _room != "" and state == "in":
		var killer := my_role() == "killer"
		if killer and team_only:
			team_only = false
		var want_fx: int = killer_voice if killer else 0
		if mic and want_fx != _fx:
			_fx = want_fx
			_rtc.set_fx(want_fx)
		var want_mon := hear_me and mic
		if want_mon != _mon:
			_mon = want_mon
			_rtc.set_monitor(want_mon)
		_apply_mutes()
	_changed_t -= dt
	if _changed_t <= 0.0:
		_changed_t = 1.0
		changed.emit()
	_refresh()

var sent: Array = [] # the last messages to the server (the headless test reads them)
func _send(d: Dictionary) -> void:
	sent.append(d)
	if sent.size() > 20: sent.pop_front()
	Net.send(d)

func _ask_token() -> void:
	state = "token"
	_tok_wait = 8.0
	_send({"t": "vtok"})
	_refresh()

func _on_net(m: Dictionary) -> void:
	match str(m.get("t", "")):
		"vtok": _got_token(m)
		"room":
			# a phone that comes back into a room tells the others its Team switch again
			if team_only and Net.in_room() and my_role() != "killer" and not _team_of(Net.username):
				_send({"t": "vteam", "on": true})

func _got_token(m: Dictionary) -> void:
	if str(m.get("err", "")) != "":
		state = "error"; note = "Voice chat is off on the server"; _retry = 60.0
		_refresh(); return
	var tok := str(m.get("tok", ""))
	if state == "in" and _room == str(m.get("ch", "")):
		_rtc.renew(tok) # Agora said the old one runs out
		return
	if state != "token" or _want == "" or str(m.get("ch", "")) != _want: return
	if test_phase in ["rec", "play"]: stop_mic_test()
	var r := int(_rtc.init(str(m.get("app", ""))))
	if r != 0:
		state = "error"; note = "Voice chat could not start (%d)" % r; _retry = 10.0
		_refresh(); return
	mic = false
	_fx = -1
	_mon = false
	_muted = {}
	_delays = {}
	delay_ms = -1
	quality = 0
	_rtc.set_ains(int(AINS[ains][1]))
	var r2 := int(_rtc.join(_want, tok, int(m.get("uid", uid(Net.username)))))
	_room = _want
	state = "joining"
	if r2 != 0:
		state = "error"; note = "Voice chat could not join (%d)" % r2
		_room = ""; _retry = 10.0
	if team_only and my_role() != "killer": _send({"t": "vteam", "on": true})
	_refresh()

func _leave() -> void:
	if _rtc and _room != "":
		if _mon: _rtc.set_monitor(false)
		_rtc.leave()
	_fx = -1
	_mon = false
	_room = ""
	mic = false
	level = 0.0
	talking = {}
	_muted = {}
	state = "off"
	_refresh()

## The Team rules, on this phone: which voices not to play.
func _apply_mutes() -> void:
	var me_killer := my_role() == "killer"
	var want := {}
	# in the lobby everyone (the killer too) hears everyone: «Team» only counts once the round starts
	var in_round := str(Net.room.get("state", "")) == "game"
	for p in (Net.room.get("players", []) if in_round else []):
		var n := str(p.get("name", ""))
		if n == Net.username or n == "": continue
		var them_killer := str(p.get("role", "")) == "killer"
		var mute := false
		if me_killer and bool(p.get("vt", false)): mute = true          # a Team survivor: not for the killer
		elif not me_killer and team_only and them_killer: mute = true   # I am on Team: no killer in my ears
		var u := uid(n)
		_uids[u] = n
		if mute: want[u] = true
	for u in want:
		if not _muted.has(u): _rtc.mute_remote(u, true)
	for u in _muted:
		if not want.has(u): _rtc.mute_remote(u, false)
	_muted = want

func _name_of(u: int) -> String:
	if _uids.has(u): return str(_uids[u])
	for p in Net.room.get("players", []):
		var n := str(p.get("name", ""))
		if uid(n) == u:
			_uids[u] = n
			return n
	return ""

func _on_event(e: Dictionary) -> void:
	match str(e.get("type", "")):
		"perm": # iOS answered the mic prompt
			if test_phase == "ask":
				test_phase = ""
				if int(e.get("granted", 0)) == 1: start_mic_test()
				else: test_phase = "denied"
				return
			if int(e.get("granted", 0)) == 1:
				if state == "in" or state == "denied":
					state = "in"; note = ""
					_set_mic(true)
			else:
				state = "denied"
				note = "Mic blocked: allow NightFall in iPhone Settings > Privacy > Microphone"
		"joined":
			state = "in"; note = ""
			_rtc.set_listen(listen)
			_rtc.set_volume(volume)
			_rtc.set_mic(false)
		"left":
			if _room == "": state = "off"
		"error":
			var c := int(e.get("code", 0))
			if c in [101, 102, 109, 110]: # bad App ID / channel / token: ask the server again
				state = "error"; note = "Voice chat error %d, retrying" % c
				_rtc.leave(); _room = ""; _retry = 5.0
		"conn": # 1 disconnected, 2 connecting, 3 connected, 4 reconnecting, 5 failed
			var s := int(e.get("state", 0))
			if s == 4: note = "Voice reconnecting…"
			elif s == 3: note = ""
			elif s == 5:
				state = "error"; note = "Voice chat dropped, reconnecting"
				_rtc.leave(); _room = ""; _retry = 3.0
		"expire":
			if state == "in": _send({"t": "vtok"})
		"vol":
			for row in e.get("list", []):
				if not (row is Array) or row.size() < 3: continue
				var u := int(row[0]); var v := int(row[1]); var vad := int(row[2])
				if u == 0:
					level = lerpf(level, clampf(float(v) / 160.0, 0.0, 1.0), 0.6) if mic else 0.0
					continue
				if v >= TALK_VOL and vad != 0 or v >= TALK_VOL * 3:
					var n := _name_of(u)
					if n != "" and not _muted.has(u) and listen: talking[n] = TALK_HOLD
		"net":
			quality = maxi(int(e.get("tx", 0)), int(e.get("rx", 0)))
		"delay":
			var d := int(e.get("net", -1)) + int(e.get("jitter", 0))
			if int(e.get("net", -1)) >= 0: _delays[int(e.get("uid", 0))] = d
			if not _delays.is_empty():
				var s2 := 0
				for k in _delays: s2 += int(_delays[k])
				delay_ms = int(round(float(s2) / _delays.size()))
		"test":
			var ph := str(e.get("phase", ""))
			if test_phase in ["rec", "play"]:
				test_phase = "" if ph == "done" else ph
				if ph == "done": test_level = 0.0
		"user_off":
			_delays.erase(int(e.get("uid", 0)))

# ---------------------------------------------------------------- on screen

## A round voice button: dark disc, a ring in the state's colour, a drawn icon, a short label under
## it. The mic's ring also shows how loud I am; a struck-through icon means off.
class VBtn extends Control:
	signal pressed
	var icon := "mic"
	var label := ""
	var ring := Color(1, 1, 1, 0.5)
	var fill := Color(0.06, 0.05, 0.06, 0.82)
	var slash := false
	var level := 0.0
	var dim := false
	var _down := 0.0
	const R := 25.0

	func _init() -> void:
		custom_minimum_size = Vector2(62, 74)
		mouse_filter = Control.MOUSE_FILTER_STOP

	func _gui_input(ev: InputEvent) -> void:
		# a finger arrives as an emulated mouse press (the project's default), so only that counts
		var tap: bool = ev is InputEventMouseButton and ev.button_index == MOUSE_BUTTON_LEFT and ev.pressed
		if tap and not dim:
			_down = 1.0
			NFUI.click()
			pressed.emit()
			accept_event()

	func _process(dt: float) -> void:
		if _down > 0.0:
			_down = maxf(0.0, _down - dt * 5.0)
			queue_redraw()

	func _draw() -> void:
		var c := Vector2(size.x / 2.0, R + 3.0)
		var r := R * (1.0 - 0.08 * _down)
		var a := 0.45 if dim else 1.0
		draw_circle(c + Vector2(0, 2), r + 2.0, Color(0, 0, 0, 0.45 * a))
		draw_circle(c, r, Color(fill, fill.a * a))
		draw_arc(c, r - 1.0, 0.0, TAU, 48, Color(ring, ring.a * a), 2.5, true)
		if level > 0.02: # the live level: a bright arc that grows round the ring
			draw_arc(c, r + 3.0, -PI / 2.0, -PI / 2.0 + TAU * clampf(level, 0.0, 1.0), 40, Color(ring, 0.95 * a), 3.0, true)
		var ic := Color(0.95, 0.93, 0.92, a) if not slash else Color(0.75, 0.72, 0.72, 0.8 * a)
		NFIcons.draw(self, icon, c, 18.0, ic)
		if slash:
			draw_line(c + Vector2(-13, -13), c + Vector2(13, 13), Color(0, 0, 0, 0.8 * a), 5.0, true)
			draw_line(c + Vector2(-13, -13), c + Vector2(13, 13), Color(0.95, 0.25, 0.2, a), 2.6, true)
		var f := ThemeDB.fallback_font
		var fs := 13
		var w := f.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var p := Vector2((size.x - w) / 2.0, R * 2.0 + 20.0)
		draw_string_outline(f, p, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, 4, Color(0, 0, 0, 0.9 * a))
		draw_string(f, p, label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(ring.lerp(Color.WHITE, 0.45), a))

func _build_ui() -> void:
	_ui = CanvasLayer.new(); _ui.layer = 21
	add_child(_ui)
	_box = HBoxContainer.new()
	_box.add_theme_constant_override("separation", 4)
	_box.visible = false
	_ui.add_child(_box)
	_mic_b = VBtn.new(); _mic_b.pressed.connect(toggle_mic); _box.add_child(_mic_b)
	_spk_b = VBtn.new(); _spk_b.pressed.connect(toggle_listen); _box.add_child(_spk_b)
	_team_b = VBtn.new(); _team_b.pressed.connect(toggle_team); _box.add_child(_team_b)
	_talk_l = Label.new()
	_talk_l.theme = NFUI.theme()
	_talk_l.add_theme_font_size_override("font_size", 15)
	_talk_l.add_theme_color_override("font_color", Color(0.55, 1.0, 0.6))
	_talk_l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_talk_l.add_theme_constant_override("outline_size", 5)
	_talk_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_talk_l)

const GREEN := Color(0.35, 0.95, 0.5)
const RED := Color(0.9, 0.22, 0.2)
const BLUE := Color(0.4, 0.75, 1.0)
const GREY := Color(0.7, 0.68, 0.68, 0.7)

func _refresh() -> void:
	if _box == null: return
	var show := available() and enabled and _want != "" and not Gfx.menu_open
	_box.visible = show
	_talk_l.visible = show
	if not show: return
	var vp := get_viewport().get_visible_rect().size
	var ins := NFUI.safe_insets(get_viewport())
	var killer := my_role() == "killer"
	# the mic
	var live := state == "in" or state == "denied"
	_mic_b.dim = not live
	_mic_b.icon = "mic" if mic else "mic_off"
	_mic_b.slash = false # the mic_off icon is already struck through
	_mic_b.ring = GREEN if mic else (RED if state == "denied" else GREY)
	_mic_b.fill = Color(0.04, 0.16, 0.07, 0.88) if mic else Color(0.06, 0.05, 0.06, 0.82)
	_mic_b.level = level if mic else 0.0
	_mic_b.label = "…" if state in ["token", "joining"] else ("Blocked" if state == "denied" else ("Mic on" if mic else "Mic off"))
	# the speaker: hear the others
	_spk_b.dim = state != "in"
	_spk_b.icon = "speaker"
	_spk_b.slash = not listen
	_spk_b.ring = GREEN if listen else RED
	_spk_b.fill = Color(0.06, 0.05, 0.06, 0.82)
	_spk_b.label = "Sound" if listen else "Muted"
	# Team / All (survivors only)
	_team_b.visible = not killer
	_team_b.icon = "team" if team_only else "speaker"
	_team_b.slash = false
	_team_b.ring = BLUE if team_only else Color(0.9, 0.85, 0.8, 0.7)
	_team_b.fill = Color(0.04, 0.09, 0.16, 0.88) if team_only else Color(0.06, 0.05, 0.06, 0.82)
	_team_b.label = "Team" if team_only else "All"
	_team_b.dim = false
	for b in [_mic_b, _spk_b, _team_b]: b.queue_redraw()
	# to the left of the Settings button (top right), clear of the safe-area edge
	var w := _box.get_combined_minimum_size().x
	var cw: float = Chat.pill_width() # the Chat pill sits between Settings and these
	_box.position = Vector2(vp.x - ins.y - 150.0 - 12.0 - cw - w, 2.0)
	var who: Array = []
	for n in talking:
		if float(talking[n]) > 0.0: who.append(Net.display_of(n))
	if mic and level > 0.12: who.push_front("You")
	var t := ""
	if not who.is_empty(): t = "Talking: " + ", ".join(who)
	if note != "": t = note if t == "" else t + "\n" + note
	if team_only and not killer:
		var tl := "Team only — the killer can't hear you" if str(Net.room.get("state", "")) == "game" else "Team starts with the round — in the lobby everyone hears everyone"
		t = tl + ("\n" + t if t != "" else "")
	_talk_l.text = t
	_talk_l.position = Vector2(vp.x - ins.y - 150.0 - 12.0 - cw - maxf(w, 300.0), 78.0)
	_talk_l.size = Vector2(maxf(w, 300.0), 60.0)
	_talk_l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

# ---------------------------------------------------------------- saved

func _load() -> void:
	var c := ConfigFile.new()
	if c.load(CFG) != OK: return
	enabled = bool(c.get_value("v", "enabled", true))
	team_only = bool(c.get_value("v", "team_only", false))
	volume = int(c.get_value("v", "volume", 100))
	killer_voice = clampi(int(c.get_value("v", "killer_voice", 0)), 0, KILLER_VOICES.size() - 1)
	ains = clampi(int(c.get_value("v", "ains", 0)), 0, AINS.size() - 1)

func _save() -> void:
	var c := ConfigFile.new()
	c.set_value("v", "enabled", enabled)
	c.set_value("v", "team_only", team_only)
	c.set_value("v", "volume", volume)
	c.set_value("v", "killer_voice", killer_voice)
	c.set_value("v", "ains", ains)
	c.save(CFG)
