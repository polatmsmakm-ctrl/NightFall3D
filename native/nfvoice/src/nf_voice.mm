// The Objective-C++ side of NFVoiceRTC: Agora's AgoraRtcEngineKit (voice SDK 4.x).
//
// How it is set up (the owner asked for HelloTalk-like voice: natural, clear, low delay):
//   * channel profile live broadcasting, everyone a broadcaster, audio scenario CHATROOM: Agora's
//     voice-room mode — hardware echo cancellation and gain control while the mic is open, media
//     volume (no call-volume ducking of the game) while it is closed;
//   * audio profile DEFAULT (48 kHz, full-band voice, up to 64 kbit/s, lowered by Agora on a bad
//     network), no effects on anyone's voice;
//   * Agora's AI noise suppression, ultra-low-latency mode by default (set_ains);
//   * the mic is not captured at all until it is switched on (no orange dot, no sound sent).
//
// The voice-effect setters are looked up at run time (a selector the SDK does not have costs the
// effect, not the build); voice-plugin.yml checks every one of them against the SDK's header.
#include "nf_voice.h"

#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <AgoraRtcKit/AgoraRtcEngineKit.h>

using namespace godot;

static NSMutableArray *g_events = nil;
static AgoraRtcEngineKit *g_engine = nil;
static BOOL g_mic = NO;

static void push_event(NSString *type, NSDictionary *data) {
	if (g_events == nil) g_events = [NSMutableArray array];
	NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:(data ?: @{})];
	d[@"type"] = type;
	[g_events addObject:d];
	if (g_events.count > 400) [g_events removeObjectsInRange:NSMakeRange(0, 200)];
}

static NSNumber *kv_num(id obj, NSString *key) {
	@try {
		id v = [obj valueForKey:key];
		if ([v isKindOfClass:[NSNumber class]]) return (NSNumber *)v;
	} @catch (NSException *e) {
	}
	return @(-1);
}

// ------------------------------------------------------------------ Agora's callbacks

@interface NFVoiceDelegate : NSObject <AgoraRtcEngineDelegate>
@end

