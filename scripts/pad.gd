extends Node
## Keyboard, mouse and game controllers (autoload "Pad") — the PC version's input. On the iPhone none
## of this does anything: `pc` is false and the round keeps its touch controls.
##
## In the round every key and controller button becomes one of a few actions (`action_of`), and
## main.gd turns an action into the same button press a finger would make (`main._pc_action`), so the
## rules, the holds and the context buttons work exactly as on the phone. Movement and looking are
## read every frame (`move()`, `look()`): WASD / the left stick, the mouse / the right stick.
##
## Outside the round (the menus, the settings, the results) a controller drives the mouse pointer:
## the left stick moves it, Cross clicks, Circle closes the settings, the right stick scrolls — so
## every screen of the game works with the controller without being rebuilt.
##
## Keyboard and mouse                      PS5 controller (DualSense; an Xbox pad the same by position)
##   WASD / arrows   move                    left stick       move           right stick   look
##   mouse           look                    L1 (hold) / L3   run            Circle        crouch
##   Shift (hold)    run                     Cross            jump / vault / skill check / next
##   C / Ctrl        crouch                  Square (hold)    use            Triangle      torch
##   Space           jump / vault / check    R2               attack / shoot L2            power
##   E (hold)        use                     R1               bag / trap     D-pad up      signals
##   F               torch                   D-pad down       heal           ← ↑ →         pick a signal
##   H / G           heal / bag              touchpad         map            Options       settings
##   Q, then 1 2 3   signals                 Create           chat           mic button    voice mic
##   LMB / RMB       attack / power          vibration follows every buzz of the phone
##   T               trap (killer)
##   Tab / M         map     Enter  chat     Esc  settings     V  voice mic

signal device_changed

## The PC version (Windows; NF_PC=1 pretends, for the tests).
var pc := false
## What the player touched last: "touch", "keys" or "pad" (the button hints follow it).
var device := "touch"
## Set by main every frame: a round is being played right now (no menu, chat or results over it).
var round_live := false

const DEAD := 0.17
const CURSOR_SPEED := 1100.0 # UI pixels a second at full tilt
var _trig := [false, false]  # L2, R2 past half way
var _cur := Vector2(-1, -1)

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	pc = OS.get_name() == "Windows" or OS.get_environment("NF_PC") == "1"
	if pc and OS.get_name() == "Windows":
		device = "keys"
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
	Input.joy_connection_changed.connect(func(_d: int, on: bool) -> void:
		if on and pc: _set_device("pad"))

func _set_device(d: String) -> void:
	if d == device: return
	device = d
	device_changed.emit()

## The first connected controller, or -1.
func joy() -> int:
	var j := Input.get_connected_joypads()
	return int(j[0]) if j.size() > 0 else -1

## A PlayStation controller (the glyphs say Cross / Square ...) or another one (A / X ...).
func is_ps() -> bool:
	var d := joy()
	if d < 0: return true
	var n := Input.get_joy_name(d).to_lower()
	return not ("xbox" in n or "xinput" in n or "x-box" in n)

static func _dead(v: Vector2) -> Vector2:
	var l := v.length()
	if l < DEAD: return Vector2.ZERO
	return v / l * minf((l - DEAD) / (1.0 - DEAD), 1.0)

## Where the player is pushing: the left stick, else WASD / the arrows. (-1..1, y down = forward is -1)
func move() -> Vector2:
	var d := joy()
	if d >= 0:
		var s := _dead(Vector2(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), Input.get_joy_axis(d, JOY_AXIS_LEFT_Y)))
		if s != Vector2.ZERO: return s
	var k := Vector2(
		float(Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT)),
		float(Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN)) - float(Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP)))
	return k.limit_length(1.0)

## The right stick, curved so small tilts aim finely (0 with no controller).
func look() -> Vector2:
	var d := joy()
	if d < 0: return Vector2.ZERO
	var s := _dead(Vector2(Input.get_joy_axis(d, JOY_AXIS_RIGHT_X), Input.get_joy_axis(d, JOY_AXIS_RIGHT_Y)))
	return s * s.length()

