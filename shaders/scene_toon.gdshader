shader_type spatial;
// Toon shading for arena scenery (ground and props): one hard light/shadow
// edge from the scene's sun, shadows tinted by the scene's ambient colour
// (never black), soft banded glow from fire lights, and distance haze that
// fades into the painted backdrop. Numbers come from data/scenes.json.
render_mode cull_back, specular_disabled;

uniform sampler2D tex : source_color, filter_linear_mipmap, repeat_enable;
uniform bool use_tex = false;
uniform bool world_uv = false;       // ground: tile the texture by world position
uniform float tiles_per_m = 0.3;
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 emission : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float threshold = 0.05;      // higher = more in shadow

// trampled patch where the fighters stand (ground only)
uniform float trample_strength = 0.0;
uniform vec2 trample_center = vec2(0.0, 0.9);
uniform float trample_radius = 2.4;
uniform vec4 trample_color : source_color = vec4(0.6, 0.4, 0.35, 1.0);

uniform vec4 haze : source_color = vec4(0.78, 0.47, 0.45, 1.0);
uniform float haze_start = 8.0;
uniform float haze_end = 30.0;

varying vec3 wpos;

void vertex() {
	wpos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec3 c = albedo.rgb;
	if (use_tex) {
		vec2 uv = world_uv ? wpos.xz * tiles_per_m : UV;
		c *= texture(tex, uv).rgb;
	}
	if (trample_strength > 0.0) {
		float d = length(wpos.xz - trample_center);
		float t = 1.0 - smoothstep(trample_radius * 0.6, trample_radius * 1.2, d);
		c = mix(c, c * trample_color.rgb * 1.5, t * trample_strength);
	}
	ALBEDO = c;
	EMISSION = emission.rgb;
	ROUGHNESS = 1.0;
	// FOG is blended after the output's sRGB conversion, so hand it linear colour
	vec3 hz = mix(haze.rgb / 12.92, pow((haze.rgb + 0.055) / 1.055, vec3(2.4)), step(0.04045, haze.rgb));
	FOG = vec4(hz, smoothstep(haze_start, haze_end, length(VERTEX)));
}

void light() {
	float facing = dot(NORMAL, LIGHT);
	if (LIGHT_IS_DIRECTIONAL) {
		float lit = smoothstep(threshold - 0.02, threshold + 0.02, facing) * step(0.5, ATTENUATION);
		DIFFUSE_LIGHT += ALBEDO * LIGHT_COLOR * lit / PI;
	} else {
		// fire light: two soft bands instead of a smooth falloff
		float a = clamp(ATTENUATION * max(facing * 0.5 + 0.5, 0.0), 0.0, 1.0);
		float band = smoothstep(0.08, 0.14, a) * 0.5 + smoothstep(0.35, 0.45, a) * 0.5;
		DIFFUSE_LIGHT += ALBEDO * LIGHT_COLOR * band / PI;
	}
}