@implementation NFVoiceDelegate
- (void)rtcEngine:(AgoraRtcEngineKit *)engine didJoinChannel:(NSString *)channel withUid:(NSUInteger)uid elapsed:(NSInteger)elapsed {
	push_event(@"joined", @{ @"uid" : @(uid), @"ms" : @(elapsed) });
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine didRejoinChannel:(NSString *)channel withUid:(NSUInteger)uid elapsed:(NSInteger)elapsed {
	push_event(@"joined", @{ @"uid" : @(uid), @"ms" : @(elapsed), @"again" : @YES });
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine didLeaveChannelWithStats:(id)stats {
	push_event(@"left", @{});
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine didOccurError:(NSInteger)errorCode {
	push_event(@"error", @{ @"code" : @(errorCode) });
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine connectionChangedToState:(NSInteger)state reason:(NSInteger)reason {
	push_event(@"conn", @{ @"state" : @(state), @"reason" : @(reason) });
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine tokenPrivilegeWillExpire:(NSString *)token {
	push_event(@"expire", @{});
}
- (void)rtcEngineRequestToken:(AgoraRtcEngineKit *)engine {
	push_event(@"expire", @{ @"now" : @YES });
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine didJoinedOfUid:(NSUInteger)uid elapsed:(NSInteger)elapsed {
	push_event(@"user_on", @{ @"uid" : @(uid) });
}
- (void)rtcEngine:(AgoraRtcEngineKit *)engine didOfflineOfUid:(NSUInteger)uid reason:(NSInteger)reason {
	push_event(@"user_off", @{ @"uid" : @(uid) });
}
// who is talking (uid 0 = me), every 200 ms
- (void)rtcEngine:(AgoraRtcEngineKit *)engine reportAudioVolumeIndicationOfSpeakers:(NSArray *)speakers totalVolume:(NSInteger)totalVolume {
	NSMutableArray *list = [NSMutableArray array];
	for (id s in speakers) {
		[list addObject:@[ kv_num(s, @"uid"), kv_num(s, @"volume"), kv_num(s, @"vad") ]];
	}
	push_event(@"vol", @{ @"list" : list });
}
// my link to Agora (0 unknown, 1 excellent .. 6 down)
- (void)rtcEngine:(AgoraRtcEngineKit *)engine networkQuality:(NSUInteger)uid txQuality:(NSInteger)txQuality rxQuality:(NSInteger)rxQuality {
	if (uid == 0) push_event(@"net", @{ @"tx" : @(txQuality), @"rx" : @(rxQuality) });
}
// how late each voice arrives: network + the jitter buffer
- (void)rtcEngine:(AgoraRtcEngineKit *)engine remoteAudioStats:(id)stats {
	push_event(@"delay", @{
		@"uid" : kv_num(stats, @"uid"),
		@"net" : kv_num(stats, @"networkTransportDelay"),
		@"jitter" : kv_num(stats, @"jitterBufferDelay"),
		@"loss" : kv_num(stats, @"audioLossRate"),
	});
}
@end

static NFVoiceDelegate *g_delegate = nil;

// ------------------------------------------------------------------ helpers

static NSString *to_ns(const String &s) {
	return [NSString stringWithUTF8String:s.utf8().get_data()];
}

static Variant to_var(id o) {
	if (o == nil || o == [NSNull null]) return Variant();
	if ([o isKindOfClass:[NSString class]]) return String::utf8([(NSString *)o UTF8String]);
	if ([o isKindOfClass:[NSNumber class]]) {
		NSNumber *n = (NSNumber *)o;
		const char *t = [n objCType];
		if (strcmp(t, "f") == 0 || strcmp(t, "d") == 0) return [n doubleValue];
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
	return String::utf8([[o description] UTF8String]);
}

// run-time calls for the effect setters (see the top of the file)
static int call_i(NSString *name, NSInteger a) {
	SEL s = NSSelectorFromString(name);
	if (g_engine == nil || ![g_engine respondsToSelector:s]) return -1000;
	return ((int (*)(id, SEL, NSInteger))objc_msgSend)(g_engine, s, a);
}
static int call_ii(NSString *name, NSInteger a, NSInteger b) {
	SEL s = NSSelectorFromString(name);
	if (g_engine == nil || ![g_engine respondsToSelector:s]) return -1000;
	return ((int (*)(id, SEL, NSInteger, NSInteger))objc_msgSend)(g_engine, s, a, b);
}
static int call_bi(NSString *name, BOOL a, NSInteger b) {
	SEL s = NSSelectorFromString(name);
	if (g_engine == nil || ![g_engine respondsToSelector:s]) return -1000;
	return ((int (*)(id, SEL, BOOL, NSInteger))objc_msgSend)(g_engine, s, a, b);
}
static int call_d(NSString *name, double a) {
	SEL s = NSSelectorFromString(name);
	if (g_engine == nil || ![g_engine respondsToSelector:s]) return -1000;
	return ((int (*)(id, SEL, double))objc_msgSend)(g_engine, s, a);
}

static AgoraRtcChannelMediaOptions *options(BOOL publish) {
	AgoraRtcChannelMediaOptions *o = [AgoraRtcChannelMediaOptions new];
	o.channelProfile = AgoraChannelProfileLiveBroadcasting;
	o.clientRoleType = AgoraClientRoleBroadcaster;
	o.publishMicrophoneTrack = publish;
	o.autoSubscribeAudio = YES;
	o.autoSubscribeVideo = NO;
	o.publishCameraTrack = NO;
	return o;
}

// ------------------------------------------------------------------ the API

int NFVoiceRTC::init(const String &app_id) {
	if (g_engine != nil) return 0;
	if (g_delegate == nil) g_delegate = [NFVoiceDelegate new];
	AgoraRtcEngineConfig *cfg = [AgoraRtcEngineConfig new];
	cfg.appId = to_ns(app_id);
	cfg.channelProfile = AgoraChannelProfileLiveBroadcasting;
	cfg.audioScenario = AgoraAudioScenarioChatRoom;
	g_engine = [AgoraRtcEngineKit sharedEngineWithConfig:cfg delegate:g_delegate];
	if (g_engine == nil) return -1;
	[g_engine setChannelProfile:AgoraChannelProfileLiveBroadcasting];
	[g_engine setClientRole:AgoraClientRoleBroadcaster];
	[g_engine setAudioProfile:AgoraAudioProfileDefault];
	[g_engine setAudioScenario:AgoraAudioScenarioChatRoom];
	[g_engine enableAudio];
	[g_engine enableLocalAudio:NO]; // nothing is captured until the player opens the mic
	[g_engine setDefaultAudioRouteToSpeakerphone:YES];
	[g_engine enableAudioVolumeIndication:200 smooth:3 reportVad:YES];
	call_bi(@"setAINSMode:mode:", YES, 2);
	return 0;
}

int NFVoiceRTC::join(const String &channel, const String &token, int64_t uid) {
	if (g_engine == nil) return -1;
	g_mic = NO;
	[g_engine enableLocalAudio:NO];
	[g_engine muteLocalAudioStream:NO];
	[g_engine muteAllRemoteAudioStreams:NO];
	return [g_engine joinChannelByToken:to_ns(token) channelId:to_ns(channel) uid:(NSUInteger)uid mediaOptions:options(YES) joinSuccess:nil];
}

int NFVoiceRTC::leave() {
	if (g_engine == nil) return -1;
	g_mic = NO;
	[g_engine enableLocalAudio:NO];
	return [g_engine leaveChannel:nil];
}

int NFVoiceRTC::renew(const String &token) {
	if (g_engine == nil) return -1;
	return [g_engine renewToken:to_ns(token)];
}

int NFVoiceRTC::set_mic(bool on) {
	if (g_engine == nil) return -1;
	g_mic = on;
	int r = [g_engine enableLocalAudio:on];
	[g_engine muteLocalAudioStream:!on];
	[g_engine setEnableSpeakerphone:YES];
	return r;
}

int NFVoiceRTC::set_listen(bool on) {
	if (g_engine == nil) return -1;
	return [g_engine muteAllRemoteAudioStreams:!on];
}

int NFVoiceRTC::mute_remote(int64_t uid, bool mute) {
	if (g_engine == nil) return -1;
	return [g_engine muteRemoteAudioStream:(NSUInteger)uid mute:mute];
}

int NFVoiceRTC::set_volume(int vol) {
	if (g_engine == nil) return -1;
	return [g_engine adjustPlaybackSignalVolume:vol];
}

// 0 balanced, 1 strong, 2 ultra-low latency (default), -1 off (Agora's classic suppression only)
int NFVoiceRTC::set_ains(int mode) {
	if (mode < 0) return call_bi(@"setAINSMode:mode:", NO, 0);
	return call_bi(@"setAINSMode:mode:", YES, mode);
}

// The killer's optional voice (what the others hear from my mic). 0 is my own voice, untouched.
// Agora's values: VOICE_CONVERSION_PRESET (0x0301xx00), AUDIO_EFFECT_PRESET, the EQ bands 0-9
// (31 Hz .. 16 kHz), pitch 0.5-2.0, formant -1..1.
int NFVoiceRTC::set_fx(int kind) {
	if (g_engine == nil) return -1;
	call_i(@"setVoiceConversionPreset:", 0);
	call_i(@"setAudioEffectPreset:", 0);
	call_d(@"setLocalVoicePitch:", 1.0);
	call_d(@"setLocalVoiceFormant:", 0.0);
	for (int b = 0; b < 10; b++) call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", b, 0);
	int r = 0;
	switch (kind) {
		case 1: // Deep: the same voice, a man a size bigger
			r = call_d(@"setLocalVoicePitch:", 0.84);
			call_d(@"setLocalVoiceFormant:", -0.22);
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 1, 4); // 62 Hz
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 2, 3); // 125 Hz
			break;
		case 2: // Heavy: low and thick
			r = call_d(@"setLocalVoicePitch:", 0.72);
			call_d(@"setLocalVoiceFormant:", -0.45);
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 0, 5);
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 1, 6);
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 2, 4);
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 7, -3); // 4 kHz
			break;
		case 3: // Beast: Agora's monster voice
			r = call_i(@"setVoiceConversionPreset:", 0x03010800);
			break;
		case 4: // Demon: Agora's Darth-Vader-like mask voice, pushed lower
			r = call_i(@"setVoiceConversionPreset:", 0x03010B00);
			call_ii(@"setLocalVoiceEqualizationOfBandFrequency:withGain:", 1, 5);
			break;
		default:
			break;
	}
	return r;
}

// «Hear myself»: my mic (with the voice effect) back in my own ears — Agora plays it only through
// earphones, so it does not feed back from the loudspeaker.
int NFVoiceRTC::set_monitor(bool on) {
	return call_bi(@"enableInEarMonitoring:includeAudioFilters:", on, (1 << 1) | (1 << 2));
}

Array NFVoiceRTC::pop_events() {
	Array out;
	if (g_events == nil) return out;
	for (NSDictionary *e in g_events) out.push_back(to_var(e));
	[g_events removeAllObjects];
	return out;
}

int NFVoiceRTC::mic_permission() {
	switch ([[AVAudioSession sharedInstance] recordPermission]) {
		case AVAudioSessionRecordPermissionGranted: return 2;
		case AVAudioSessionRecordPermissionDenied: return 1;
		default: return 0;
	}
}

void NFVoiceRTC::request_mic() {
	[[AVAudioSession sharedInstance] requestRecordPermission:^(BOOL granted) {
		dispatch_async(dispatch_get_main_queue(), ^{
			push_event(@"perm", @{ @"granted" : @(granted ? 1 : 0) });
		});
	}];
}

// ------------------------------------------------------------------ «Test mic» (Settings)
// Outside a voice channel: record a few seconds with the phone's voice processing (echo cancelled,
// like a call), then play them back on the loudspeaker. Levels are read while it records and plays.
// The audio session is put back the way it was afterwards.
static AVAudioRecorder *g_rec = nil;
static AVAudioPlayer *g_play = nil;
static NSString *g_old_cat = nil;
static AVAudioSessionCategoryOptions g_old_opt = 0;
static NSString *g_old_mode = nil;
static int g_test_id = 0;

static void test_restore() {
	if (g_old_cat == nil) return;
	AVAudioSession *s = [AVAudioSession sharedInstance];
	NSError *err = nil;
	[s setCategory:g_old_cat mode:(g_old_mode ?: AVAudioSessionModeDefault) options:g_old_opt error:&err];
	[s setActive:YES error:&err];
	g_old_cat = nil;
}

int NFVoiceRTC::mic_test(double seconds) {
	mic_test_stop();
	if ([[AVAudioSession sharedInstance] recordPermission] != AVAudioSessionRecordPermissionGranted) return -1;
	AVAudioSession *s = [AVAudioSession sharedInstance];
	g_old_cat = s.category;
	g_old_opt = s.categoryOptions;
	g_old_mode = s.mode;
	NSError *err = nil;
	[s setCategory:AVAudioSessionCategoryPlayAndRecord
			  mode:AVAudioSessionModeVoiceChat
		   options:(AVAudioSessionCategoryOptionDefaultToSpeaker | AVAudioSessionCategoryOptionAllowBluetooth |
						   AVAudioSessionCategoryOptionMixWithOthers)
			 error:&err];
	[s setActive:YES error:&err];
	NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"nf_mictest.m4a"]];
	NSDictionary *set = @{
		AVFormatIDKey : @(kAudioFormatMPEG4AAC),
		AVSampleRateKey : @48000.0,
		AVNumberOfChannelsKey : @1,
		AVEncoderAudioQualityKey : @(AVAudioQualityHigh),
	};
	g_rec = [[AVAudioRecorder alloc] initWithURL:url settings:set error:&err];
	if (g_rec == nil) { test_restore(); return -2; }
	g_rec.meteringEnabled = YES;
	if (![g_rec recordForDuration:seconds]) { g_rec = nil; test_restore(); return -3; }
	int tid = ++g_test_id;
	push_event(@"test", @{ @"phase" : @"rec" });
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((seconds + 0.15) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		if (tid != g_test_id) return;
		[g_rec stop];
		NSError *e2 = nil;
		g_play = [[AVAudioPlayer alloc] initWithContentsOfURL:url error:&e2];
		g_rec = nil;
		if (g_play == nil) { test_restore(); push_event(@"test", @{ @"phase" : @"done" }); return; }
		g_play.meteringEnabled = YES;
		g_play.volume = 1.0;
		[g_play play];
		push_event(@"test", @{ @"phase" : @"play" });
		double len = g_play.duration;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((len + 0.2) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			if (tid != g_test_id) return;
			[g_play stop];
			g_play = nil;
			test_restore();
			push_event(@"test", @{ @"phase" : @"done" });
		});
	});
	return 0;
}

