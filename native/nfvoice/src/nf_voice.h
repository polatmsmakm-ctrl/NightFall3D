// NFVoiceGME: the game's bridge to Tencent Cloud GME voice chat (iOS). Built by
// .github/workflows/voice-plugin.yml into addons/nfvoice/bin/nfvoice.xcframework; used by
// scripts/voice.gd. Every call runs on the main thread (GME wants all calls on one thread).
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

namespace godot {

class NFVoiceGME : public RefCounted {
	GDCLASS(NFVoiceGME, RefCounted)

protected:
	static void _bind_methods();

public:
	int init(const String &app_id, const String &open_id);
	void poll();
	int enter(const String &room, const String &key, int team, bool team_only);
	int leave();
	int set_mic(bool on);
	int set_speaker(bool on);
	int set_volume(int vol);
	int set_voice_type(int type);
	int set_loopback(bool on);
	int set_team(int team);
	int set_team_only(bool on);
	void tick_position(int range);
	Array pop_events();
	int mic_permission();
	void request_mic();
	Dictionary consts();
};

} // namespace godot
