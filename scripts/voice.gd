extends Node
## Voice chat (autoload "Voice"): Tencent Cloud GME through the `NFVoiceGME` GDExtension
## (native/nfvoice, iOS only). Everyone in an online room talks in one GME room ("nf" + the room
## code), in the lobby and through the round. GME's range voice does the teams: survivors are team 1,
## the killer team 2, all at the same spot with a huge range, so in the "everyone" mode (WORLD)
## everyone hears everyone; a survivor who turns «Team» on (TEAM mode) is heard by survivors only
## (and hears only them) until they turn it off again.
## The AppID and permission key come from the GitHub secrets GME_APPID / GME_KEY, written into
## scripts/voice_keys.gd at build time (never committed). With no keys, no extension (desktop, the
## headless tests) or voice switched off in the settings, nothing here does anything.

signal changed

const CFG := "user://voice.cfg"
const KEYS := "res://scripts/voice_keys.gd"
const TEAM_SURV := 1
const TEAM_KILLER := 2
const RANGE := 100000 # everyone hears everyone in WORLD mode: one spot, a range no map reaches
const TALK_HOLD := 0.6 # seconds a speaker icon stays after their audio stops

# GME event types (ITMG_MAIN_EVENT_TYPE in TMGEngine.h) and user-update ids (ITMG_EVENT_ID_USER_*);
# the native side passes the raw numbers, `NFVoiceGME.consts()` overrides these with the header's own.
var EV_ENTER := 1
var EV_EXIT := 2
var EV_DISCONNECT := 3
var EV_USER_UPDATE := 4
var EV_RECONNECT_START := 5
var EV_RECONNECT_OK := 6
var ID_HAS_AUDIO := 5
var ID_NO_AUDIO := 6

var enabled := true    # «Voice chat» in the settings
var mic := false       # my mic open (off every time I join: nobody is on air by surprise)
var team_only := false # survivors: «Team» — only survivors hear me (and I hear only them)
var volume := 100      # what I hear, 0..200 (GME's speaker volume)
## «Killer voice»: GME's real-time voice changer on my mic while I play the killer (the others hear it;
## off as a survivor). [label, GME's ITMG_VOICE_TYPE]: 2 Uncle (a deeper, natural man's voice),
## 4 Fatty (low and thick), 8 Animal (a caged beast's growl), 5 Heavy metal (a metallic demon).
const KILLER_VOICES := [["Off", 0], ["Deep", 2], ["Heavy", 4], ["Beast", 8], ["Demon", 5]]
var killer_voice := 0  # index into KILLER_VOICES (off by default: optional)
var hear_me := false   # «Hear myself»: my own mic back in my ears, to try the voice (GME loop-back)
var _fx := -1          # the voice type GME has now (-1: not set since joining / the mic opened)
var _loop := false
var state := "off"     # off / joining / in / error / denied (mic permission refused)
var talking := {}      # username -> seconds the speaker icon still shows
var note := ""         # the last thing worth saying on screen ("Mic blocked: allow it in Settings")

var _gme: Object = null
var _app := ""
var _key := ""
var _inited := false
var _room := ""        # the GME room I am in (or entering)
var _want := ""        # the GME room I should be in
var _team := 0
var _pos_t := 0.0
var _retry := 0.0
var _names := {}       # GME openID -> username
var _ui: CanvasLayer
var _box: HBoxContainer
var _mic_b: Button
var _team_b: Button
var _talk_l: Label

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_load()
	if ResourceLoader.exists(KEYS):
		var k = load(KEYS)
		if k:
			_app = str(k.APP_ID).strip_edges()
			_key = str(k.KEY).strip_edges()
	if ClassDB.class_exists("NFVoiceGME"):
		_gme = ClassDB.instantiate("NFVoiceGME")
		if _gme and _gme.has_method("consts"):
			var c: Dictionary = _gme.consts()
			EV_ENTER = int(c.get("enter", EV_ENTER)); EV_EXIT = int(c.get("exit", EV_EXIT))
			EV_DISCONNECT = int(c.get("disconnect", EV_DISCONNECT)); EV_USER_UPDATE = int(c.get("user_update", EV_USER_UPDATE))
			EV_RECONNECT_START = int(c.get("reconnect_start", EV_RECONNECT_START)); EV_RECONNECT_OK = int(c.get("reconnect_ok", EV_RECONNECT_OK))
			ID_HAS_AUDIO = int(c.get("has_audio", ID_HAS_AUDIO)); ID_NO_AUDIO = int(c.get("no_audio", ID_NO_AUDIO))
	_build_ui()

