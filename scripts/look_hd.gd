class_name NFLook
## The high-end look: everything the Forward+ renderer can draw that the Mobile one could not.
## Every environment in the game (the maps, the camp, the results stage) goes through `apply()`,
## and so do the lights and the characters that gain something from it. With the light engine
## («محرك الرسم: خفيف», Gfx.ENGINE_PATH) none of this runs and the game looks as it did before.
##
## What each «جودة المؤثرات» level turns on (the adaptive governor drops a level when the frame
## rate cannot keep up, so the heavy ones go first):
##   0  glow only
##   1  + ambient occlusion, volumetric fog, shadows from the torch and the headlights
##   2  + reflections in the car park (SSIL and SDFGI are off: the desert broke on the iPhone)

static func hd() -> bool:
	return RenderingServer.get_current_rendering_method() == "forward_plus"

## kind: "night" (every night map), "day" (the Empty Quarter), "garage", "fog" (the fog weather),
## "camp" (the start screen), "stage" (the results stage and the victory shot).
static func apply(env: Environment, kind: String) -> void:
	if env == null or not hd(): return
	var fx := Gfx.eff_effects()
	# ambient occlusion: the dark where things meet the ground and each other
	env.ssao_enabled = fx >= 1 and Gfx.ao # off unless picked: it sprinkled dark points on the iPhone (Gfx.ao)
	env.ssao_radius = 1.3
	# (softer than before: at half resolution a strong, detailed occlusion sprinkled dark specks
	# over grass, fronds and fences — one suspect for the black dots on the owner's screen)
	env.ssao_intensity = 1.8
	env.ssao_power = 1.4
	env.ssao_detail = 0.3
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.2 # at night most light is ambient; let the occlusion bite a little into the rest
	# light bouncing off nearby surfaces: a lamp warms the wall beside it, a torch the floor
	# OFF on the phone, like SDFGI below: the Empty Quarter's dunes came out in black blocks on the
	# iPhone and this half-size pass was one of the suspects; SSAO stays.
	env.ssil_enabled = Gfx.bounce_on() and kind != "day" # only when picked («Bounce light»); never on the desert
	env.ssil_radius = 6.0
	env.ssil_intensity = 0.85
	env.ssil_sharpness = 0.98
	env.ssil_normal_rejection = 1.0
	# global illumination over the whole map, worked out live (the maps change every round, so it
	# cannot be baked)
	# OFF: on the iPhone (Metal) it drew the Empty Quarter's sand as black blocks that moved with the
	# camera (the owner's screen recording, 17 Nov 2026), although lavapipe drew it cleanly. The
	# settings below stay so it can be tried again on a later Godot; SSIL carries the bounce light.
	env.sdfgi_enabled = Gfx.epic() and Gfx.gi and kind not in ["stage", "camp"] # the PC: light bouncing off walls and ground, in real time
	env.sdfgi_use_occlusion = true
	env.sdfgi_read_sky_light = kind == "day"
	env.sdfgi_bounce_feedback = 0.45
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.25
	env.sdfgi_y_scale = Environment.SDFGI_Y_SCALE_75_PERCENT
	env.sdfgi_energy = (0.7 if kind == "day" else 0.25) # the maps already carry a lot of flat ambient
	env.sdfgi_normal_bias = 1.1
	env.sdfgi_probe_bias = 1.1
	# volumetric fog: shafts of light from the lamps, the headlights and the torches
	env.volumetric_fog_enabled = fx >= 1 and kind != "stage" and (not Gfx.pc or Gfx.vfog)
	env.volumetric_fog_density = {"night": 0.024, "fog": 0.045, "rain": 0.032, "garage": 0.018, "day": 0.01, "camp": 0.018}.get(kind, 0.024)
	env.volumetric_fog_albedo = Color(0.95, 0.82, 0.62) if kind == "day" else Color(0.78, 0.82, 0.9)
	env.volumetric_fog_emission = Color.BLACK
	env.volumetric_fog_anisotropy = 0.7 if kind == "day" else 0.55 # forward glow round every light
	env.volumetric_fog_length = 56.0
	env.volumetric_fog_detail_spread = 2.0
	env.volumetric_fog_gi_inject = 0.3
	env.volumetric_fog_ambient_inject = 0.06
	env.volumetric_fog_sky_affect = 0.0 # the sky stays sharp
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.9
	# full HDR (the Mobile renderer clipped it): give the highlights room, so moonlit white plaster
	# keeps its shape instead of burning out, without darkening the rest
	if kind != "day": env.tonemap_white = maxf(env.tonemap_white, 11.0)
	# bloom round bright things
	env.glow_enabled = true
	env.glow_intensity = 0.75
	env.glow_strength = 1.0
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.0 if kind != "day" else 1.4
	for i in 7: env.set_glow_level(i, i in [1, 2, 3, 4])
	# lamps and headlights mirrored in the car park's polished concrete
	env.ssr_enabled = fx >= 2 and Gfx.water_ref and kind in ["garage", "rain", "water"] # wet floors and the sea mirror the lights
	if Gfx.epic() and Gfx.water_ref and kind not in ["stage", "camp", "day"]: env.ssr_enabled = true # the PC: every glossy surface
	env.ssr_max_steps = 96 if Gfx.epic() else 48
	env.ssr_fade_in = 0.15
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.3

