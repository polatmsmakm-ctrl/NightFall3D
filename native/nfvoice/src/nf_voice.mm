// The Objective-C++ side of NFVoiceGME: Tencent GME's ITMGContext / ITMGRoom / ITMGAudioCtrl.
#include "nf_voice.h"

#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import "GMESDK/TMGEngine.h"
#import "GMESDK/QAVAuthBuffer.h"

using namespace godot;

// Events GME hands to the delegate during Poll, kept as Foundation objects until GDScript asks
// (a Godot Array must not exist before the extension is initialised, so no static one).
static NSMutableArray *g_events = nil;
static NSString *g_app = nil;
static NSString *g_open = nil;

static void push_event(int type, NSDictionary *data) {
	if (g_events == nil) g_events = [NSMutableArray array];
	[g_events addObject:@{ @"type" : @(type), @"data" : (data ?: @{}) }];
}

@interface NFVoiceDelegate : NSObject <ITMGDelegate>
@end

@implementation NFVoiceDelegate
- (void)OnEvent:(ITMG_MAIN_EVENT_TYPE)eventType data:(NSDictionary *)data {
	push_event((int)eventType, data);
}
@end

static NFVoiceDelegate *g_delegate = nil;

// ------------------------------------------------------------------ Foundation -> Variant

static String to_str(NSString *s) {
	return s ? String::utf8([s UTF8String]) : String();
}

static NSString *to_ns(const String &s) {
	return [NSString stringWithUTF8String:s.utf8().get_data()];
}

static Variant to_var(id o) {
	if (o == nil || o == [NSNull null]) return Variant();
	if ([o isKindOfClass:[NSString class]]) return to_str((NSString *)o);
	if ([o isKindOfClass:[NSNumber class]]) {
		NSNumber *n = (NSNumber *)o;
		const char *t = [n objCType];
		if (strcmp(t, "f") == 0 || strcmp(t, "d") == 0) return [n doubleValue];
		if (strcmp(t, "c") == 0 && ([n intValue] == 0 || [n intValue] == 1)) return (bool)[n boolValue];
		return (int64_t)[n longLongValue];
	}
	if ([o isKindOfClass:[NSArray class]]) {
		Array a;
		for (id x in (NSArray *)o) a.push_back(to_var(x));
		return a;
	}
	if ([o isKindOfClass:[NSDictionary class]]) {
		Dictionary d;
		NSDictionary *nd = (NSDictionary *)o;
		for (id k in nd) d[to_var(k)] = to_var(nd[k]);
		return d;
	}
	return to_str([o description]);
}

// ------------------------------------------------------------------ the audio session

// GME opens the mic in Play-and-Record; keep the game's own sound on the loudspeaker (not the
// earpiece), allow AirPods, and let the game's audio mix with the voices.
static void speaker_session() {
	AVAudioSession *s = [AVAudioSession sharedInstance];
	NSError *err = nil;
	[s setCategory:AVAudioSessionCategoryPlayAndRecord
			  mode:AVAudioSessionModeDefault
		   options:(AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetooth |
						   AVAudioSessionCategoryOptionAllowBluetoothA2DP | AVAudioSessionCategoryOptionMixWithOthers)
			 error:&err];
	[s setActive:YES error:&err];
}

// ------------------------------------------------------------------ the API

int NFVoiceGME::init(const String &app_id, const String &open_id) {
	ITMGContext *ctx = [ITMGContext GetInstance];
	if (g_delegate == nil) g_delegate = [NFVoiceDelegate new];
	ctx.TMGDelegate = g_delegate;
	g_app = to_ns(app_id);
	g_open = to_ns(open_id);
	return (int)[ctx InitEngine:g_app openID:g_open];
}

void NFVoiceGME::poll() {
	[[ITMGContext GetInstance] Poll];
}

int NFVoiceGME::enter(const String &room, const String &key, int team, bool team_only) {
	ITMGContext *ctx = [ITMGContext GetInstance];
	NSString *r = to_ns(room);
	[ctx SetRangeAudioTeamID:team];
	[ctx SetRangeAudioMode:(team_only ? ITMG_RANGE_AUDIO_MODE_TEAM : ITMG_RANGE_AUDIO_MODE_WORLD)];
	NSData *auth = [QAVAuthBuffer GenAuthBuffer:(unsigned int)[g_app longLongValue] roomID:r openID:g_open key:to_ns(key)];
	return (int)[ctx EnterRoom:r roomType:ITMG_ROOM_TYPE_FLUENCY authBuffer:auth];
}

int NFVoiceGME::leave() {
	return (int)[[ITMGContext GetInstance] ExitRoom];
}

int NFVoiceGME::set_mic(bool on) {
	int r = (int)[[[ITMGContext GetInstance] GetAudioCtrl] EnableMic:on];
	speaker_session();
	return r;
}

int NFVoiceGME::set_speaker(bool on) {
	int r = (int)[[[ITMGContext GetInstance] GetAudioCtrl] EnableSpeaker:on];
	speaker_session();
	return r;
}

int NFVoiceGME::set_volume(int vol) {
	return (int)[[[ITMGContext GetInstance] GetAudioCtrl] SetSpeakerVolume:vol];
}

// GME's real-time voice changer (needs libgmesoundtouch, linked by voice-plugin.yml): what the others
// in the room hear from my mic. The selectors are looked up at run time, so a header that names them
// differently (the docs and the 2.9 headers disagree on case elsewhere) costs the effect, not the build.
static id call_obj(id target, NSString *name) {
	SEL s = NSSelectorFromString(name);
	if (target == nil || ![target respondsToSelector:s]) return nil;
	return ((id (*)(id, SEL))objc_msgSend)(target, s);
}

