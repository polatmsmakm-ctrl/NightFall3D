extends Node
## Text chat in an online room (autoload "Chat"), in the lobby and through the round. A «Chat» pill
## left of Settings opens a line to type in (high on the screen, so the iPhone keyboard does not cover
## it) with Send and, for survivors, «All» / «Team» — Team skips the killer, like the voice switch. The
## last lines show on the left of the screen and fade; the pill counts what came in while it was shut.
## Server: `{t:"chat", m, team}` → the room gets `{t:"chat", n, m, team}` (team: survivors only).

const KEEP := 30      # lines remembered
const SHOW := 6       # lines on screen while the chat is shut
const LIFE := 12.0    # seconds a line stays on screen (then fades over the last 2)
const MAX_LEN := 120

var lines: Array = [] # {n, m, team, t}: newest last
var open := false
var team := false
var unread := 0
var _ui: CanvasLayer
var _pill: Button
var _panel: PanelContainer
var _edit: LineEdit
var _send: Button
var _team_b: Button
var _log: Control

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	Net.message.connect(_on_net)
	_build()

func my_role() -> String:
	for p in Net.room.get("players", []):
		if str(p.get("name", "")) == Net.username: return str(p.get("role", "survivor"))
	return "survivor"

func _role_of(n: String) -> String:
	for p in Net.room.get("players", []):
		if str(p.get("name", "")) == n: return str(p.get("role", "survivor"))
	return "survivor"

## The chat's own area on screen, so the round does not take a tap there as a move or a look.
func in_ui(pos: Vector2) -> bool:
	if _pill and _pill.visible and _pill.get_global_rect().grow(6.0).has_point(pos): return true
	return open and _panel.visible and _panel.get_global_rect().grow(6.0).has_point(pos)

func pill_width() -> float:
	return (_pill.size.x + 8.0) if _pill and _pill.visible else 0.0

func say(text: String) -> void:
	text = text.strip_edges().replace("\n", " ").left(MAX_LEN)
	if text == "" or not Net.in_room(): return
	var t := team and my_role() != "killer"
	Net.send({"t": "chat", "m": text, "team": t})
	_add(Net.username, text, t)

func _on_net(m: Dictionary) -> void:
	match str(m.get("t", "")):
		"chat":
			_add(str(m.get("n", "")), str(m.get("m", "")).left(MAX_LEN), bool(m.get("team", false)))
			if not open: unread += 1
		"room":
			if not Net.in_room(): # left the room: a new room starts a clean chat
				lines = []; unread = 0; _close()

func _add(n: String, text: String, t: bool) -> void:
	lines.append({"n": n, "m": text, "team": t, "t": LIFE})
	while lines.size() > KEEP: lines.pop_front()
	_log.queue_redraw()

func _process(dt: float) -> void:
	for l in lines: l.t = float(l.t) - dt
	var show := Net.state == "online" and Net.in_room() and not Gfx.menu_open
	_pill.visible = show
	_log.visible = show
	if not show and open: _close()
	if not show: return
	var vp := get_viewport().get_visible_rect().size
	var ins := NFUI.safe_insets(get_viewport())
	_pill.text = "Chat" if unread == 0 else "Chat (%d)" % mini(unread, 99)
	_pill.position = Vector2(vp.x - ins.y - 150.0 - 8.0 - _pill.size.x, 8.0)
	var killer := my_role() == "killer"
	if killer: team = false
	_team_b.visible = not killer
	_team_b.text = "Team" if team else "All"
	_team_b.modulate = Color(0.55, 0.85, 1.0) if team else Color(1, 1, 1, 0.9)
	_panel.position = Vector2((vp.x - _panel.size.x) / 2.0, 96.0)
	_log.position = Vector2(ins.x + 18.0, vp.y * 0.36)
	_log.queue_redraw()

func _toggle() -> void:
	if open: _close()
	else:
		open = true
		unread = 0
		_panel.visible = true
		_edit.grab_focus()
		if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
			DisplayServer.virtual_keyboard_show(_edit.text)

func _close() -> void:
	open = false
	if _panel:
		_panel.visible = false
		_edit.release_focus()
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD): DisplayServer.virtual_keyboard_hide()