// 0..1 from the recorder's (or the player's) average power in dB
double NFVoiceRTC::mic_test_level() {
	float db = -160.0f;
	if (g_rec != nil) { [g_rec updateMeters]; db = [g_rec averagePowerForChannel:0]; }
	else if (g_play != nil) { [g_play updateMeters]; db = [g_play averagePowerForChannel:0]; }
	double v = (db + 50.0) / 50.0;
	return v < 0.0 ? 0.0 : (v > 1.0 ? 1.0 : v);
}

void NFVoiceRTC::mic_test_stop() {
	g_test_id++;
	if (g_rec != nil) { [g_rec stop]; g_rec = nil; }
	if (g_play != nil) { [g_play stop]; g_play = nil; }
	test_restore();
}

String NFVoiceRTC::version() {
	NSString *v = [AgoraRtcEngineKit getSdkVersion];
	return v ? String::utf8([v UTF8String]) : String();
}

void NFVoiceRTC::_bind_methods() {
	ClassDB::bind_method(D_METHOD("init", "app_id"), &NFVoiceRTC::init);
	ClassDB::bind_method(D_METHOD("join", "channel", "token", "uid"), &NFVoiceRTC::join);
	ClassDB::bind_method(D_METHOD("leave"), &NFVoiceRTC::leave);
	ClassDB::bind_method(D_METHOD("renew", "token"), &NFVoiceRTC::renew);
	ClassDB::bind_method(D_METHOD("set_mic", "on"), &NFVoiceRTC::set_mic);
	ClassDB::bind_method(D_METHOD("set_listen", "on"), &NFVoiceRTC::set_listen);
	ClassDB::bind_method(D_METHOD("mute_remote", "uid", "mute"), &NFVoiceRTC::mute_remote);
	ClassDB::bind_method(D_METHOD("set_volume", "vol"), &NFVoiceRTC::set_volume);
	ClassDB::bind_method(D_METHOD("set_ains", "mode"), &NFVoiceRTC::set_ains);
	ClassDB::bind_method(D_METHOD("set_fx", "kind"), &NFVoiceRTC::set_fx);
	ClassDB::bind_method(D_METHOD("set_monitor", "on"), &NFVoiceRTC::set_monitor);
	ClassDB::bind_method(D_METHOD("pop_events"), &NFVoiceRTC::pop_events);
	ClassDB::bind_method(D_METHOD("mic_permission"), &NFVoiceRTC::mic_permission);
	ClassDB::bind_method(D_METHOD("request_mic"), &NFVoiceRTC::request_mic);
	ClassDB::bind_method(D_METHOD("mic_test", "seconds"), &NFVoiceRTC::mic_test);
	ClassDB::bind_method(D_METHOD("mic_test_level"), &NFVoiceRTC::mic_test_level);
	ClassDB::bind_method(D_METHOD("mic_test_stop"), &NFVoiceRTC::mic_test_stop);
	ClassDB::bind_method(D_METHOD("version"), &NFVoiceRTC::version);
}