static int call_int(id target, NSArray<NSString *> *names, int arg) {
	for (NSString *n in names) {
		SEL s = NSSelectorFromString(n);
		if (target != nil && [target respondsToSelector:s]) return ((int (*)(id, SEL, int))objc_msgSend)(target, s, arg);
	}
	return -1000; // not found in this SDK
}

int NFVoiceGME::set_voice_type(int type) {
	id fx = call_obj([ITMGContext GetInstance], @"GetAudioEffectCtrl");
	return call_int(fx, @[@"SetVoiceType:", @"setVoiceType:"], type);
}

int NFVoiceGME::set_loopback(bool on) {
	id ac = call_obj([ITMGContext GetInstance], @"GetAudioCtrl");
	return call_int(ac, @[@"EnableLoopBack:", @"enableLoopBack:"], on ? 1 : 0);
}

int NFVoiceGME::set_team(int team) {
	return (int)[[ITMGContext GetInstance] SetRangeAudioTeamID:team];
}

int NFVoiceGME::set_team_only(bool on) {
	return (int)[[ITMGContext GetInstance] SetRangeAudioMode:(on ? ITMG_RANGE_AUDIO_MODE_TEAM : ITMG_RANGE_AUDIO_MODE_WORLD)];
}

void NFVoiceGME::tick_position(int range) {
	ITMGRoom *room = [[ITMGContext GetInstance] GetRoom];
	[room UpdateAudioRecvRange:range];
	int pos[3] = { 0, 0, 0 };
	float fwd[3] = { 1, 0, 0 };
	float right[3] = { 0, 1, 0 };
	float up[3] = { 0, 0, 1 };
	[room UpdateSelfPosition:pos axisForward:fwd axisRightward:right axisUpward:up];
}

Array NFVoiceGME::pop_events() {
	Array out;
	if (g_events == nil) return out;
	for (NSDictionary *e in g_events) out.push_back(to_var(e));
	[g_events removeAllObjects];
	return out;
}

int NFVoiceGME::mic_permission() {
	switch ([[AVAudioSession sharedInstance] recordPermission]) {
		case AVAudioSessionRecordPermissionGranted: return 2;
		case AVAudioSessionRecordPermissionDenied: return 1;
		default: return 0;
	}
}

void NFVoiceGME::request_mic() {
	[[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
		dispatch_async(dispatch_get_main_queue(), ^{
			push_event(-100, @{ @"granted" : @(granted) });
		});
	}];
}

Dictionary NFVoiceGME::consts() {
	Dictionary c;
	c["enter"] = (int)ITMG_MAIN_EVENT_TYPE_ENTER_ROOM;
	c["exit"] = (int)ITMG_MAIN_EVENT_TYPE_EXIT_ROOM;
	c["disconnect"] = (int)ITMG_MAIN_EVENT_TYPE_ROOM_DISCONNECT;
	c["user_update"] = (int)ITMG_MAIN_EVNET_TYPE_USER_UPDATE;
	c["reconnect_start"] = (int)ITMG_MAIN_EVENT_TYPE_RECONNECT_START;
	c["reconnect_ok"] = (int)ITMG_MAIN_EVENT_TYPE_RECONNECT_SUCCESS;
	c["has_audio"] = (int)ITMG_EVENT_ID_USER_HAS_AUDIO;
	c["no_audio"] = (int)ITMG_EVENT_ID_USER_NO_AUDIO;
	return c;
}

void NFVoiceGME::_bind_methods() {
	ClassDB::bind_method(D_METHOD("init", "app_id", "open_id"), &NFVoiceGME::init);
	ClassDB::bind_method(D_METHOD("poll"), &NFVoiceGME::poll);
	ClassDB::bind_method(D_METHOD("enter", "room", "key", "team", "team_only"), &NFVoiceGME::enter);
	ClassDB::bind_method(D_METHOD("leave"), &NFVoiceGME::leave);
	ClassDB::bind_method(D_METHOD("set_mic", "on"), &NFVoiceGME::set_mic);
	ClassDB::bind_method(D_METHOD("set_speaker", "on"), &NFVoiceGME::set_speaker);
	ClassDB::bind_method(D_METHOD("set_volume", "vol"), &NFVoiceGME::set_volume);
	ClassDB::bind_method(D_METHOD("set_voice_type", "type"), &NFVoiceGME::set_voice_type);
	ClassDB::bind_method(D_METHOD("set_loopback", "on"), &NFVoiceGME::set_loopback);
	ClassDB::bind_method(D_METHOD("set_team", "team"), &NFVoiceGME::set_team);
	ClassDB::bind_method(D_METHOD("set_team_only", "on"), &NFVoiceGME::set_team_only);
	ClassDB::bind_method(D_METHOD("tick_position", "range"), &NFVoiceGME::tick_position);
	ClassDB::bind_method(D_METHOD("pop_events"), &NFVoiceGME::pop_events);
	ClassDB::bind_method(D_METHOD("mic_permission"), &NFVoiceGME::mic_permission);
	ClassDB::bind_method(D_METHOD("request_mic"), &NFVoiceGME::request_mic);
	ClassDB::bind_method(D_METHOD("consts"), &NFVoiceGME::consts);
}
