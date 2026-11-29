extends RefCounted
## A stand-in for the NFVoiceGME extension (tools/voice.gd): records every call, events are pushed by the test.
var calls: Array = []
var events: Array = []
var perm := 2
func init(a, o): calls.append(["init", a, o]); return 0
func poll(): pass
func enter(r, k, t, only): calls.append(["enter", r, k, t, only]); return 0
func leave(): calls.append(["leave"]); return 0
func set_mic(on): calls.append(["mic", on]); return 0
func set_speaker(on): calls.append(["speaker", on]); return 0
func set_volume(v): calls.append(["volume", v]); return 0
func set_team(t): calls.append(["team", t]); return 0
func set_team_only(on): calls.append(["team_only", on]); return 0
func tick_position(r): pass
func set_voice_type(t): calls.append(["fx", t]); return 0
func set_loopback(on): calls.append(["loop", on]); return 0
func pop_events():
	var e = events; events = []; return e
func mic_permission(): return perm
func request_mic(): calls.append(["ask"]); events.append({"type": -100, "data": {"granted": true}})
func last(kind: String):
	for i in range(calls.size() - 1, -1, -1):
		if calls[i][0] == kind: return calls[i]
	return null