## Can voice chat run on this phone at all (the extension is in the app and the keys were built in)?
func available() -> bool:
	return _gme != null and _app != "" and _key != ""

## A player's GME openID: a number above 10000 made from the username, so every phone works out
## everyone's id by itself (no server message needed).
static func oid(n: String) -> String:
	var h := 2166136261
	for b in n.to_lower().to_utf8_buffer():
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	return str(100000 + h)

func my_role() -> String:
	for p in Net.room.get("players", []):
		if str(p.get("name", "")) == Net.username: return str(p.get("role", "survivor"))
	return "survivor"

func is_talking(n: String) -> bool:
	return float(talking.get(n, 0.0)) > 0.0

## The voice panel's area on screen: the round must not take these touches as a look or a move.
func in_ui(pos: Vector2) -> bool:
	return _box != null and _box.visible and _box.get_global_rect().grow(6.0).has_point(pos)

# ---------------------------------------------------------------- what the player switches

func toggle_mic() -> void:
	if state != "in": return
	if not mic and _gme.has_method("mic_permission"):
		var p := int(_gme.mic_permission()) # 0 undetermined, 1 denied, 2 granted
		if p == 1:
			state = "denied"
			note = "Mic blocked: allow NightFall in iPhone Settings > Privacy > Microphone"
			_refresh(); return
		if p == 0:
			_gme.request_mic() # iOS asks; the answer comes back as an event and opens the mic
			note = ""
			return
	mic = not mic
	_gme.set_mic(mic)
	_fx = -1 # GME takes the voice changer after the mic is open: set it again
	_refresh()

## The killer's voice: 0 = off. Applied (and re-applied) by _process while I am in and the killer.
func set_killer_voice(i: int) -> void:
	killer_voice = clampi(i, 0, KILLER_VOICES.size() - 1)
	_save()
	_fx = -1

func killer_voice_name() -> String:
	return str(KILLER_VOICES[killer_voice][0])

func set_hear_me(on: bool) -> void:
	hear_me = on
	_fx = -1

func toggle_team() -> void:
	if my_role() == "killer": return
	team_only = not team_only
	_save()
	if state == "in": _gme.set_team_only(team_only)
	_refresh()

func set_enabled(on: bool) -> void:
	enabled = on
	_save()
	if not on: _leave()
	_refresh()

func set_volume(v: int) -> void:
	volume = clampi(v, 0, 200)
	_save()
	if state == "in": _gme.set_volume(volume)

# ---------------------------------------------------------------- the room

func _process(dt: float) -> void:
	for n in talking.keys():
		talking[n] = float(talking[n]) - dt
		if float(talking[n]) <= 0.0: talking.erase(n)
	if not available():
		if _box: _box.visible = false
		return
	_gme.poll()
	for e in _gme.pop_events(): _on_event(e)
	_want = ""
	if enabled and Net.state == "online" and Net.in_room(): _want = "nf" + str(Net.room.code)
	if _want != _room:
		if _room != "": _leave()
		_retry -= dt
		if _want != "" and _retry <= 0.0: _join(_want)
	elif _room != "" and state == "in":
		var t := TEAM_KILLER if my_role() == "killer" else TEAM_SURV
		if t != _team:
			_team = t
			_gme.set_team(t)
			if t == TEAM_KILLER and team_only:
				team_only = false
				_gme.set_team_only(false)
		# the killer's voice changer, and hearing myself to try it
		var want_fx: int = int(KILLER_VOICES[killer_voice][1]) if t == TEAM_KILLER else 0
		if want_fx != _fx and _gme.has_method("set_voice_type"):
			_fx = want_fx
			_gme.set_voice_type(want_fx)
		var want_loop := hear_me and mic
		if want_loop != _loop and _gme.has_method("set_loopback"):
			_loop = want_loop
			_gme.set_loopback(want_loop)
		_pos_t -= dt
		if _pos_t <= 0.0: # range voice wants a position now and then: everyone stands at the same spot
			_pos_t = 1.0
			_gme.tick_position(RANGE)
	_refresh()

