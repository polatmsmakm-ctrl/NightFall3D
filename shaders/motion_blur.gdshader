// «Motion blur» (the PC): the camera's own movement. A quad that covers the screen reads the depth,
// works out where each pixel's point in the world was on screen last frame (the previous view-
// projection, set by main every frame) and smears the picture along that line. The first few metres
// (my own character, who moves with the camera) are left sharp.
shader_type spatial;
render_mode unshaded, depth_draw_never, depth_test_disabled, cull_disabled, fog_disabled, shadows_disabled;

uniform sampler2D scr : hint_screen_texture, filter_linear_mipmap;
uniform sampler2D dep : hint_depth_texture, filter_nearest;
uniform mat4 prev_vp;
uniform float strength = 0.5;
uniform int samples = 8;

void vertex() {
	POSITION = vec4(VERTEX.xy, 1.0, 1.0);
}

void fragment() {
	float d = texture(dep, SCREEN_UV).r;
	vec3 ndc = vec3(SCREEN_UV * 2.0 - 1.0, d);
	vec4 v = INV_PROJECTION_MATRIX * vec4(ndc, 1.0);
	v.xyz /= v.w;
	float dist = -v.z;
	vec4 w = INV_VIEW_MATRIX * vec4(v.xyz, 1.0);
	vec4 p = prev_vp * w;
	vec2 prev_uv = (p.xy / p.w) * 0.5 + 0.5;
	vec2 vel = (SCREEN_UV - prev_uv) * strength * smoothstep(3.0, 9.0, dist);
	vel = clamp(vel, vec2(-0.04), vec2(0.04));
	vec3 c = vec3(0.0);
	for (int i = 0; i < samples; i++) {
		float t = float(i) / float(samples - 1) - 0.5;
		c += textureLod(scr, SCREEN_UV - vel * t, 0.0).rgb;
	}
	ALBEDO = c / float(samples);
}