## How far a trigger is pulled (0..1): `right` = R2, else L2.
func trigger(right: bool) -> float:
	var d := joy()
	if d < 0: return 0.0
	return clampf(Input.get_joy_axis(d, JOY_AXIS_TRIGGER_RIGHT if right else JOY_AXIS_TRIGGER_LEFT), 0.0, 1.0)

## The round's action for an input event: [name, pressed] or [] when it is not one of ours.
## Names: sprint_hold sprint crouch jump use torch heal bag sig sig1 sig2 sig3 sig4 attack power
## trap map menu chat mic
func action_of(e: InputEvent) -> Array:
	if e is InputEventKey and not e.echo:
		var k: int = e.physical_keycode if e.physical_keycode != 0 else e.keycode
		var a := ""
		match k:
			KEY_SHIFT: a = "sprint_hold"
			KEY_C, KEY_CTRL: a = "crouch"
			KEY_SPACE: a = "jump"
			KEY_E: a = "use"
			KEY_F: a = "torch"
			KEY_H: a = "heal"
			KEY_G: a = "bag"
			KEY_Q: a = "sig"
			KEY_1: a = "sig1"
			KEY_2: a = "sig2"
			KEY_3: a = "sig3"
			KEY_4: a = "sig4"
			KEY_T: a = "trap"
			KEY_TAB, KEY_M: a = "map"
			KEY_ESCAPE: a = "menu"
			KEY_ENTER, KEY_KP_ENTER: a = "chat"
			KEY_V: a = "mic"
		if a == "": return []
		_set_device("keys")
		return [a, e.pressed]
	if e is InputEventMouseButton:
		if e.button_index == MOUSE_BUTTON_LEFT: _set_device("keys"); return ["attack", e.pressed]
		if e.button_index == MOUSE_BUTTON_RIGHT: _set_device("keys"); return ["power", e.pressed]
		return []
	if e is InputEventJoypadButton:
		_set_device("pad")
		var a2 := ""
		match e.button_index:
			JOY_BUTTON_A: a2 = "jump"
			JOY_BUTTON_B: a2 = "crouch"
			JOY_BUTTON_X: a2 = "use"
			JOY_BUTTON_Y: a2 = "torch"
			JOY_BUTTON_LEFT_SHOULDER: a2 = "sprint_hold"
			JOY_BUTTON_LEFT_STICK: a2 = "sprint"
			JOY_BUTTON_RIGHT_SHOULDER: a2 = "bag"
			JOY_BUTTON_RIGHT_STICK: a2 = "map"
			JOY_BUTTON_DPAD_UP: a2 = "dup"
			JOY_BUTTON_DPAD_DOWN: a2 = "heal"
			JOY_BUTTON_DPAD_LEFT: a2 = "dleft"
			JOY_BUTTON_DPAD_RIGHT: a2 = "dright"
			JOY_BUTTON_TOUCHPAD: a2 = "map"
			JOY_BUTTON_START, JOY_BUTTON_GUIDE: a2 = "menu"
			JOY_BUTTON_BACK: a2 = "chat"
			JOY_BUTTON_MISC1: a2 = "mic"
		return [a2, e.pressed] if a2 != "" else []
	if e is InputEventJoypadMotion and e.axis in [JOY_AXIS_TRIGGER_LEFT, JOY_AXIS_TRIGGER_RIGHT]:
		var i := 1 if e.axis == JOY_AXIS_TRIGGER_RIGHT else 0
		var on: bool = e.axis_value > (0.5 if not _trig[i] else 0.35) # a little hysteresis
		if on == _trig[i]: return []
		_trig[i] = on
		_set_device("pad")
		return ["attack" if i == 1 else "power", on]
	if e is InputEventJoypadMotion and absf(e.axis_value) > 0.5:
		_set_device("pad")
	return []