func _join(r: String) -> void:
	if not _inited:
		var res := int(_gme.init(_app, oid(Net.username)))
		if res != 0 and res != 1003: # 1003: already initialised
			state = "error"; note = "Voice chat could not start (%d)" % res; _retry = 10.0
			return
		_inited = true
	_names = {}
	for p in Net.room.get("players", []): _names[oid(str(p.get("name", "")))] = str(p.get("name", ""))
	_team = TEAM_KILLER if my_role() == "killer" else TEAM_SURV
	if _team == TEAM_KILLER: team_only = false
	mic = false
	_fx = -1
	_loop = false
	var res2 := int(_gme.enter(r, _key, _team, team_only))
	_room = r
	state = "joining"
	if res2 != 0:
		state = "error"; note = "Voice chat could not join (%d)" % res2
		_room = ""; _retry = 10.0
	_refresh()

func _leave() -> void:
	if _gme and _room != "":
		if _loop and _gme.has_method("set_loopback"): _gme.set_loopback(false)
		_gme.set_mic(false)
		_gme.leave()
	_fx = -1
	_loop = false
	_room = ""
	mic = false
	talking = {}
	state = "off"
	_refresh()

func _on_event(e: Dictionary) -> void:
	var ty := int(e.get("type", -1))
	var d: Dictionary = e.get("data", {}) if e.get("data") is Dictionary else {}
	if ty == -100: # the native side: iOS answered the mic permission prompt
		if bool(d.get("granted", false)) and state == "in":
			mic = true
			_gme.set_mic(true)
			_fx = -1
		elif not bool(d.get("granted", false)):
			state = "denied" if state == "in" else state
			note = "Mic blocked: allow NightFall in iPhone Settings > Privacy > Microphone"
	elif ty == EV_ENTER:
		if int(d.get("result", 0)) == 0:
			state = "in"; note = ""
			_gme.set_speaker(true)
			_gme.set_volume(volume)
			_gme.set_team_only(team_only)
			_gme.tick_position(RANGE)
		else:
			state = "error"; note = "Voice chat: %s" % str(d.get("error_info", d.get("result", "")))
			_room = ""; _retry = 10.0
	elif ty == EV_EXIT:
		if _room == "": state = "off"
	elif ty == EV_DISCONNECT:
		state = "error"; note = "Voice chat dropped, reconnecting"
		_room = ""; _retry = 3.0
	elif ty == EV_RECONNECT_START:
		note = "Voice chat reconnecting"
	elif ty == EV_RECONNECT_OK:
		note = ""
	elif ty == EV_USER_UPDATE:
		var id := int(d.get("event_id", -1))
		if id == ID_HAS_AUDIO or id == ID_NO_AUDIO:
			for u in d.get("user_list", []):
				var who: String = _names.get(str(u), "")
				if who == "":
					for p in Net.room.get("players", []):
						if oid(str(p.get("name", ""))) == str(u): who = str(p.get("name", "")); _names[str(u)] = who
				if who == "": continue
				if id == ID_HAS_AUDIO: talking[who] = 1000.0
				else: talking[who] = TALK_HOLD
	_refresh()

# ---------------------------------------------------------------- on screen