## The moon and the sun under Forward+. The soft (PCSS) shadow this used to turn on broke on the
## iPhone: black squares with hatching all over the Empty Quarter's dunes — shadow acne the
## software renderer in CI never showed. Now it keeps hard shadows and pushes them further off the
## surface instead (more normal bias, a little more depth bias), which is what acne needs.
static func soft_sun(l: DirectionalLight3D, _angle_deg := 0.6) -> void:
	if l == null or not hd(): return
	l.light_angular_distance = 0.0
	l.shadow_bias = 0.12
	l.shadow_normal_bias = 2.2
	if Gfx.epic_shadows(): # the PC: sharp-edged maps filtered soft (PCF ultra). No PCSS: on the owner's
		# RTX 5070 it drew the beach as black-and-white blotches, the same acne the iPhone showed
		l.shadow_bias = 0.1
		l.shadow_normal_bias = 2.0
		l.shadow_blur = 1.2

## A torch, the headlights, the camp fire: real shadows from a moving light.
static func shadows_on(l: Light3D, need_fx := 1) -> void:
	if l == null or not hd(): return
	l.light_volumetric_fog_energy = 3.5 * Gfx.vol_k() # a visible beam in the fog
	l.shadow_enabled = Gfx.eff_effects() >= need_fx
	l.shadow_bias = 0.05
	l.shadow_normal_bias = 1.2
	if l is SpotLight3D: (l as Light3D).light_size = 0.08
	else: l.light_size = 0.15

## A lamp, a fire, a lit window: a soft halo in the volumetric fog.
static func halo(l: Light3D, k := 1.8) -> void:
	if l == null or not hd(): return
	l.light_volumetric_fog_energy = k * Gfx.vol_k()

static var _masks := {}

## Skin that lets a little light through (subsurface scattering), only where the character's
## colour map is skin: `assets/chars/<file>_skin.png`, a grey mask baked from the colour map by
## tools/skin_mask.py. A character without a mask is left alone (clothes would turn waxy).
static func no_skin(root: Node) -> void:
	if root == null: return
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for s in (m.mesh.get_surface_count() if m.mesh else 0):
			var mat := m.get_active_material(s) as StandardMaterial3D
			if mat and mat.subsurf_scatter_enabled: mat.subsurf_scatter_enabled = false

static func skin(root: Node, file: String) -> void:
	if root == null or not hd(): return
	var path := "res://assets/chars/%s_skin.png" % file
	if not _masks.has(path): _masks[path] = load(path) if ResourceLoader.exists(path) else null
	var mask: Texture2D = _masks[path]
	if mask == null: return
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for s in (m.mesh.get_surface_count() if m.mesh else 0):
			var mat := m.get_active_material(s) as StandardMaterial3D
			if mat == null or mat.subsurf_scatter_enabled: continue
			mat.subsurf_scatter_enabled = true
			mat.subsurf_scatter_strength = 0.32
			mat.subsurf_scatter_skin_mode = true
			mat.subsurf_scatter_texture = mask

## «Eye adaptation» and «Depth of field» on a camera: the picture slowly brightens in the dark and
## darkens in the light (within a narrow range, so the night stays a night), and, while `focus` is
## set, everything further than it goes soft. One CameraAttributesPractical per camera, reused.
static func eye_dof(cam: Camera3D, focus := -1.0) -> void:
	if cam == null or not hd(): return
	var a := cam.attributes as CameraAttributesPractical
	if a == null:
		a = CameraAttributesPractical.new()
		cam.attributes = a
	a.auto_exposure_enabled = Gfx.eye and not Gfx.weak
	a.auto_exposure_scale = 0.35 # how much of the way it adapts: a little, never day out of night
	a.auto_exposure_speed = 0.6
	a.auto_exposure_min_sensitivity = 60.0
	a.auto_exposure_max_sensitivity = 220.0 if Gfx.pc else 420.0 # (the PC's dark maps came out washed white)
	var on := focus > 0.0 and Gfx.dof
	a.dof_blur_far_enabled = on
	if on:
		a.dof_blur_far_distance = focus + 1.2
		a.dof_blur_far_transition = 3.0
		a.dof_blur_amount = 0.09
	elif Gfx.pc and Gfx.dof_play > 0: # «Depth of field in play» (the PC): the far distance goes soft
		a.dof_blur_far_enabled = true
		a.dof_blur_far_distance = [0.0, 45.0, 28.0][Gfx.dof_play]
		a.dof_blur_far_transition = 25.0
		a.dof_blur_amount = [0.0, 0.04, 0.07][Gfx.dof_play]