func _submit(_t := "") -> void:
	say(_edit.text)
	_edit.text = ""
	_close() # the keyboard goes away so the round is back at once

func _build() -> void:
	_ui = CanvasLayer.new(); _ui.layer = 21
	add_child(_ui)
	var th := NFUI.theme()
	_pill = Button.new()
	_pill.text = "Chat"
	_pill.theme = th
	_pill.focus_mode = Control.FOCUS_NONE
	_pill.add_theme_font_size_override("font_size", 15)
	_pill.alignment = HORIZONTAL_ALIGNMENT_LEFT
	NFUI.dress(_pill, "chat")
	_pill.custom_minimum_size = Vector2(108, 40)
	_pill.pressed.connect(_toggle)
	_pill.visible = false
	_ui.add_child(_pill)
	_panel = PanelContainer.new()
	_panel.theme = th
	_panel.visible = false
	_ui.add_child(_panel)
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	_panel.add_child(h)
	_team_b = Button.new()
	_team_b.custom_minimum_size = Vector2(84, 46)
	_team_b.add_theme_font_size_override("font_size", 16)
	NFUI.dress(_team_b, "")
	_team_b.pressed.connect(func() -> void: team = not team)
	h.add_child(_team_b)
	_edit = LineEdit.new()
	_edit.custom_minimum_size = Vector2(440, 46)
	_edit.max_length = MAX_LEN
	_edit.placeholder_text = "Type a message…"
	_edit.add_theme_font_size_override("font_size", 18)
	_edit.text_submitted.connect(_submit)
	h.add_child(_edit)
	_send = Button.new()
	_send.text = "Send"
	_send.custom_minimum_size = Vector2(92, 46)
	NFUI.dress(_send, "")
	_send.pressed.connect(_submit)
	h.add_child(_send)
	var x := Button.new()
	x.text = "✕"
	x.custom_minimum_size = Vector2(46, 46)
	NFUI.dress(x, "")
	x.pressed.connect(_close)
	h.add_child(x)
	_log = Control.new()
	_log.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_log.size = Vector2(460, 260)
	_log.draw.connect(_draw_log)
	_ui.add_child(_log)

## The last lines, newest at the bottom: «[TEAM] Name: text», the killer's name in red. Shut, only
## the last SHOW and each fades out after LIFE; open, the last 8 stay solid.
func _draw_log() -> void:
	var f: Font = NFUI.theme().default_font if NFUI.theme().default_font else ThemeDB.fallback_font
	var fs := 17
	var shown: Array = []
	for i in range(lines.size() - 1, -1, -1):
		var l: Dictionary = lines[i]
		if not open and float(l.t) <= 0.0: break
		shown.push_front(l)
		if shown.size() >= (8 if open else SHOW): break
	var y := 0.0
	for l in shown:
		var a: float = 1.0 if open else clampf(float(l.t) / 2.0, 0.0, 1.0)
		var who: String = Net.display_of(str(l.n)) if str(l.n) != Net.username else "You"
		var name_col := Color(1.0, 0.35, 0.3) if _role_of(str(l.n)) == "killer" else Color(0.95, 0.85, 0.55)
		var pre := "[TEAM] " if bool(l.team) else ""
		var head := pre + who + ": "
		var hw := f.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var body := str(l.m)
		var bw := f.get_string_size(body, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		_log.draw_rect(Rect2(-6, y - 2, minf(hw + bw + 12.0, 470.0), fs + 10.0), Color(0, 0, 0, 0.45 * a))
		var pos := Vector2(0, y + fs)
		if pre != "": _log.draw_string(f, pos, pre, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(0.55, 0.85, 1.0, a))
		var pw := f.get_string_size(pre, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x if pre != "" else 0.0
		_log.draw_string(f, pos + Vector2(pw, 0), who + ": ", HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color(name_col, a))
		_log.draw_string(f, pos + Vector2(hw, 0), body, HORIZONTAL_ALIGNMENT_LEFT, maxf(470.0 - hw, 60.0), fs, Color(1, 1, 1, a))
		y += fs + 12.0