func _build_ui() -> void:
	_ui = CanvasLayer.new(); _ui.layer = 21
	add_child(_ui)
	_box = HBoxContainer.new()
	_box.add_theme_constant_override("separation", 8)
	_box.visible = false
	_ui.add_child(_box)
	_mic_b = _pill("mic_off", "Mic")
	_mic_b.pressed.connect(toggle_mic)
	_team_b = _pill("team", "All")
	_team_b.pressed.connect(toggle_team)
	_talk_l = Label.new()
	_talk_l.theme = NFUI.theme()
	_talk_l.add_theme_font_size_override("font_size", 15)
	_talk_l.add_theme_color_override("font_color", Color(0.55, 1.0, 0.6))
	_talk_l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_talk_l.add_theme_constant_override("outline_size", 5)
	_talk_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ui.add_child(_talk_l)

func _pill(icon: String, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(92, 40)
	b.focus_mode = Control.FOCUS_NONE
	b.theme = NFUI.theme()
	b.add_theme_font_size_override("font_size", 15)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	NFUI.dress(b, "")
	b.custom_minimum_size = Vector2(108, 40)
	var ov := Control.new() # the icon, which changes with the state (NFUI.dress draws a fixed one)
	ov.set_anchors_preset(Control.PRESET_FULL_RECT)
	ov.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(ov)
	b.set_meta("icon", icon)
	b.set_meta("ov", ov)
	ov.draw.connect(func() -> void:
		var col := Color(NFUI.BLOOD_HI, 0.95) if not b.disabled else Color(NFUI.DIM, 0.7)
		NFIcons.draw(ov, str(b.get_meta("icon")), Vector2(ov.size.x - 22.0, ov.size.y / 2.0), 20.0, col))
	_box.add_child(b)
	return b

func _set_icon(b: Button, icon: String) -> void:
	if str(b.get_meta("icon", "")) == icon: return
	b.set_meta("icon", icon)
	(b.get_meta("ov") as Control).queue_redraw()

func _refresh() -> void:
	if _box == null: return
	var show := available() and enabled and _room != "" and not Gfx.menu_open
	_box.visible = show
	_talk_l.visible = show
	if not show: return
	var vp := get_viewport().get_visible_rect().size
	var ins := NFUI.safe_insets(get_viewport())
	var killer := my_role() == "killer"
	_team_b.visible = not killer
	_mic_b.disabled = state != "in"
	if state == "joining": _mic_b.text = "…"
	elif state == "denied": _mic_b.text = "Blocked"
	elif state != "in": _mic_b.text = "Off"
	else: _mic_b.text = "On" if mic else "Mic"
	_set_icon(_mic_b, "mic" if mic else "mic_off")
	_mic_b.modulate = Color(0.6, 1.0, 0.65) if mic else Color(1, 1, 1, 0.85)
	_team_b.text = "Team" if team_only else "All"
	_set_icon(_team_b, "team" if team_only else "speaker")
	_team_b.modulate = Color(0.55, 0.85, 1.0) if team_only else Color(1, 1, 1, 0.85)
	# to the left of the Settings button (top right), clear of the safe-area edge
	var w := _box.get_combined_minimum_size().x
	var cw: float = Chat.pill_width() # the Chat pill sits between Settings and these
	_box.position = Vector2(vp.x - ins.y - 150.0 - 12.0 - cw - w, 8.0)
	var who: Array = []
	for n in talking:
		if float(talking[n]) > 0.0: who.append(Net.display_of(n))
	if mic: who.push_front("You")
	var t := ""
	if not who.is_empty(): t = "Talking: " + ", ".join(who)
	if note != "": t = note if t == "" else t + "\n" + note
	if team_only and not killer: t = ("Team only — the killer can't hear you" + ("\n" + t if t != "" else ""))
	_talk_l.text = t
	_talk_l.position = Vector2(vp.x - ins.y - 150.0 - 12.0 - cw - maxf(w, 300.0), 54.0)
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

func _save() -> void:
	var c := ConfigFile.new()
	c.set_value("v", "enabled", enabled)
	c.set_value("v", "team_only", team_only)
	c.set_value("v", "volume", volume)
	c.set_value("v", "killer_voice", killer_voice)
	c.save(CFG)
