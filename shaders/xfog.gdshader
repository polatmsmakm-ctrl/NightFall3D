// Extreme Fog Mode (the PC): banks of mist that drift over the ground, thicker in the hollows and
// near the ground, thinning with height, never one flat sheet. Added on top of the environment's
// own volumetric fog by a FogVolume that covers the whole map (NightWorld._extreme_fog).
shader_type fog;

uniform float density = 0.05;
uniform sampler3D noise_tex : repeat_enable;
uniform vec3 wind = vec3(0.55, 0.0, 0.22);
uniform float scale = 0.022;
uniform float ground_y = 0.0;
uniform float height_fall = 0.10;
uniform vec3 albedo : source_color = vec3(0.6, 0.64, 0.7);

void fog() {
	vec3 p = WORLD_POSITION;
	float t = TIME;
	// two layers of noise drifting at different speeds and sizes: the banks roll and change shape
	float a = texture(noise_tex, p * scale + wind * t * 0.012).r;
	float b = texture(noise_tex, p * scale * 2.6 - wind.zyx * t * 0.02 + vec3(0.37, 0.11, 0.73)).r;
	float banks = smoothstep(0.22, 0.82, a * 0.72 + b * 0.28);
	// thick low down, thinning with height (the air above the roofs is clearer)
	float h = exp(-max(p.y - ground_y, 0.0) * height_fall);
	DENSITY = density * mix(0.35, 1.0, banks) * h;
	ALBEDO = albedo;
}