## The key or controller button for an action (the hint on the round's buttons).
func glyph(action: String) -> String:
	if device == "pad":
		var ps := is_ps()
		return {
			"jump": "✕" if ps else "A", "crouch": "◯" if ps else "B", "use": "□" if ps else "X",
			"torch": "△" if ps else "Y", "sprint_hold": "L1" if ps else "LB", "bag": "R1" if ps else "RB",
			"attack": "R2" if ps else "RT", "power": "L2" if ps else "LT", "heal": "↓", "sig": "↑",
			"trap": "R1" if ps else "RB", "map": "Pad" if ps else "R3", "next": "✕" if ps else "A",
		}.get(action, "")
	return {
		"jump": "Space", "crouch": "C", "use": "E", "torch": "F", "sprint_hold": "Shift", "bag": "G",
		"attack": "LMB", "power": "RMB", "heal": "H", "sig": "Q", "trap": "T", "map": "Tab", "next": "Space",
	}.get(action, "")

# ---------------------------------------------------------------- the pointer in the menus

func _process(dt: float) -> void:
	if not pc: return
	var d := joy()
	# the mouse is caught in the round (it turns the camera), free everywhere else
	var want_capture := round_live and device != "touch" and DisplayServer.window_is_focused()
	var mode := Input.MOUSE_MODE_CAPTURED if want_capture else Input.MOUSE_MODE_VISIBLE
	if Input.mouse_mode != mode: Input.mouse_mode = mode
	if round_live or d < 0: return
	var s := _dead(Vector2(Input.get_joy_axis(d, JOY_AXIS_LEFT_X), Input.get_joy_axis(d, JOY_AXIS_LEFT_Y)))
	if s != Vector2.ZERO:
		_set_device("pad")
		var vp := get_viewport()
		var p := vp.get_mouse_position()
		p += s * s.length() * CURSOR_SPEED * dt
		var size := vp.get_visible_rect().size
		p = p.clamp(Vector2.ZERO, size - Vector2.ONE)
		Input.warp_mouse(p * _ui_to_window())
		_cur = p
		var mm := InputEventMouseMotion.new()
		mm.position = p
		mm.global_position = p
		Input.parse_input_event(mm)
	var r := _dead(Vector2(Input.get_joy_axis(d, JOY_AXIS_RIGHT_X), Input.get_joy_axis(d, JOY_AXIS_RIGHT_Y)))
	if absf(r.y) > 0.0:
		_scroll_acc += r.y * dt * 14.0
		while absf(_scroll_acc) >= 1.0:
			_wheel(MOUSE_BUTTON_WHEEL_DOWN if _scroll_acc > 0.0 else MOUSE_BUTTON_WHEEL_UP)
			_scroll_acc -= signf(_scroll_acc)

var _scroll_acc := 0.0

## UI units to window pixels (the warp takes window pixels).
func _ui_to_window() -> Vector2:
	var vs := get_viewport().get_visible_rect().size
	var ws := Vector2(DisplayServer.window_get_size())
	if vs.x < 1.0 or vs.y < 1.0: return Vector2.ONE
	return ws / vs

func _wheel(b: MouseButton) -> void:
	for down in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = b
		ev.pressed = down
		ev.position = get_viewport().get_mouse_position()
		ev.global_position = ev.position
		Input.parse_input_event(ev)

func _input(e: InputEvent) -> void:
	if not pc or round_live: return
	if e is InputEventKey or e is InputEventMouseMotion: _set_device("keys")
	if not (e is InputEventJoypadButton): return
	_set_device("pad")
	match e.button_index:
		JOY_BUTTON_A: # Cross clicks where the pointer is
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_LEFT
			ev.pressed = e.pressed
			ev.position = get_viewport().get_mouse_position()
			ev.global_position = ev.position
			Input.parse_input_event(ev)
			get_viewport().set_input_as_handled()
		JOY_BUTTON_B, JOY_BUTTON_START: # Circle / Options: the settings close (or open, with Options)
			if e.pressed:
				if Gfx.menu_open or e.button_index == JOY_BUTTON_START: Gfx.toggle_settings()
				get_viewport().set_input_as_handled()
