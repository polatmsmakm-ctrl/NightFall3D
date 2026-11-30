extends RefCounted
## A stand-in for the NFVoiceRTC extension (tools/voice.gd, shot38): records every call; the test pushes events.
var calls: Array = []
var events: Array = []
var perm := 2
func init(a): calls.append(["init", a]); return 0
func join(ch, tok, u): calls.append(["join", ch, tok, u]); return 0
func leave(): calls.append(["leave"]); return 0
func renew(t): calls.append(["renew", t]); return 0
func set_mic(on): calls.append(["mic", on]); return 0
func set_listen(on): calls.append(["listen", on]); return 0
func mute_remote(u, m): calls.append(["mute", u, m]); return 0
func set_volume(v): calls.append(["volume", v]); return 0
func set_ains(m): calls.append(["ains", m]); return 0
func set_fx(k): calls.append(["fx", k]); return 0
func set_monitor(on): calls.append(["mon", on]); return 0
func pop_events():
	var e = events; events = []; return e
func mic_permission(): return perm
func request_mic(): calls.append(["ask"]); events.append({"type": "perm", "granted": 1})
var test_lv := 0.0
func mic_test(sec): calls.append(["test", sec]); events.append({"type": "test", "phase": "rec"}); return 0
func mic_test_level(): return test_lv
func mic_test_stop(): calls.append(["test_stop"])
func version(): return "fake"
func last(kind: String):
	for i in range(calls.size() - 1, -1, -1):
		if calls[i][0] == kind: return calls[i]
	return null
func count(kind: String) -> int:
	var n := 0
	for c in calls: if c[0] == kind: n += 1
	return n
