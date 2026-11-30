// NFVoiceRTC: the game's bridge to Agora's voice SDK (iOS). Built by .github/workflows/voice-plugin.yml
// into addons/nfvoice/bin/nfvoice.xcframework; used by scripts/voice.gd. Every call runs on the main
// thread; Agora's callbacks are queued here and handed to GDScript by pop_events().
#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>

namespace godot {

class NFVoiceRTC : public RefCounted {
	GDCLASS(NFVoiceRTC, RefCounted)

protected:
	static void _bind_methods();

public:
	int init(const String &app_id);
	int join(const String &channel, const String &token, int64_t uid);
	int leave();
	int renew(const String &token);
	int set_mic(bool on);
	int set_listen(bool on);
	int mute_remote(int64_t uid, bool mute);
	int set_volume(int vol);
	int set_ains(int mode);
	int set_fx(int kind);
	int set_monitor(bool on);
	Array pop_events();
	int mic_permission();
	void request_mic();
	int mic_test(double seconds);
	double mic_test_level();
	void mic_test_stop();
	String version();
};

} // namespace godot
